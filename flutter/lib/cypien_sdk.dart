library cypien_sdk;

import 'dart:convert';
import 'package:flutter/services.dart';
import 'src/types.dart';

export 'src/types.dart';
export 'src/studio_relay_client.dart';

// ── Channel ────────────────────────────────────────────────────────────────

const MethodChannel _channel = MethodChannel('io.cypien.sdk/methods');

// ── Main v2 Namespace ──────────────────────────────────────────────────────

/// Main entry point for the Cypien Flutter SDK v2.
///
/// Wraps the native iOS (Swift) and Android (Kotlin) v2 SDKs via `MethodChannel`.
abstract final class Cypien {
  /// E-Commerce tracking helpers.
  static const CypienCommerceApi commerce = CypienCommerceApi._();

  /// Experiment V2 (`MURMUR3_32_BPS_V1` deterministic bucketing + manifest + QA preview).
  static const CypienExperimentsApi experiments = CypienExperimentsApi._();

  /// Native JSON Recommendations + local `RECENTLY_VIEWED` tracking.
  static const CypienRecommendationsApi recommendations =
      CypienRecommendationsApi._();

  /// GenUI In-App Messaging API (`popup`, `bottomSheet`, `banner`, `toast`, `inlineSlot`).
  static const CypienInAppApi inApp = CypienInAppApi._();

  /// Zero-Upload Studio Pair & Snap API (`cypien-studio?session=<token>`).
  static const CypienStudioApi studio = CypienStudioApi._();

  /// Initialize the Cypien SDK. Call once in `main` before `runApp`.
  static Future<void> initialize(CypienConfig config) =>
      _channel.invokeMethod<void>('initialize', config.toMap());

  /// Grant or revoke explicit tracking consent. Telemetry is fail-closed until granted.
  static Future<void> setTrackingConsent(bool granted) =>
      _channel.invokeMethod<void>('setTrackingConsent', {'granted': granted});

  /// Grant or revoke explicit location consent.
  static Future<void> setLocationConsent(bool granted) =>
      _channel.invokeMethod<void>('setLocationConsent', {'granted': granted});

  /// Track a screen/page view.
  static Future<void> trackScreen(
    String screenName, {
    String? path,
    String? title,
    Map<String, dynamic>? params,
  }) =>
      _channel.invokeMethod<void>('trackScreen', {
        'screenName': screenName,
        if (path != null) 'path': path,
        if (title != null) 'title': title,
        if (params != null) 'params': params,
      });

  /// Track a custom analytics event.
  static Future<void> track(
    String eventName, {
    Map<String, dynamic>? params,
  }) =>
      _channel.invokeMethod<void>('track', {
        'event': eventName,
        if (params != null) 'params': params,
      });

  /// Set or replace the current user ID.
  static Future<void> setUserId(String userId) =>
      _channel.invokeMethod<void>('setUserId', {'userId': userId});

  /// Merge key-value pairs into the persistent user properties dictionary.
  static Future<void> setUserProperties(Map<String, dynamic> properties) =>
      _channel.invokeMethod<void>(
        'setUserProperties',
        {'properties': properties},
      );

  /// Reset the user identity (generates a new anonymous ID).
  static Future<void> resetUser() => _channel.invokeMethod<void>('resetUser');

  /// Force-start a new session immediately.
  static Future<void> forceNewSession() =>
      _channel.invokeMethod<void>('forceNewSession');

  /// Track a search event.
  static Future<void> trackSearch(
    String query, {
    Map<String, dynamic>? params,
  }) =>
      _channel.invokeMethod<void>('trackSearch', {
        'query': query,
        if (params != null) 'params': params,
      });

  /// Stop all tracking immediately. Persists across app restarts.
  /// Call [optIn] to resume.
  static Future<void> optOut() => _channel.invokeMethod<void>('optOut');

  /// Resume tracking after a previous [optOut] call.
  static Future<void> optIn() => _channel.invokeMethod<void>('optIn');

  /// Delete all locally stored user data (GDPR Article 17 — right to erasure).
  /// Also calls [optOut] internally.
  static Future<void> deleteUserData() =>
      _channel.invokeMethod<void>('deleteUserData');

  /// Pass an incoming deep-link URL for UTM parsing, override rules, and Experiment V2 QA preview.
  static Future<void> handleDeepLink(String url) =>
      _channel.invokeMethod<void>('handleDeepLink', {'url': url});

  /// Notify SDK that a form was started.
  static Future<void> trackFormStart(String formId, {String? formName}) =>
      _channel.invokeMethod<void>('trackFormStart', {
        'formId': formId,
        if (formName != null) 'formName': formName,
      });

