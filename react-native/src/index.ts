import { useCallback, useEffect, useMemo, useState } from 'react';
import { NativeModules, NativeEventEmitter, Platform } from 'react-native';
import type {
  CypienConfig,
  CypienItem,
  Params,
  InterestDetectParams,
  FetchDescriptionParams,
  FetchImageParams,
  ContentResult,
  ABTestVariant,
  DynamicAction,
  DynamicListing,
  TriggerEvent,
  CypienWebViewBridgeContext,
  CypienWebViewMessageEvent,
  CypienWebViewProps,
  ExperimentV2ArmAssignment,
  CypienProductCard,
  CypienRecommendationResult,
  FetchRecommendationsOptions,
  CypienInAppPresentation,
  CypienInAppMessage,
  ShowInAppPreviewOptions,
  CypienRemoteModule,
  CypienRemoteConfig,
  CypienDiagnosticSeverity,
} from './types';

export * from './types';
export * from './studioRelay';

// ── Native module resolution ───────────────────────────────────────────────

const LINKING_ERROR =
  `The package '@cypienai/react-native-sdk' doesn't seem to be linked. ` +
  `Make sure to run pod install (iOS) or rebuild the project (Android), ` +
  `and verify that the native module is registered.\n\n`;

const CypienSDKNative: Record<string, (...args: unknown[]) => unknown> =
  NativeModules.CypienSDK ??
  new Proxy(
    {},
    {
      get(_: unknown, prop: string) {
        if (prop === '__esModule') return false;
        throw new Error(LINKING_ERROR + `Attempted to call: CypienSDK.${prop}`);
      },
    }
  );

// ── Main API ───────────────────────────────────────────────────────────────

/**
 * Initialize the Cypien SDK. Call once at app startup, before any tracking.
 */
export function initialize(config: CypienConfig): void {
  CypienSDKNative.initialize(config as unknown);
}

/**
 * Convenience alias for `initialize(config)`.
 */
export function configure(config: CypienConfig): void {
  initialize(config);
}

/**
 * Track a screen/page view with optional title and extra params.
 */
export function trackScreen(
  screenName: string,
  title?: string,
  params?: Params
): void {
  CypienSDKNative.trackScreen(screenName, title ?? null, params ?? null);
}

/**
 * Track a custom analytics event.
 */
export function track(event: string, params?: Params): void {
  CypienSDKNative.track(event, params ?? null);
}

/**
 * Set or replace the current user ID.
 */
export function setUserId(userId: string): void {
  CypienSDKNative.setUserId(userId);
}

/**
 * Merge key-value pairs into the persistent user properties dictionary.
 */
export function setUserProperties(properties: Record<string, string | number | boolean>): void {
  CypienSDKNative.setUserProperties(properties as unknown);
}

/**
 * Track a search event.
 */
export function trackSearch(query: string, params?: Params): void {
  CypienSDKNative.trackSearch(query, params ?? null);
}

/**
 * Pass an incoming deep-link URL for UTM parsing and override rule matching.
 */
export function handleDeepLink(url: string): void {
  CypienSDKNative.handleDeepLink(url);
}

// ── GDPR / Privacy & Consent ───────────────────────────────────────────────

/**
 * Grant or revoke explicit tracking consent. Telemetry is fail-closed until granted.
 */
export function setTrackingConsent(granted: boolean): void {
  CypienSDKNative.setTrackingConsent(granted);
}

/**
 * Grant or revoke explicit location consent.
 */
export function setLocationConsent(granted: boolean): void {
  CypienSDKNative.setLocationConsent(granted);
}

/** Stop all tracking immediately. Persists across app restarts. */
export function optOut(): void {
  CypienSDKNative.optOut();
}

/** Resume tracking after a previous optOut() call. */
export function optIn(): void {
  CypienSDKNative.optIn();
}

/** Delete all locally stored user data (GDPR Article 17). Also calls optOut(). */
export function deleteUserData(): void {
  CypienSDKNative.deleteUserData();
}

/**
 * Force-start a new session immediately.
 */
export function forceNewSession(): void {
  CypienSDKNative.forceNewSession();
}

/**
 * Reset the user identity (generates a new anonymous user ID).
 */
