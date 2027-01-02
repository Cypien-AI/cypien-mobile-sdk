export type MobileStudioPlatform = 'ios' | 'android' | 'react-native' | 'flutter';

export interface MobileSlotDescriptor {
  slotTag: string;
  screenName: string;
  accessibilityId?: string;
  rect: { x: number; y: number; width: number; height: number };
  /** True when the slot contains or borders sensitive input (masked on-device). */
  sensitive?: boolean;
}

export interface MobileStudioPairingLink {
  pairingCode: string;
  workspaceId: number;
}

export interface ClspMobileEnvelope {
  v: 2;
  id: string;
  sessionId: string;
  ts: number;
  from: 'dashboard' | 'agent';
  method: string;
  params?: Record<string, unknown>;
  sig?: string;
}

/**
 * Parses a QR / Deep Link URL (`<scheme>://cypien-studio?code=<pairingCode>&ws=<workspaceId>`).
 * Returns null for any non-studio deep link so normal UTM/app routing is untouched.
 */
export function parseStudioDeepLink(rawUrl: string): MobileStudioPairingLink | null {
  try {
    const url = new URL(rawUrl);
    if (url.hostname !== 'cypien-studio' && url.pathname !== '/cypien-studio') return null;
    const code = url.searchParams.get('code')?.trim() ?? '';
    const ws = Number(url.searchParams.get('ws'));
    if (!code || code.length > 256 || !Number.isSafeInteger(ws) || ws <= 0) return null;
    return { pairingCode: code, workspaceId: ws };
  } catch {
    return null;
  }
}

const SENSITIVE_FIELD_NAME = /(?:password|passcode|pin|cvv|cvc|card|iban|ssn|otp|secret|token)/i;

/**
 * On-device PII guard: strips sensitive slots and redacts any sensitive key before leaving the device.
 */
export function sanitizeMobileSlots(slots: MobileSlotDescriptor[]): MobileSlotDescriptor[] {
  return slots
    .filter((slot) => !slot.sensitive && !SENSITIVE_FIELD_NAME.test(slot.slotTag))
    .map((slot) => ({
      slotTag: slot.slotTag,
      screenName: slot.screenName,
      ...(slot.accessibilityId && !SENSITIVE_FIELD_NAME.test(slot.accessibilityId)
        ? { accessibilityId: slot.accessibilityId }
        : {}),
      rect: {
        x: Math.round(slot.rect.x),
        y: Math.round(slot.rect.y),
        width: Math.round(slot.rect.width),
        height: Math.round(slot.rect.height),
      },
    }));
}

export interface LiveMirrorSnapshot {
  screenshotDataUrl: string;
  width: number;
  height: number;
}

export interface MobileStudioRelayOptions {
  gatewayBaseUrl: string;
  platform: MobileStudioPlatform;
  bundleId: string;
  fetchImpl?: typeof fetch;
  screenshotProvider?: () => LiveMirrorSnapshot | null | Promise<LiveMirrorSnapshot | null>;
  onPreview?: (items: unknown[]) => void;
  onClearPreview?: () => void;
  onStatusChange?: (status: 'connected' | 'disconnected') => void;
}

export class MobileStudioRelayClient {
  private sessionId: string | null = null;
  private agentToken: string | null = null;
  private currentScreen = 'Unknown';
  private readonly slots = new Map<string, MobileSlotDescriptor>();
  private readonly fetchFn: typeof fetch;
  private readonly base: string;
  public screenshotProvider?: () => LiveMirrorSnapshot | null | Promise<LiveMirrorSnapshot | null>;

  private readonly options: MobileStudioRelayOptions;

  constructor(options: MobileStudioRelayOptions) {
    this.options = options;
    this.fetchFn = options.fetchImpl ?? fetch;
    this.base = options.gatewayBaseUrl.replace(/\/+$/, '');
    this.screenshotProvider = options.screenshotProvider;
  }

