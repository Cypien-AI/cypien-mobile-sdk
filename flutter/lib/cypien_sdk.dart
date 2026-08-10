library cypien_sdk;

import 'package:flutter/services.dart';
import 'src/types.dart';

export 'src/types.dart';

// ── Channel ────────────────────────────────────────────────────────────────

const _channel = MethodChannel('io.cypien.sdk/methods');

// ── Main API ───────────────────────────────────────────────────────────────

/// Initialize the Cypien SDK. Call once in [main] before [runApp].
Future<void> initialize(CypienConfig config) =>
    _channel.invokeMethod('initialize', config.toMap());

/// Track a screen/page view.
Future<void> trackScreen(
  String screenName, {
  String? title,
  Map<String, Object>? params,
}) =>
    _channel.invokeMethod('trackScreen', {
      'screenName': screenName,
      if (title != null) 'title': title,
      if (params != null) 'params': params,
    });

/// Track a custom analytics event.
Future<void> track(String event, {Map<String, Object>? params}) =>
    _channel.invokeMethod('track', {
      'event': event,
      if (params != null) 'params': params,
    });

/// Set or replace the current user ID.
Future<void> setUserId(String userId) =>
    _channel.invokeMethod('setUserId', {'userId': userId});

/// Merge key-value pairs into the persistent user properties dictionary.
Future<void> setUserProperties(Map<String, Object> properties) =>
    _channel.invokeMethod('setUserProperties', {'properties': properties});

/// Reset the user identity (generates a new anonymous ID).
Future<void> resetUser() => _channel.invokeMethod('resetUser');

/// Force-start a new session immediately.
Future<void> forceNewSession() => _channel.invokeMethod('forceNewSession');

/// Track a search event.
Future<void> trackSearch(String query, {Map<String, Object>? params}) =>
    _channel.invokeMethod('trackSearch', {
      'query': query,
      if (params != null) 'params': params,
    });

// ── GDPR / Privacy ─────────────────────────────────────────────────────────

/// Stop all tracking immediately. Persists across app restarts.
/// Call [optIn] to resume.
Future<void> optOut() => _channel.invokeMethod('optOut');

/// Resume tracking after a previous [optOut] call.
Future<void> optIn() => _channel.invokeMethod('optIn');

/// Delete all locally stored user data (GDPR Article 17 — right to erasure).
/// Also calls [optOut] internally.
Future<void> deleteUserData() => _channel.invokeMethod('deleteUserData');

// ── Deep Link ───────────────────────────────────────────────────────────────

/// Pass an incoming deep-link URL for UTM parsing and override rule matching.
Future<void> handleDeepLink(String url) =>
    _channel.invokeMethod('handleDeepLink', {'url': url});

// ── Form tracking ──────────────────────────────────────────────────────────

Future<void> trackFormStart(String formId, {String? formName}) =>
    _channel.invokeMethod('trackFormStart', {
      'formId': formId,
      if (formName != null) 'formName': formName,
    });

Future<void> trackFormSubmit(
  String formId, {
  String? formName,
  Map<String, String>? fields,
}) =>
    _channel.invokeMethod('trackFormSubmit', {
      'formId': formId,
      if (formName != null) 'formName': formName,
      if (fields != null) 'fields': fields,
    });

// ── E-Commerce ─────────────────────────────────────────────────────────────

abstract final class CypienCommerce {
  static Future<void> trackViewItem(
    CypienItem item,
    String currency, {
    double? value,
    Map<String, Object>? extraParams,
  }) =>
      _channel.invokeMethod('trackViewItem', {
        'item': item.toMap(),
        'currency': currency,
        if (value != null) 'value': value,
        if (extraParams != null) 'extraParams': extraParams,
      });

  static Future<void> trackViewItemList(
    List<CypienItem> items, {
    String? listName,
    String? listId,
  }) =>
      _channel.invokeMethod('trackViewItemList', {
        'items': items.map((i) => i.toMap()).toList(),
        if (listName != null) 'listName': listName,
        if (listId != null) 'listId': listId,
      });

  static Future<void> trackSelectItem(CypienItem item, {String? listName}) =>
      _channel.invokeMethod('trackSelectItem', {
        'item': item.toMap(),
        if (listName != null) 'listName': listName,
      });

  static Future<void> trackAddToCart(
    CypienItem item,
    String currency, {
    double? value,
  }) =>
      _channel.invokeMethod('trackAddToCart', {
        'item': item.toMap(),
        'currency': currency,
        if (value != null) 'value': value,
      });

  static Future<void> trackRemoveFromCart(
    CypienItem item,
    String currency, {
    double? value,
  }) =>
      _channel.invokeMethod('trackRemoveFromCart', {
        'item': item.toMap(),
        'currency': currency,
        if (value != null) 'value': value,
      });

  static Future<void> trackViewCart(
    List<CypienItem> items,
    String currency, {
    double? value,
  }) =>
      _channel.invokeMethod('trackViewCart', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
      });

  static Future<void> trackBeginCheckout(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? coupon,
  }) =>
      _channel.invokeMethod('trackBeginCheckout', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
        if (coupon != null) 'coupon': coupon,
      });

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
      _channel.invokeMethod('trackPurchase', {
        'transactionId': transactionId,
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        'value': value,
        if (tax != null) 'tax': tax,
        if (shipping != null) 'shipping': shipping,
        if (coupon != null) 'coupon': coupon,
        if (paymentMethod != null) 'paymentMethod': paymentMethod,
      });

  static Future<void> trackAddPaymentInfo(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? paymentType,
  }) =>
      _channel.invokeMethod('trackAddPaymentInfo', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
        if (paymentType != null) 'paymentType': paymentType,
      });

  static Future<void> trackAddShippingInfo(
    List<CypienItem> items,
    String currency, {
    double? value,
    String? shippingTier,
  }) =>
      _channel.invokeMethod('trackAddShippingInfo', {
        'items': items.map((i) => i.toMap()).toList(),
        'currency': currency,
        if (value != null) 'value': value,
        if (shippingTier != null) 'shippingTier': shippingTier,
      });
}