export function resetUser(): void {
  CypienSDKNative.resetUser();
}

// ── Form tracking ──────────────────────────────────────────────────────────

export function trackFormStart(formId: string, formName?: string): void {
  CypienSDKNative.trackFormStart(formId, formName ?? null);
}

export function trackFormSubmit(
  formId: string,
  formName?: string,
  fields?: Record<string, string>
): void {
  CypienSDKNative.trackFormSubmit(formId, formName ?? null, fields ?? null);
}

// ── E-Commerce ─────────────────────────────────────────────────────────────

export const commerce = {
  trackViewItem(
    item: CypienItem,
    currency: string,
    value?: number,
    extraParams?: Params
  ): void {
    CypienSDKNative.trackViewItem(item as unknown, currency, value ?? null, extraParams ?? null);
  },

  trackViewItemList(
    items: CypienItem[],
    listName?: string,
    listId?: string
  ): void {
    CypienSDKNative.trackViewItemList(items as unknown, listName ?? null, listId ?? null);
  },

  trackSelectItem(item: CypienItem, listName?: string): void {
    CypienSDKNative.trackSelectItem(item as unknown, listName ?? null);
  },

  trackAddToCart(item: CypienItem, currency: string, value?: number): void {
    CypienSDKNative.trackAddToCart(item as unknown, currency, value ?? null);
  },

  trackRemoveFromCart(item: CypienItem, currency: string, value?: number): void {
    CypienSDKNative.trackRemoveFromCart(item as unknown, currency, value ?? null);
  },

  trackViewCart(items: CypienItem[], currency: string, value?: number): void {
    CypienSDKNative.trackViewCart(items as unknown, currency, value ?? null);
  },

  trackBeginCheckout(
    items: CypienItem[],
    currency: string,
    value?: number,
    coupon?: string
  ): void {
    CypienSDKNative.trackBeginCheckout(items as unknown, currency, value ?? null, coupon ?? null);
  },

  trackPurchase(
    transactionId: string,
    items: CypienItem[],
    currency: string,
    value: number,
    options?: {
      tax?: number;
      shipping?: number;
      coupon?: string;
      paymentMethod?: string;
    }
  ): void {
    CypienSDKNative.trackPurchase(
      transactionId,
      items as unknown,
      currency,
      value,
      options?.tax ?? null,
      options?.shipping ?? null,
      options?.coupon ?? null,
      options?.paymentMethod ?? null
    );
  },

  trackAddPaymentInfo(
    items: CypienItem[],
    currency: string,
    value?: number,
    paymentType?: string
  ): void {
    CypienSDKNative.trackAddPaymentInfo(items as unknown, currency, value ?? null, paymentType ?? null);
  },

  trackAddShippingInfo(
    items: CypienItem[],
    currency: string,
    value?: number,
    shippingTier?: string
  ): void {
    CypienSDKNative.trackAddShippingInfo(items as unknown, currency, value ?? null, shippingTier ?? null);
  },
};

// ── Interest (Phase 2) ────────────────────────────────────────────────────

/**
 * Get the user's current interest (from backend or override).
 */
export function getCurrentInterest(): Promise<string | null> {
  return CypienSDKNative.getCurrentInterest() as Promise<string | null>;
}

/**
 * Get the user's sub-interests derived from interest hierarchy.
 */
export function getCurrentSubInterests(): Promise<string[]> {
  return CypienSDKNative.getCurrentSubInterests() as Promise<string[]>;
}

/**
 * Manually detect interest based on source/userType/trigger rules.
 */
export function interestDetect(params: InterestDetectParams): void {
  CypienSDKNative.interestDetect(params.source, params.userType, params.trigger);
}

// ── Content (Phase 2) ─────────────────────────────────────────────────────

export const content = {
  /**
   * Fetch personalized description for a product/content slot.
   */
  fetchDescription(params: FetchDescriptionParams): Promise<ContentResult> {
    return CypienSDKNative.fetchDescription(
      params.sku, params.tag, params.category ?? null, params.lang ?? null
    ) as Promise<ContentResult>;
  },

  /**
   * Fetch dynamic image for a content slot.
   */
  fetchImage(params: FetchImageParams): Promise<ContentResult> {
    return CypienSDKNative.fetchImage(
      params.tag, params.lang ?? null
    ) as Promise<ContentResult>;
  },
};