  private async buildStageSnapshotParams(
    screenName: string,
    includeLegacySlots: boolean,
  ): Promise<Record<string, unknown>> {
    const safeSlots = sanitizeMobileSlots(Array.from(this.slots.values())).sort((a, b) =>
      a.slotTag.localeCompare(b.slotTag),
    );
    const items = safeSlots.map((slot) => ({
      kind: 'mobile-slot',
      id: slot.slotTag,
      baseId: slot.slotTag,
      rect: slot.rect,
    }));
    const params: Record<string, unknown> = {
      screenName,
      items,
    };
    if (includeLegacySlots) {
      params.slots = safeSlots;
    }
    if (this.screenshotProvider) {
      try {
        const snapshot = await this.screenshotProvider();
        if (snapshot && snapshot.screenshotDataUrl && snapshot.width > 0 && snapshot.height > 0) {
          params.screenshotDataUrl = snapshot.screenshotDataUrl;
          params.viewport = {
            width: Math.round(snapshot.width),
            height: Math.round(snapshot.height),
          };
        }
      } catch {
        // Best-effort live mirror screenshot capture.
      }
    }
    return params;
  }

  setCurrentScreen(screenName: string): void {
    this.currentScreen = screenName;
    if (this.sessionId && this.agentToken) {
      void this.sendLiveSnapshot();
    }
  }

  async sendLiveSnapshot(): Promise<void> {
    if (!this.sessionId || !this.agentToken) return;
    const params = await this.buildStageSnapshotParams(this.currentScreen, true);
    await this.postAgentMessage('stage.navigated', params);
  }

  registerSlot(slot: MobileSlotDescriptor): void {
    this.slots.set(slot.slotTag, slot);
  }

  unregisterSlot(slotTag: string): void {
    this.slots.delete(slotTag);
  }

  async pairFromDeepLink(rawUrl: string): Promise<{ sessionId: string } | null> {
    const parsed = parseStudioDeepLink(rawUrl);
    if (!parsed) return null;

    const res = await this.claimWithTransientRetry(parsed.pairingCode, parsed.workspaceId);
    if (!res || !res.ok) return null;
    const claimed = (await res.json()) as { sessionId?: string; agentToken?: string };
    if (!claimed.sessionId || !claimed.agentToken) return null;

    this.sessionId = claimed.sessionId;
    this.agentToken = claimed.agentToken;
    this.options.onStatusChange?.('connected');
    return { sessionId: claimed.sessionId };
  }

  private async claimWithTransientRetry(
    pairingCode: string,
    workspaceId: number,
    maxAttempts = 3,
    backoffMs = 400,
  ): Promise<Response | null> {
    const url = `${this.base}/studio-relay/sessions/claim`;
    const init: RequestInit = {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        pairingCode,
        workspaceId,
        bundleId: this.options.bundleId,
        deviceInfo: {
          platform: this.options.platform,
          screenName: this.currentScreen,
        },
      }),
    };

    for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
      try {
        // Never retry HTTP responses (2xx/4xx/5xx); only retry transient socket drops when fetch throws.
        return await this.fetchFn(url, init);
      } catch {
        if (attempt < maxAttempts) {
          await new Promise((resolve) => setTimeout(resolve, backoffMs));
        }
      }
    }
    return null;
  }

  async handleInboundEnvelope(envelope: ClspMobileEnvelope): Promise<boolean> {
    if (!this.sessionId || envelope.v !== 2 || envelope.sessionId !== this.sessionId) return false;

    switch (envelope.method) {
      case 'stage.discover': {
        const params = await this.buildStageSnapshotParams(this.currentScreen, false);
        await this.postAgentMessage('stage.discovered', params, envelope.id);
        return true;
      }
      case 'preview.apply': {
        // Zero-Trust: reject unsigned preview commands.
        if (!envelope.sig || typeof envelope.sig !== 'string') return false;
        const items = Array.isArray(envelope.params?.items) ? envelope.params.items : [];
        this.options.onPreview?.(items);
        await this.postAgentMessage(
          'preview.applied',
          { applied: items.map((_, i) => String(i)), missing: [] },
          envelope.id,
        );
        return true;
      }
      case 'preview.clear': {
        if (!envelope.sig || typeof envelope.sig !== 'string') return false;
        this.options.onClearPreview?.();
        return true;
      }
      case 'session.closed': {
        this.disconnect();
        return true;
      }
      default:
        return false;
    }
  }

  disconnect(): void {
    this.sessionId = null;
    this.agentToken = null;
    this.options.onClearPreview?.();
    this.options.onStatusChange?.('disconnected');
  }

  private async postAgentMessage(
    method: string,
    params: Record<string, unknown>,
    id?: string,
  ): Promise<void> {
    if (!this.sessionId || !this.agentToken) return;
    await this.fetchFn(
      `${this.base}/studio-relay/sessions/${encodeURIComponent(this.sessionId)}/agent-messages`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${this.agentToken}`,
        },
        body: JSON.stringify({ method, params, id }),
      },
    );
  }
}
