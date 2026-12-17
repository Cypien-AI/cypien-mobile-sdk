// ── Enums ─────────────────────────────────────────────────────────────────────

export type CypienPathMatchType =
  | 'contains'
  | 'exact'
  | 'startsWith'
  | 'endsWith'
  | 'regex';

export type CypienScreenType =
  | 'detail'
  | 'list'
  | 'cart'
  | 'checkout'
  | 'search'
  | 'home'
  | 'form'
  | 'other';

export type CypienEventType =
  | 'purchase'
  | 'begin_checkout'
  | 'add_to_cart'
  | 'remove_from_cart'
  | 'view_cart'
  | 'view_item'
  | 'view_item_list'
  | 'select_item'
  | 'add_payment_info'
  | 'add_shipping_info'
  | 'add_to_wishlist'
  | 'sign_up'
  | 'login'
  | 'search'
  | 'share'
  | 'generate_lead'
  | 'form_start'
  | 'form_submit'
  | 'form_input_fill'
  | 'screen_view'
  | 'cypien_screen_view'
  | 'element_tap';

// ── Workspace settings ─────────────────────────────────────────────────────

export interface CypienPageRule {
  path: string;
  matchType: CypienPathMatchType;
  type: CypienScreenType;
  /** Event to fire automatically on matching screen */
  autoEvent?: CypienEventType;
}

export interface CypienFormRule {
  formId: string;
  type: CypienEventType;
  trackFieldDetails?: boolean;
}

export interface CypienConversionRule {
  event: CypienEventType;
  path?: string;
  matchType?: CypienPathMatchType;
}

export interface CypienWorkspacePageSettings {
  excludePaths?: string[];
  pages: CypienPageRule[];
}

export interface CypienWorkspaceConversionSettings {
  conversionEvents: CypienConversionRule[];
  forms: CypienFormRule[];
}

export interface CypienWorkspaceSettings {
  pageSettings: CypienWorkspacePageSettings;
  conversionSettings: CypienWorkspaceConversionSettings;
  /** URL pattern for automatic network tracking (opt-in) */
  networkPattern?: string;
}

// ── Config ─────────────────────────────────────────────────────────────────

export type CypienEnvironment = 'production';

export interface CypienConfig {
  /** Workspace identifier — get from Cypien dashboard */
  workspaceId: string;
  /** API key — optional, not enforced yet. Will be used in a future security phase. */
  apiKey?: string;
  /** Backend environment. Default: 'production'. Developer doesn't need to enter a URL. */
  environment?: CypienEnvironment;
  /** Override endpoint URL (for custom/self-hosted backends). If omitted, uses environment default. */
  endpointURL?: string;
  /** Pass null/undefined to have the SDK fetch settings from the backend automatically. */
  workspaceSettings?: CypienWorkspaceSettings;
  debugMode?: boolean;
  /** Emit interval in seconds (default 15) */
  emitInterval?: number;
  /** Automatically intercept network requests (default false) */
  autoInterceptNetwork?: boolean;
  /** Android geofence slots allocated by the host app. Zero disables geofencing. */
  maxCypienGeofences?: number;
}

// ── E-Commerce ─────────────────────────────────────────────────────────────

export interface CypienItem {
  itemId: string;
  itemName: string;
  currency?: string;
  price?: number;
  quantity?: number;
  itemBrand?: string;
  itemCategory?: string;
  itemVariant?: string;
  index?: number;
  itemListId?: string;
  itemListName?: string;
  discount?: number;
  coupon?: string;
}

// ── Params ─────────────────────────────────────────────────────────────────

export type Params = Record<string, string | number | boolean | null>;

// ── Interest (Phase 2) ────────────────────────────────────────────────────

export interface InterestDetectParams {
  source: string;
  userType: string;
  trigger: string;
}

// ── Content (Phase 2) ─────────────────────────────────────────────────────

export interface ContentResult {
  type: 'description' | 'image' | 'empty' | 'error';
  text?: string;
  imageUrl?: string;
  error?: string;
}

export interface FetchDescriptionParams {
  sku: string;
  tag: string;
  category?: string;
  lang?: string;
}

export interface FetchImageParams {
  tag: string;
  lang?: string;
}

// ── A/B Test (Phase 3) ────────────────────────────────────────────────────

export type ABTestVariant = 'variant' | 'control' | null;