// ── A/B Test (Phase 3) ────────────────────────────────────────────────────

export const abTest = {
  /**
   * Check if user is in variant group for a test. Returns true/false/null.
   */
  isInVariant(testUid: string): Promise<boolean | null> {
    return CypienSDKNative.abTestIsInVariant(testUid) as Promise<boolean | null>;
  },

  /**
   * Get variant assignment: "variant", "control", or null.
   */
  getVariant(testUid: string): Promise<ABTestVariant> {
    return CypienSDKNative.abTestGetVariant(testUid) as Promise<ABTestVariant>;
  },

  /**
   * Manually evaluate A/B tests for a screen.
   */
  evaluate(screenName: string, sku?: string): void {
    CypienSDKNative.abTestEvaluate(screenName, sku ?? null);
  },
};

// ── Experiment V2 (Phase 2) ───────────────────────────────────────────────

/**
 * Resolves the deterministic `MURMUR3_32_BPS_V1` arm for `experimentKey`.
 */
export function getExperimentArm(
  experimentKey: string
): Promise<ExperimentV2ArmAssignment | null> {
  return CypienSDKNative.getExperimentArm(
    experimentKey
  ) as Promise<ExperimentV2ArmAssignment | null>;
}

/**
 * Tracks a canonical `cypien_experiment_exposed` event for `experimentKey`.
 */
export function trackExperimentExposure(
  experimentKey: string,
  surface = 'mobile_app',
  placementKey?: string
): void {
  CypienSDKNative.trackExperimentExposure(experimentKey, surface, placementKey ?? null);
}

export const experiments = {
  getArm: getExperimentArm,
  trackExposure: trackExperimentExposure,
};

// ── Recommendations (Phase 2) ─────────────────────────────────────────────

/**
 * Fetches JSON recommendation cards from `GET /sdk/v1/recommendations/:slotKey`.
 */
export function fetchRecommendations(
  slotKey: string,
  options?: FetchRecommendationsOptions
): Promise<CypienRecommendationResult> {
  return CypienSDKNative.fetchRecommendations(
    slotKey,
    options?.sku ?? null,
    options?.limit ?? null
  ) as Promise<CypienRecommendationResult>;
}

/**
 * Hydrates locally tracked recently viewed SKUs via `GET /script/products/v1/cards`.
 */
export function fetchRecentlyViewed(limit = 10): Promise<CypienProductCard[]> {
  return CypienSDKNative.fetchRecentlyViewed(limit) as Promise<CypienProductCard[]>;
}

/**
 * Emits `cypien_recommendation_impression` when recommended cards become visible.
 */
export function trackRecommendationImpression(
  slotKey: string,
  cards: CypienProductCard[],
  strategy?: string,
  listingUid?: string
): void {
  CypienSDKNative.trackRecommendationImpression(
    slotKey,
    cards as unknown,
    strategy ?? null,
    listingUid ?? null
  );
}

/**
 * Emits `cypien_recommendation_click` when a user taps a recommended product card.
 */
export function trackRecommendationClick(
  slotKey: string,
  card: CypienProductCard,
  rank?: number,
  strategy?: string,
  listingUid?: string
): void {
  CypienSDKNative.trackRecommendationClick(
    slotKey,
    card as unknown,
    rank ?? null,
    strategy ?? null,
    listingUid ?? null
  );
}

export const recommendations = {
  fetch: fetchRecommendations,
  fetchRecentlyViewed,
  trackImpression: trackRecommendationImpression,
  trackClick: trackRecommendationClick,
};

// ── Event Listeners (Phase 2-4) ───────────────────────────────────────────

const eventEmitter = new NativeEventEmitter(NativeModules.CypienSDK);

/**
 * Listen for interest updates.
 * @returns Unsubscribe function.
 */
export function onInterestUpdated(callback: (interest: string) => void): () => void {
  const sub = eventEmitter.addListener('CypienInterestUpdated', callback);
  return () => sub.remove();
}

