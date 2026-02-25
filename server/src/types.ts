// ── Inbound payload (sent by iOS / Android SDK) ───────────────────────────

export interface CypienDevice {
  model?: string;
  os?: string;
  os_version?: string;
  app_version?: string;
  network?: 'wifi' | 'cellular' | 'none' | string;
  screen_width?: number;
  screen_height?: number;
  language?: string;
  timezone?: string;
}

export interface CypienEvent {
  event: string;
  timestamp: number;
  workspace_id: string;
  user_id: string;
  session_id?: string;
  session_number?: number;
  engagement_time_msec?: number;
  screen_name?: string;
  screen_type?: string;
  user_properties?: Record<string, unknown>;
  // Segment scores
  segment_quick_scanner?: number;
  segment_simple_visitor?: number;
  segment_detail_oriented?: number;
  segment_dominant?: string;
  segment_confidence?: number;
  // Pattern scores
  pattern_dominant?: string;
  pattern_confidence?: number;
  // Risk scores
  bounce_risk?: number;
  conversion_intent?: number;
  // Arbitrary event parameters
  [key: string]: unknown;
}

export interface CypienBatch {
  events: CypienEvent[];
  sent_at: number;
  workspace_id: string;
  api_key: string;
  device: CypienDevice;
}

// ── Auth store ────────────────────────────────────────────────────────────────

/** Map of workspaceId → apiKey loaded from CYPIEN_API_KEYS env var */
export type ApiKeyStore = Map<string, string>;