  /// Notify SDK that a form was submitted.
  static Future<void> trackFormSubmit(
    String formId, {
    String? formName,
    Map<String, String>? fields,
  }) =>
      _channel.invokeMethod<void>('trackFormSubmit', {
        'formId': formId,
        if (formName != null) 'formName': formName,
        if (fields != null) 'fields': fields,
      });

  /// Fetch the current native SDK identity & consent snapshot for WebView injection.
  static Future<CypienWebViewBridgeContext> getWebViewBridgeContext() async {
    final raw = await _channel.invokeMethod<Object?>('getWebViewBridgeContext');
    if (raw is Map<Object?, Object?>) {
      return CypienWebViewBridgeContext.fromMap(raw);
    }
    return const CypienWebViewBridgeContext(
      platform: 'webview_flutter',
      anonymousId: '',
      sessionId: '',
      trackingConsent: false,
    );
  }

  /// Fetch the current resolved remote config (kill-switch, module toggles, sampling, OTA bridge override).
  static Future<CypienRemoteConfig> getRemoteConfig() async {
    final raw = await _channel.invokeMethod<Object?>('getRemoteConfig');
    if (raw is Map<Object?, Object?>) {
      return CypienRemoteConfig.fromMap(raw);
    }
    return const CypienRemoteConfig();
  }

  /// Whether the SDK is globally enabled (kill-switch & version blocking).
  static Future<bool> isSdkEnabled() async {
    final enabled = await _channel.invokeMethod<bool>('isSdkEnabled');
    return enabled ?? true;
  }

  /// Whether a specific SDK module is enabled by remote config.
  static Future<bool> isModuleEnabled(CypienRemoteModule module) async {
    final enabled = await _channel.invokeMethod<bool>(
      'isModuleEnabled',
      {'module': module.wireName},
    );
    return enabled ?? true;
  }

  /// Reports a throttled, PII-free diagnostic event to `POST /sdk/v1/diagnostics`.
  static Future<void> reportDiagnostic(
    String module,
    CypienDiagnosticSeverity severity,
    String errorCode,
    String message, {
    String? screenName,
  }) =>
      _channel.invokeMethod<void>('reportDiagnostic', {
        'module': module,
        'severity': severity.wireValue,
        'errorCode': errorCode,
        'message': message,
        if (screenName != null) 'screenName': screenName,
      });
}

// ── Experiment V2 API ──────────────────────────────────────────────────────

final class CypienExperimentsApi {
  const CypienExperimentsApi._();

  /// Fetches (or uses cached) Experiment V2 manifest and resolves the deterministic
  /// `MURMUR3_32_BPS_V1` arm for [experimentKey].
  Future<CypienExperimentArm?> getArm(String experimentKey) async {
    final raw = await _channel.invokeMethod<Object?>(
      'getExperimentArm',
      {'experimentKey': experimentKey},
    );
    if (raw is Map<Object?, Object?>) {
      return CypienExperimentArm.fromMap(raw);
    }
    return null;
  }

  /// Synchronously resolves the arm from the cached manifest without network I/O.
  Future<CypienExperimentArm?> cachedArm(String experimentKey) async {
    final raw = await _channel.invokeMethod<Object?>(
      'getCachedExperimentArm',
      {'experimentKey': experimentKey},
    );
    if (raw is Map<Object?, Object?>) {
      return CypienExperimentArm.fromMap(raw);
    }
    return null;
  }

  /// Refreshes the Experiment V2 manifest from the backend.
  Future<void> refreshManifest({bool force = true}) =>
      _channel.invokeMethod<void>(
        'refreshExperimentsManifest',
        {'force': force},
      );

  /// Tracks a canonical `cypien_experiment_exposed` event, deduplicated per session.
  Future<void> trackExposure(
    String experimentKey, {
    String surface = 'mobile_app',
    String? placementKey,
    String? bindingUid,
    String? moduleType,
  }) =>
      _channel.invokeMethod<void>('trackExperimentExposure', {
        'experimentKey': experimentKey,
        'surface': surface,
        if (placementKey != null) 'placementKey': placementKey,
        if (bindingUid != null) 'bindingUid': bindingUid,
        if (moduleType != null) 'moduleType': moduleType,
      });

  /// Manually sets a QA preview override (`"control"`, `"variant"`, arm key, or `null`/`"off"` to clear).
  Future<void> setPreviewOverride(String? armOverride) =>
      _channel.invokeMethod<void>(
        'setExperimentPreviewOverride',
        {'armOverride': armOverride},
      );