/**
 * Listen for dynamic content actions (show/hide/replace).
 * @returns Unsubscribe function.
 */
export function onDynamicAction(callback: (action: DynamicAction) => void): () => void {
  const sub = eventEmitter.addListener('CypienDynamicAction', callback);
  return () => sub.remove();
}

/** Listen for dynamic listings eligible for the current screen and audience. */
export function onDynamicListing(callback: (listing: DynamicListing) => void): () => void {
  const sub = eventEmitter.addListener('CypienDynamicListing', callback);
  return () => sub.remove();
}

/**
 * Listen for trigger events (popup, banner, toast, bottomSheet, ghostDiv).
 * @returns Unsubscribe function.
 */
export function onTrigger(callback: (trigger: TriggerEvent) => void): () => void {
  const sub = eventEmitter.addListener('CypienTrigger', callback);
  return () => sub.remove();
}

// ── WebView Bridge ─────────────────────────────────────────────────────────

const DEFAULT_WEBVIEW_PLATFORM: 'webview_ios' | 'webview_android' =
  Platform.OS === 'ios' ? 'webview_ios' : 'webview_android';

/**
 * Fetch the current native SDK identity & consent snapshot for WebView injection.
 */
export function getWebViewBridgeContext(): Promise<CypienWebViewBridgeContext> {
  return CypienSDKNative.getWebViewBridgeContext() as Promise<CypienWebViewBridgeContext>;
}

/**
 * Build the `injectedJavaScriptBeforeContentLoaded` script for `react-native-webview`
 * that exposes `window.__cypienNativeBridge`.
 */
export function getCypienWebViewInjectedJS(
  context: Partial<CypienWebViewBridgeContext> = {}
): string {
  const payload: CypienWebViewBridgeContext = {
    protocol: 1,
    platform: context.platform ?? DEFAULT_WEBVIEW_PLATFORM,
    anonymousId: context.anonymousId ?? '',
    sessionId: context.sessionId ?? '',
    ...(context.userId ? { userId: context.userId } : {}),
    trackingConsent: context.trackingConsent ?? false,
    appVersion: context.appVersion ?? 'unknown',
    sdkVersion: context.sdkVersion ?? '2.0.0',
    apiKey: context.apiKey ?? '',
  };
  return `(function(){try{window.__cypienNativeBridge=Object.freeze(${JSON.stringify(payload)});}catch(e){}})();true;`;
}

/**
 * React hook returning `injectedJavaScriptBeforeContentLoaded` and `onMessage` props
 * ready to spread onto a `react-native-webview` `<WebView />`.
 */
export function useCypienWebViewProps(
  onUserMessage?: (event: CypienWebViewMessageEvent) => void
): CypienWebViewProps {
  const [context, setContext] = useState<Partial<CypienWebViewBridgeContext>>({});

  useEffect(() => {
    let mounted = true;
    getWebViewBridgeContext()
      .then((ctx) => {
        if (mounted && ctx) setContext(ctx);
      })
      .catch(() => {});
    return () => {
      mounted = false;
    };
  }, []);

  const injectedJavaScriptBeforeContentLoaded = useMemo(
    () => getCypienWebViewInjectedJS(context),
    [context]
  );

  const onMessage = useCallback(
    (event: CypienWebViewMessageEvent) => {
      try {
        const parsed = JSON.parse(event?.nativeEvent?.data ?? '{}') as Record<string, unknown>;
        const action = (parsed.type ?? parsed.action) as string | undefined;
        if (action === 'setTrackingConsent') {
          const granted =
            typeof parsed.granted === 'boolean'
              ? parsed.granted
              : typeof parsed.trackingConsent === 'boolean'
                ? parsed.trackingConsent
                : null;
          if (granted !== null) setTrackingConsent(granted);
        } else if (action === 'setLocationConsent' && typeof parsed.granted === 'boolean') {
          setLocationConsent(parsed.granted);
        } else if (action === 'setUserId' && typeof parsed.userId === 'string' && parsed.userId) {
          setUserId(parsed.userId);
        } else if (action === 'resetUser') {
          resetUser();
        }
      } catch {
        // Non-Cypien WebView message; forward to host handler.
      }
      onUserMessage?.(event);
    },
    [onUserMessage]
  );

  return { injectedJavaScriptBeforeContentLoaded, onMessage };
}