// ── Dynamic Content (Phase 3) ─────────────────────────────────────────────

export interface DynamicAction {
  type: 'show' | 'hide' | 'replace';
  tag: string;
  content?: {
    type: string;
    url?: string;
    text?: string;
    link?: string;
  };
}

export interface DynamicListing {
  uid: string;
  html: string;
  templateType?: string;
  pageTitle?: string;
  segmentId?: string;
}

// ── Triggers (Phase 4) ───────────────────────────────────────────────────

export interface TriggerEvent {
  uid: string;
  type: 'popup' | 'banner' | 'toast' | 'bottomSheet' | 'ghostDiv';
  content: {
    title?: string;
    body?: string;
    imageUrl?: string;
    ctaText?: string;
    ctaLink?: string;
  };
}

// ── WebView Bridge ────────────────────────────────────────────────────────

export interface CypienWebViewBridgeContext {
  protocol: 1;
  platform: 'webview_ios' | 'webview_android';
  anonymousId: string;
  sessionId: string;
  userId?: string;
  trackingConsent: boolean;
  appVersion: string;
  sdkVersion: string;
  apiKey: string;
}

export interface CypienWebViewMessageEvent {
  nativeEvent: {
    data: string;
  };
}

export interface CypienWebViewProps {
  injectedJavaScriptBeforeContentLoaded: string;
  onMessage: (event: CypienWebViewMessageEvent) => void;
}


// ── Experiment V2 (Phase 2) ───────────────────────────────────────────────

export interface ExperimentV2Binding {
  uid: string;
  moduleType: string;
  resourceUid: string;
  resourceRevision?: string | null;
  placementKeys: string[];
  sortOrder: number;
}

export interface ExperimentV2ArmAssignment {
  experimentUid: string;
  experimentKey: string;
  revisionUid: string;
  armUid: string;
  armKey: string;
  armName: string;
  isControl: boolean;
  bucket: number;
  normalizedBucket: number;
  isPreviewOverride: boolean;
  bindings: ExperimentV2Binding[];
}

// ── Recommendations (Phase 2) ─────────────────────────────────────────────

export interface CypienProductCard {
  id: string;
  sku?: string;
  name: string;
  url?: string;
  imageUrl?: string;
  price?: number;
  oldPrice?: number;
  currency?: string;
  priceLabel?: string;
  category?: string;
  brand?: string;
  inStock?: boolean;
  rank?: number;
  score?: number;
}

export interface CypienRecommendationResult {
  slotKey: string;
  strategy?: string;
  listingUid?: string;
  title?: string;
  cards: CypienProductCard[];
}

export interface FetchRecommendationsOptions {
  sku?: string;
  limit?: number;
}

// ── GenUI In-App & Zero-Upload Studio (Phase 3) ───────────────────────────

export type CypienInAppPresentation =
  | 'popup'
  | 'bottom_sheet'
  | 'banner'
  | 'toast'
  | 'inline_slot';

export interface CypienInAppMessage {
  layerUid: string;
  name: string;
  presentation: CypienInAppPresentation;
  html: string;
  slotKey?: string;
  screenPattern?: string;
  maxShowCount?: number;
  cooldownHours?: number;
}

export interface ShowInAppPreviewOptions {
  html: string;
  presentation?: CypienInAppPresentation;
  layerUid?: string;
  name?: string;
}

// ── Remote Control & Diagnostics (CYP-2141) ───────────────────────────────

export type CypienRemoteModule =
  | 'tracking'
  | 'experiments'
  | 'recommendations'
  | 'inAppGenUi'
  | 'studioPairing';

export interface CypienRemoteModulesConfig {
  tracking: boolean;
  experiments: boolean;
  recommendations: boolean;
  inAppGenUi: boolean;
  studioPairing: boolean;
}

export interface CypienRemoteConfig {
  sdkEnabled: boolean;
  effectiveEnabled: boolean;
  modules: CypienRemoteModulesConfig;
  disabledSdkVersions: string[];
  disabledAppVersions: string[];
  flushIntervalSec: number;
  maxBatchSize: number;
  sampleRate: number;
  inAppCooldownSec: number;
  debugDeviceIds: string[];
  webViewBridgeOverrideJs?: string | null;
}

export type CypienDiagnosticSeverity = 'info' | 'warn' | 'error';