  /// Clears all QA preview overrides.
  Future<void> clearPreviewOverride() =>
      _channel.invokeMethod<void>('clearExperimentPreviewOverride');
}

// ── Recommendations API ────────────────────────────────────────────────────

final class CypienRecommendationsApi {
  const CypienRecommendationsApi._();

  /// Fetches JSON recommendation cards from `GET /sdk/v1/recommendations/{slotKey}`.
  Future<CypienRecommendationResult> fetch(
    String slotKey, {
    String? sku,
    int limit = 10,
  }) async {
    final raw = await _channel.invokeMethod<Object?>('fetchRecommendations', {
      'slotKey': slotKey,
      if (sku != null) 'sku': sku,
      'limit': limit,
    });
    if (raw is Map<Object?, Object?>) {
      return CypienRecommendationResult.fromMap(raw, fallbackSlotKey: slotKey);
    }
    return CypienRecommendationResult(slotKey: slotKey);
  }

  /// Hydrates locally tracked recently viewed SKUs via `GET /script/products/v1/cards`.
  Future<List<CypienProductCard>> fetchRecentlyViewed({int limit = 10}) async {
    final raw = await _channel.invokeMethod<Object?>(
      'fetchRecentlyViewed',
      {'limit': limit},
    );
    if (raw is List) {
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(CypienProductCard.fromMap)
          .toList(growable: false);
    }
    return const [];
  }

  /// Records a viewed product SKU into the local `RECENTLY_VIEWED` store (max 50, 30-day TTL).
  Future<void> recordViewedProduct(String sku) =>
      _channel.invokeMethod<void>('recordViewedProduct', {'sku': sku});

  /// Emits `cypien_recommendation_impression` when recommended cards become visible.
  Future<void> trackImpression(
    String slotKey,
    List<CypienProductCard> cards, {
    String? strategy,
    String? listingUid,
  }) =>
      _channel.invokeMethod<void>('trackRecommendationImpression', {
        'slotKey': slotKey,
        'cards': cards.map((c) => c.toMap()).toList(),
        if (strategy != null) 'strategy': strategy,
        if (listingUid != null) 'listingUid': listingUid,
      });

  /// Emits `cypien_recommendation_click` when a user taps a recommended product card.
  Future<void> trackClick(
    String slotKey,
    CypienProductCard card, {
    int? rank,
    String? strategy,
    String? listingUid,
  }) =>
      _channel.invokeMethod<void>('trackRecommendationClick', {
        'slotKey': slotKey,
        'card': card.toMap(),
        if (rank != null) 'rank': rank,
        if (strategy != null) 'strategy': strategy,
        if (listingUid != null) 'listingUid': listingUid,
      });
}

// ── WebView Bridge Helper (for webview_flutter) ────────────────────────────

/// Helpers for bridging native Cypien identity & consent into `webview_flutter`.
abstract final class CypienWebViewBridge {
  /// Recommended `JavaScriptChannel` name for `webview_flutter` consent/identity sync.
  static const String channelName = 'CypienFlutter';

  /// Builds the JavaScript snippet to evaluate in `webview_flutter`
  /// (`controller.runJavaScript(CypienWebViewBridge.injectedJS(context))`)
  /// so `cro.js` reads `window.__cypienNativeBridge` with shared identity & consent.
  static String injectedJS(CypienWebViewBridgeContext context) {
    final json = jsonEncode(context.toMap());
    return '(function(){try{window.__cypienNativeBridge=Object.freeze($json);}catch(e){}})();';
  }

  /// Handles a JSON message received from a `webview_flutter` `JavaScriptChannel`
  /// (`onMessageReceived: (msg) => CypienWebViewBridge.handleMessage(msg.message)`).
  ///
  /// Returns `true` if the message was a recognized Cypien bridge action.
  static Future<bool> handleMessage(String rawMessage) async {
    try {
      final decoded = jsonDecode(rawMessage);
      if (decoded is! Map<String, dynamic>) return false;
      final action = (decoded['type'] ?? decoded['action']) as String?;
      switch (action) {
        case 'setTrackingConsent':
          final granted = decoded['granted'] is bool
              ? decoded['granted'] as bool
              : decoded['trackingConsent'] is bool
                  ? decoded['trackingConsent'] as bool
                  : null;
          if (granted == null) return false;
          await Cypien.setTrackingConsent(granted);
          return true;
        case 'setLocationConsent':
          final granted = decoded['granted'];
          if (granted is! bool) return false;
          await Cypien.setLocationConsent(granted);
          return true;
        case 'setUserId':
          final userId = decoded['userId'];
          if (userId is! String || userId.isEmpty) return false;
          await Cypien.setUserId(userId);
          return true;
        case 'resetUser':
          await Cypien.resetUser();
          return true;
        default:
          return false;
      }
    } catch (_) {
      return false;
    }
  }
}