// ── GenUI In-App & Zero-Upload Studio (Phase 3) ────────────────────────────

export const inApp = {
  /** Present a GenUI HTML preview immediately (bypassing frequency caps). */
  showPreview(
    htmlOrOptions: string | ShowInAppPreviewOptions,
    presentation: CypienInAppPresentation = 'popup',
    layerUid = 'studio_preview',
    name = 'Studio Preview'
  ): void {
    if (typeof htmlOrOptions === 'string') {
      CypienSDKNative.showInAppPreview(htmlOrOptions, presentation, layerUid, name);
    } else {
      CypienSDKNative.showInAppPreview(
        htmlOrOptions.html,
        htmlOrOptions.presentation ?? 'popup',
        htmlOrOptions.layerUid ?? 'studio_preview',
        htmlOrOptions.name ?? 'Studio Preview'
      );
    }
  },

  /** Refresh the GenUI in-app manifest from `GET /sdk/v1/in-app/manifest`. */
  refreshManifest(): Promise<void> {
    return CypienSDKNative.refreshInAppManifest() as Promise<void>;
  },

  /** Dismiss any currently visible GenUI in-app overlay. */
  dismiss(): void {
    CypienSDKNative.dismissInApp();
  },
};

export const studio = {
  /** Pair with a Zero-Upload Studio session token and start live preview polling. */
  pair(token: string): void {
    CypienSDKNative.studioPair(token);
  },

  /** Unpair the active Studio session and stop polling. */
  unpair(): void {
    CypienSDKNative.studioUnpair();
  },

  /** Capture a privacy-safe JPEG snapshot of the current screen and upload to Studio. */
  snapCurrentScreen(screenName?: string): void {
    CypienSDKNative.studioSnapCurrentScreen(screenName ?? null);
  },
};

// ── Remote Control & Diagnostics (CYP-2141) ────────────────────────────────

/** Returns the current resolved remote config (kill-switch, module toggles, sampling, OTA bridge override). */
export function getRemoteConfig(): Promise<CypienRemoteConfig> {
  return CypienSDKNative.getRemoteConfig() as Promise<CypienRemoteConfig>;
}

/** Whether the SDK is globally enabled (kill-switch & version blocking). */
export function isSdkEnabled(): Promise<boolean> {
  return CypienSDKNative.isSdkEnabled() as Promise<boolean>;
}

/** Whether a specific SDK module is enabled by remote config. */
export function isModuleEnabled(module: CypienRemoteModule): Promise<boolean> {
  return CypienSDKNative.isModuleEnabled(module) as Promise<boolean>;
}

/** Reports a throttled, PII-free diagnostic event to `POST /sdk/v1/diagnostics`. */
export function reportDiagnostic(
  module: string,
  severity: CypienDiagnosticSeverity,
  errorCode: string,
  message: string,
  screenName?: string
): void {
  CypienSDKNative.reportDiagnostic(module, severity, errorCode, message, screenName ?? null);
}

// ── Namespace export ───────────────────────────────────────────────────────

export const Cypien = {
  initialize,
  configure,
  setTrackingConsent,
  setLocationConsent,
  trackScreen,
  track,
  trackSearch,
  trackFormStart,
  trackFormSubmit,
  setUserId,
  setUserProperties,
  resetUser,
  forceNewSession,
  handleDeepLink,
  optOut,
  optIn,
  deleteUserData,
  getCurrentInterest,
  getCurrentSubInterests,
  interestDetect,
  getWebViewBridgeContext,
  getExperimentArm,
  trackExperimentExposure,
  fetchRecommendations,
  fetchRecentlyViewed,
  trackRecommendationImpression,
  trackRecommendationClick,
  getRemoteConfig,
  isSdkEnabled,
  isModuleEnabled,
  reportDiagnostic,
  commerce,
  content,
  abTest,
  experiments,
  recommendations,
  inApp,
  studio,
};

// ── Platform info ──────────────────────────────────────────────────────────

export const platformOS: 'ios' | 'android' | 'web' = Platform.OS as 'ios' | 'android' | 'web';
