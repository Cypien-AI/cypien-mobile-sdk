import { NativeModules, Platform } from 'react-native';
import type {
  CypienConfig,
  CypienItem,
  Params,
} from './types';

export * from './types';

// ── Native module resolution ───────────────────────────────────────────────

const LINKING_ERROR =
  `The package '@cypien/react-native-sdk' doesn't seem to be linked. ` +
  `Make sure to run pod install (iOS) or rebuild the project (Android), ` +
  `and verify that the native module is registered.\n\n`;

const CypienSDKNative: Record<string, (...args: unknown[]) => Promise<void>> =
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
 * Track a custom GA4 event.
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

// ── GDPR / Privacy ─────────────────────────────────────────────────────────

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

// ── Platform info ──────────────────────────────────────────────────────────

export const platformOS: 'ios' | 'android' | 'web' = Platform.OS as 'ios' | 'android' | 'web';