// ── E-Commerce API ─────────────────────────────────────────────────────────

final class CypienCommerceApi {
  const CypienCommerceApi._();

  Future<void> trackViewItem(
    CypienItem item,
    String currency, {
    double? value,
    Map<String, dynamic>? extraParams,
  }) =>
      _channel.invokeMethod<void>('trackViewItem', {
        'item': item.toMap(),
        'currency': currency,
        if (value != null) 'value': value,
        if (extraParams != null) 'extraParams': extraParams,
      });

  Future<void> trackViewItemList(
    List<CypienItem> items, {
    String? listName,
    String? listId,
  }) =>
      _channel.invokeMethod<void>('trackViewItemList', {
        'items': items.map((i) => i.toMap()).toList(),
        if (listName != null) 'listName': listName,
        if (listId != null) 'listId': listId,
      });

  Future<void> trackSelectItem(CypienItem item, {String? listName}) =>
      _channel.invokeMethod<void>('trackSelectItem', {
        'item': item.toMap(),
        if (listName != null) 'listName': listName,
      });

  Future<void> trackAddToCart(
    CypienItem item,
    String currency, {
    double? value,
  }) =>
      _channel.invokeMethod<void>('trackAddToCart', {
        'item': item.toMap(),
        'currency': currency,
        if (value != null) 'value': value,
      });

  Future<void> trackRemoveFromCart(
    CypienItem item,
    String currency, {
    double? value,
  }) =>
      _channel.invokeMethod<void>('trackRemoveFromCart', {
        'item': item.toMap(),
        'currency': currency,
        if (value != null) 'value': value,
      });

  Future<void> trackViewCart(
    List<CypienItem> items,
    String currency, {
    double? value,
  }) =>
      _channel.invokeMethod<void>('trackViewCart', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
      });

  Future<void> trackBeginCheckout(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? coupon,
  }) =>
      _channel.invokeMethod<void>('trackBeginCheckout', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
        if (coupon != null) 'coupon': coupon,
      });

  Future<void> trackPurchase(
    String transactionId,
    List<CypienItem> items,
    String currency,
    double value, {
    double? tax,
    double? shipping,
    String? coupon,
    String? paymentMethod,
  }) =>
      _channel.invokeMethod<void>('trackPurchase', {
        'transactionId': transactionId,
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        'value': value,
        if (tax != null) 'tax': tax,
        if (shipping != null) 'shipping': shipping,
        if (coupon != null) 'coupon': coupon,
        if (paymentMethod != null) 'paymentMethod': paymentMethod,
      });

  Future<void> trackAddPaymentInfo(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? paymentType,
  }) =>
      _channel.invokeMethod<void>('trackAddPaymentInfo', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
        if (paymentType != null) 'paymentType': paymentType,
      });

  Future<void> trackAddShippingInfo(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? shippingTier,
  }) =>
      _channel.invokeMethod<void>('trackAddShippingInfo', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
        if (shippingTier != null) 'shippingTier': shippingTier,
      });
}

/// Static backwards-compatible facade for [Cypien.commerce].
abstract final class CypienCommerce {
  static Future<void> trackViewItem(
    CypienItem item,
    String currency, {
    double? value,
    Map<String, dynamic>? extraParams,
  }) =>
      Cypien.commerce.trackViewItem(
        item,
        currency,
        value: value,
        extraParams: extraParams,
      );

  static Future<void> trackViewItemList(
    List<CypienItem> items, {
    String? listName,
    String? listId,
  }) =>
      Cypien.commerce.trackViewItemList(
        items,
        listName: listName,
        listId: listId,
      );

  static Future<void> trackSelectItem(CypienItem item, {String? listName}) =>
      Cypien.commerce.trackSelectItem(item, listName: listName);

  static Future<void> trackAddToCart(
    CypienItem item,
    String currency, {
    double? value,
  }) =>
      Cypien.commerce.trackAddToCart(item, currency, value: value);

  static Future<void> trackRemoveFromCart(
    CypienItem item,
    String currency, {
    double? value,
  }) =>
      Cypien.commerce.trackRemoveFromCart(item, currency, value: value);

  static Future<void> trackViewCart(
    List<CypienItem> items,
    String currency, {
    double? value,
  }) =>
      Cypien.commerce.trackViewCart(items, currency, value: value);

  static Future<void> trackBeginCheckout(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? coupon,
  }) =>
      Cypien.commerce.trackBeginCheckout(
        items,
        currency,
        value: value,
        coupon: coupon,
      );

  static Future<void> trackPurchase(
    String transactionId,
    List<CypienItem> items,
    String currency,
    double value, {
    double? tax,
    double? shipping,
    String? coupon,
    String? paymentMethod,
  }) =>
      Cypien.commerce.trackPurchase(
        transactionId,
        items,
        currency,
        value,
        tax: tax,
        shipping: shipping,
        coupon: coupon,
        paymentMethod: paymentMethod,
      );

  static Future<void> trackAddPaymentInfo(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? paymentType,
  }) =>
      Cypien.commerce.trackAddPaymentInfo(
        items,
        currency,
        value: value,
        paymentType: paymentType,
      );

  static Future<void> trackAddShippingInfo(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? shippingTier,
  }) =>
      Cypien.commerce.trackAddShippingInfo(
        items,
        currency,
        value: value,
        shippingTier: shippingTier,
      );
}

// ── Top-level backwards-compatible functions ───────────────────────────────

Future<void> initialize(CypienConfig config) => Cypien.initialize(config);

Future<void> setTrackingConsent(bool granted) =>
    Cypien.setTrackingConsent(granted);

Future<void> setLocationConsent(bool granted) =>
    Cypien.setLocationConsent(granted);

Future<void> trackScreen(
  String screenName, {
  String? path,
  String? title,
  Map<String, dynamic>? params,
}) =>
    Cypien.trackScreen(screenName, path: path, title: title, params: params);

Future<void> track(String event, {Map<String, dynamic>? params}) =>
    Cypien.track(event, params: params);

Future<void> setUserId(String userId) => Cypien.setUserId(userId);

Future<void> setUserProperties(Map<String, dynamic> properties) =>
    Cypien.setUserProperties(properties);

Future<void> resetUser() => Cypien.resetUser();

Future<void> forceNewSession() => Cypien.forceNewSession();

Future<void> trackSearch(String query, {Map<String, dynamic>? params}) =>
    Cypien.trackSearch(query, params: params);

Future<void> optOut() => Cypien.optOut();

Future<void> optIn() => Cypien.optIn();

Future<void> deleteUserData() => Cypien.deleteUserData();

Future<void> handleDeepLink(String url) => Cypien.handleDeepLink(url);

Future<void> trackFormStart(String formId, {String? formName}) =>
    Cypien.trackFormStart(formId, formName: formName);

Future<void> trackFormSubmit(
  String formId, {
  String? formName,
  Map<String, String>? fields,
}) =>
    Cypien.trackFormSubmit(formId, formName: formName, fields: fields);

// ── GenUI In-App & Zero-Upload Studio API (Phase 3) ────────────────────────

final class CypienInAppApi {
  const CypienInAppApi._();

  /// Present a GenUI HTML preview immediately (bypassing frequency caps).
  Future<void> showPreview(
    String html, {
    CypienInAppPresentation presentation = CypienInAppPresentation.popup,
    String layerUid = 'studio_preview',
    String name = 'Studio Preview',
  }) =>
      _channel.invokeMethod<void>('showInAppPreview', {
        'html': html,
        'presentation': presentation.wireValue,
        'layerUid': layerUid,
        'name': name,
      });

  /// Refresh the GenUI in-app manifest from `GET /sdk/v1/in-app/manifest`.
  Future<void> refreshManifest() =>
      _channel.invokeMethod<void>('refreshInAppManifest');

  /// Dismiss any currently visible GenUI in-app overlay.
  Future<void> dismiss() => _channel.invokeMethod<void>('dismissInApp');
}

final class CypienStudioApi {
  const CypienStudioApi._();

  /// Pair with a Zero-Upload Studio session token and start live preview polling.
  Future<void> pair(String token) =>
      _channel.invokeMethod<void>('studioPair', {'token': token});

  /// Unpair the active Studio session and stop polling.
  Future<void> unpair() => _channel.invokeMethod<void>('studioUnpair');

  /// Capture a privacy-safe JPEG snapshot of the current screen and upload to Studio.
  Future<void> snapCurrentScreen({String? screenName}) =>
      _channel.invokeMethod<void>('studioSnapCurrentScreen', {
        if (screenName != null) 'screenName': screenName,
      });
}
