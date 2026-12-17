// ── Enums ─────────────────────────────────────────────────────────────────────

enum CypienPathMatchType {
  contains,
  exact,
  startsWith,
  endsWith,
  regex,
}

enum CypienScreenType {
  detail,
  list,
  cart,
  checkout,
  search,
  home,
  form,
  other,
}

enum CypienEventType {
  purchase('purchase'),
  beginCheckout('begin_checkout'),
  addToCart('add_to_cart'),
  removeFromCart('remove_from_cart'),
  viewCart('view_cart'),
  viewItem('view_item'),
  viewItemList('view_item_list'),
  selectItem('select_item'),
  addPaymentInfo('add_payment_info'),
  addShippingInfo('add_shipping_info'),
  addToWishlist('add_to_wishlist'),
  signUp('sign_up'),
  login('login'),
  search('search'),
  share('share'),
  generateLead('generate_lead'),
  formStart('form_start'),
  formSubmit('form_submit'),
  formInputFill('form_input_fill'),
  screenView('screen_view'),
  elementTap('element_tap');

  const CypienEventType(this.value);
  final String value;
}

// ── Workspace settings ─────────────────────────────────────────────────────

class CypienPageRule {
  final String path;
  final CypienPathMatchType matchType;
  final CypienScreenType type;

  const CypienPageRule({
    required this.path,
    required this.matchType,
    required this.type,
  });

  Map<String, dynamic> toMap() => {
        'path': path,
        'matchType': matchType.name,
        'type': type.name,
      };
}

class CypienFormRule {
  final String formId;
  final CypienEventType type;
  final bool trackFieldDetails;

  const CypienFormRule({
    required this.formId,
    required this.type,
    this.trackFieldDetails = false,
  });

  Map<String, dynamic> toMap() => {
        'formId': formId,
        'type': type.value,
        'trackFieldDetails': trackFieldDetails,
      };
}

class CypienConversionRule {
  final CypienEventType event;
  final String? path;
  final CypienPathMatchType? matchType;

  const CypienConversionRule({required this.event, this.path, this.matchType});

  Map<String, dynamic> toMap() => {
        'event': event.value,
        if (path != null) 'path': path,
        if (matchType != null) 'matchType': matchType!.name,
      };
}

class CypienWorkspacePageSettings {
  final List<String> excludePaths;
  final List<CypienPageRule> pages;
  const CypienWorkspacePageSettings({
    this.excludePaths = const [],
    required this.pages,
  });

  Map<String, dynamic> toMap() => {
        'excludePaths': excludePaths,
        'pages': pages.map((p) => p.toMap()).toList(),
      };
}

class CypienWorkspaceConversionSettings {
  final List<CypienConversionRule> conversionEvents;
  final List<CypienFormRule> forms;

  const CypienWorkspaceConversionSettings({
    required this.conversionEvents,
    required this.forms,
  });

  Map<String, dynamic> toMap() => {
        'conversionEvents': conversionEvents.map((e) => e.toMap()).toList(),
        'forms': forms.map((f) => f.toMap()).toList(),
      };
}

class CypienWorkspaceSettings {
  final CypienWorkspacePageSettings pageSettings;
  final CypienWorkspaceConversionSettings conversionSettings;
  final String? networkPattern;

  const CypienWorkspaceSettings({
    required this.pageSettings,
    required this.conversionSettings,
    this.networkPattern,
  });

  Map<String, dynamic> toMap() => {
        'pageSettings': pageSettings.toMap(),
        'conversionSettings': conversionSettings.toMap(),
        if (networkPattern != null) 'networkPattern': networkPattern,
      };
}

// ── Config ─────────────────────────────────────────────────────────────────

class CypienConfig {
  final String workspaceId;
  final String apiKey;

  /// Optional gateway base URL (e.g. `https://gateway.cypien.ai`).
  /// Defaults to production (`https://gateway.cypien.ai`) when omitted.
  final String? gatewayUrl;

  /// Explicit collect endpoint URL (backwards-compatible with v1).
  /// When provided, takes precedence over [gatewayUrl].
  final String? endpointURL;

  /// Pass null to have the SDK fetch settings from the backend automatically.
  final CypienWorkspaceSettings? workspaceSettings;
  final bool debugMode;
  final int emitInterval;
  final bool autoInterceptNetwork;

  /// Require OS location permission before any telemetry starts. Default: false.
  final bool requireLocationPermissionForTracking;

  /// Android geofence slots allocated by the host app. Zero disables geofencing.
  final int maxCypienGeofences;

  const CypienConfig({
    required this.workspaceId,
    required this.apiKey,
    this.gatewayUrl,
    this.endpointURL,
    this.workspaceSettings,
    this.debugMode = false,
    this.emitInterval = 15,
    this.autoInterceptNetwork = false,
    this.requireLocationPermissionForTracking = false,
    this.maxCypienGeofences = 0,
  });

  String? get resolvedEndpointURL {
    if (endpointURL != null && endpointURL!.isNotEmpty) {
      return endpointURL;
    }
    if (gatewayUrl == null || gatewayUrl!.isEmpty) {
      return null;
    }
    final trimmed = gatewayUrl!.endsWith('/')
        ? gatewayUrl!.substring(0, gatewayUrl!.length - 1)
        : gatewayUrl!;
    return trimmed.endsWith('/sdk/v1/collect')
        ? trimmed
        : '$trimmed/sdk/v1/collect';
  }

  Map<String, dynamic> toMap() {
    final resolvedEndpoint = resolvedEndpointURL;
    return {
      'workspaceId': workspaceId,
      'apiKey': apiKey,
      if (resolvedEndpoint != null) 'endpointURL': resolvedEndpoint,
      if (workspaceSettings != null)
        'workspaceSettings': workspaceSettings!.toMap(),
      'debugMode': debugMode,
      'emitInterval': emitInterval,
      'autoInterceptNetwork': autoInterceptNetwork,
      'requireLocationPermissionForTracking':
          requireLocationPermissionForTracking,
      'maxCypienGeofences': maxCypienGeofences,
    };
  }
}

// ── E-Commerce ─────────────────────────────────────────────────────────────

class CypienItem {
  final String itemId;
  final String itemName;
  final String? currency;
  final double? price;
  final int? quantity;
  final String? itemBrand;
  final String? itemCategory;
  final String? itemVariant;
  final int? index;
  final String? itemListId;
  final String? itemListName;
  final double? discount;
  final String? coupon;

  const CypienItem({
    required this.itemId,
    required this.itemName,
    this.currency,
    this.price,
    this.quantity,
    this.itemBrand,
    this.itemCategory,
    this.itemVariant,
    this.index,
    this.itemListId,
    this.itemListName,
    this.discount,
    this.coupon,
  });

  Map<String, dynamic> toMap() => {
        'itemId': itemId,
        'itemName': itemName,
        if (currency != null) 'currency': currency,
        if (price != null) 'price': price,
        if (quantity != null) 'quantity': quantity,
        if (itemBrand != null) 'itemBrand': itemBrand,
        if (itemCategory != null) 'itemCategory': itemCategory,
        if (itemVariant != null) 'itemVariant': itemVariant,
        if (index != null) 'index': index,
        if (itemListId != null) 'itemListId': itemListId,
        if (itemListName != null) 'itemListName': itemListName,
        if (discount != null) 'discount': discount,
        if (coupon != null) 'coupon': coupon,
      };
}

// ── Experiment V2 ──────────────────────────────────────────────────────────

class CypienExperimentBinding {
  final String uid;
  final String moduleType;
  final String resourceUid;
  final String? resourceRevision;
  final List<String> placementKeys;
  final int sortOrder;

  const CypienExperimentBinding({
    required this.uid,
    required this.moduleType,
    required this.resourceUid,
    this.resourceRevision,
    this.placementKeys = const [],
    this.sortOrder = 0,
  });

  factory CypienExperimentBinding.fromMap(Map<Object?, Object?> map) {
    final rawKeys = map['placementKeys'];
    final placementKeys = rawKeys is List
        ? rawKeys.whereType<String>().toList(growable: false)
        : const <String>[];
    return CypienExperimentBinding(
      uid: map['uid'] as String? ?? '',
      moduleType: map['moduleType'] as String? ?? '',
      resourceUid: map['resourceUid'] as String? ?? '',
      resourceRevision: map['resourceRevision'] as String?,
      placementKeys: placementKeys,
      sortOrder: (map['sortOrder'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toMap() => {
        'uid': uid,
        'moduleType': moduleType,
        'resourceUid': resourceUid,
        if (resourceRevision != null) 'resourceRevision': resourceRevision,
        'placementKeys': placementKeys,
        'sortOrder': sortOrder,
      };
}

class CypienExperimentArm {
  final String experimentUid;
  final String experimentKey;
  final String revisionUid;
  final String armUid;
  final String armKey;
  final String armName;
  final bool isControl;
  final int bucket;
  final int normalizedBucket;
  final bool isPreviewOverride;
  final List<CypienExperimentBinding> bindings;

  const CypienExperimentArm({
    required this.experimentUid,
    required this.experimentKey,
    required this.revisionUid,
    required this.armUid,
    required this.armKey,
    required this.armName,
    required this.isControl,
    required this.bucket,
    required this.normalizedBucket,
    this.isPreviewOverride = false,
    this.bindings = const [],
  });

  factory CypienExperimentArm.fromMap(Map<Object?, Object?> map) {
    final rawBindings = map['bindings'];
    final bindings = rawBindings is List
        ? rawBindings
            .whereType<Map<Object?, Object?>>()
            .map(CypienExperimentBinding.fromMap)
            .toList(growable: false)
        : const <CypienExperimentBinding>[];
    return CypienExperimentArm(
      experimentUid: map['experimentUid'] as String? ?? '',
      experimentKey: map['experimentKey'] as String? ?? '',
      revisionUid: map['revisionUid'] as String? ?? '',
      armUid: map['armUid'] as String? ?? '',
      armKey: map['armKey'] as String? ?? '',
      armName: map['armName'] as String? ?? '',
      isControl: map['isControl'] as bool? ?? false,
      bucket: (map['bucket'] as num?)?.toInt() ?? 0,
      normalizedBucket: (map['normalizedBucket'] as num?)?.toInt() ?? 0,
      isPreviewOverride: map['isPreviewOverride'] as bool? ?? false,
      bindings: bindings,
    );
  }

  Map<String, dynamic> toMap() => {
        'experimentUid': experimentUid,
        'experimentKey': experimentKey,
        'revisionUid': revisionUid,
        'armUid': armUid,
        'armKey': armKey,
        'armName': armName,
        'isControl': isControl,
        'bucket': bucket,
        'normalizedBucket': normalizedBucket,
        'isPreviewOverride': isPreviewOverride,
        'bindings': bindings.map((b) => b.toMap()).toList(),
      };
}

// ── JSON Recommendations ───────────────────────────────────────────────────

class CypienProductCard {
  final String id;
  final String? sku;
  final String name;
  final String? url;
  final String? imageUrl;
  final double? price;
  final double? oldPrice;
  final String? currency;
  final String? priceLabel;
  final String? category;
  final String? brand;
  final bool? inStock;
  final int? rank;
  final double? score;

  const CypienProductCard({
    required this.id,
    this.sku,
    required this.name,
    this.url,
    this.imageUrl,
    this.price,
    this.oldPrice,
    this.currency,
    this.priceLabel,
    this.category,
    this.brand,
    this.inStock,
    this.rank,
    this.score,
  });

  factory CypienProductCard.fromMap(Map<Object?, Object?> map) {
    return CypienProductCard(
      id: map['id'] as String? ?? map['sku'] as String? ?? '',
      sku: map['sku'] as String?,
      name: map['name'] as String? ?? '',
      url: map['url'] as String?,
      imageUrl: map['imageUrl'] as String?,
      price: (map['price'] as num?)?.toDouble(),
      oldPrice: (map['oldPrice'] as num?)?.toDouble(),
      currency: map['currency'] as String?,
      priceLabel: map['priceLabel'] as String?,
      category: map['category'] as String?,
      brand: map['brand'] as String?,
      inStock: map['inStock'] as bool?,
      rank: (map['rank'] as num?)?.toInt(),
      score: (map['score'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        if (sku != null) 'sku': sku,
        if (url != null) 'url': url,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (price != null) 'price': price,
        if (oldPrice != null) 'oldPrice': oldPrice,
        if (currency != null) 'currency': currency,
        if (priceLabel != null) 'priceLabel': priceLabel,
        if (category != null) 'category': category,
        if (brand != null) 'brand': brand,
        if (inStock != null) 'inStock': inStock,
        if (rank != null) 'rank': rank,
        if (score != null) 'score': score,
      };
}

class CypienRecommendationResult {
  final String slotKey;
  final String? strategy;
  final String? listingUid;
  final String? title;
  final List<CypienProductCard> cards;

  const CypienRecommendationResult({
    required this.slotKey,
    this.strategy,
    this.listingUid,
    this.title,
    this.cards = const [],
  });

  factory CypienRecommendationResult.fromMap(
    Map<Object?, Object?> map, {
    String fallbackSlotKey = '',
  }) {
    final rawCards = map['cards'];
    final cards = rawCards is List
        ? rawCards
            .whereType<Map<Object?, Object?>>()
            .map(CypienProductCard.fromMap)
            .toList(growable: false)
        : const <CypienProductCard>[];
    return CypienRecommendationResult(
      slotKey: map['slotKey'] as String? ?? fallbackSlotKey,
      strategy: map['strategy'] as String?,
      listingUid: map['listingUid'] as String?,
      title: map['title'] as String?,
      cards: cards,
    );
  }

  Map<String, dynamic> toMap() => {
        'slotKey': slotKey,
        if (strategy != null) 'strategy': strategy,
        if (listingUid != null) 'listingUid': listingUid,
        if (title != null) 'title': title,
        'cards': cards.map((c) => c.toMap()).toList(),
      };
}

// ── WebView Bridge ─────────────────────────────────────────────────────────

class CypienWebViewBridgeContext {
  final int protocol;
  final String platform;
  final String anonymousId;
  final String sessionId;
  final String? userId;
  final bool trackingConsent;
  final String appVersion;
  final String sdkVersion;
  final String apiKey;

  const CypienWebViewBridgeContext({
    this.protocol = 1,
    required this.platform,
    required this.anonymousId,
    required this.sessionId,
    this.userId,
    required this.trackingConsent,
    this.appVersion = 'unknown',
    this.sdkVersion = '2.0.0',
    this.apiKey = '',
  });

  factory CypienWebViewBridgeContext.fromMap(Map<Object?, Object?> map) {
    final rawUserId = map['userId'] as String?;
    return CypienWebViewBridgeContext(
      protocol: (map['protocol'] as num?)?.toInt() ?? 1,
      platform: map['platform'] as String? ?? 'webview_flutter',
      anonymousId: map['anonymousId'] as String? ?? '',
      sessionId: map['sessionId'] as String? ?? '',
      userId: (rawUserId != null && rawUserId.isNotEmpty) ? rawUserId : null,
      trackingConsent: map['trackingConsent'] as bool? ?? false,
      appVersion: map['appVersion'] as String? ?? 'unknown',
      sdkVersion: map['sdkVersion'] as String? ?? '2.0.0',
      apiKey: map['apiKey'] as String? ?? '',
    );
  }

  Map<String, dynamic> toMap() => {
        'protocol': protocol,
        'platform': platform,
        'anonymousId': anonymousId,
        'sessionId': sessionId,
        if (userId != null && userId!.isNotEmpty) 'userId': userId,
        'trackingConsent': trackingConsent,
        'appVersion': appVersion,
        'sdkVersion': sdkVersion,
        'apiKey': apiKey,
      };
}

// ── GenUI In-App & Zero-Upload Studio (Phase 3) ────────────────────────────

enum CypienInAppPresentation {
  popup('popup'),
  bottomSheet('bottom_sheet'),
  banner('banner'),
  toast('toast'),
  inlineSlot('inline_slot');

  final String wireValue;
  const CypienInAppPresentation(this.wireValue);
}

// ── Remote Control & Diagnostics (CYP-2141) ────────────────────────────────

enum CypienRemoteModule {
  tracking('tracking'),
  experiments('experiments'),
  recommendations('recommendations'),
  inAppGenUi('inAppGenUi'),
  studioPairing('studioPairing');

  final String wireName;
  const CypienRemoteModule(this.wireName);
}

enum CypienDiagnosticSeverity {
  info('info'),
  warn('warn'),
  error('error');

  final String wireValue;
  const CypienDiagnosticSeverity(this.wireValue);
}

class CypienRemoteModulesConfig {
  final bool tracking;
  final bool experiments;
  final bool recommendations;
  final bool inAppGenUi;
  final bool studioPairing;

  const CypienRemoteModulesConfig({
    this.tracking = true,
    this.experiments = true,
    this.recommendations = true,
    this.inAppGenUi = true,
    this.studioPairing = true,
  });

  factory CypienRemoteModulesConfig.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return const CypienRemoteModulesConfig();
    return CypienRemoteModulesConfig(
      tracking: map['tracking'] as bool? ?? true,
      experiments: map['experiments'] as bool? ?? true,
      recommendations: map['recommendations'] as bool? ?? true,
      inAppGenUi: map['inAppGenUi'] as bool? ?? true,
      studioPairing: map['studioPairing'] as bool? ?? true,
    );
  }
}

class CypienRemoteConfig {
  final bool sdkEnabled;
  final bool effectiveEnabled;
  final CypienRemoteModulesConfig modules;
  final List<String> disabledSdkVersions;
  final List<String> disabledAppVersions;
  final double flushIntervalSec;
  final int maxBatchSize;
  final double sampleRate;
  final double inAppCooldownSec;
  final List<String> debugDeviceIds;
  final String? webViewBridgeOverrideJs;

  const CypienRemoteConfig({
    this.sdkEnabled = true,
    this.effectiveEnabled = true,
    this.modules = const CypienRemoteModulesConfig(),
    this.disabledSdkVersions = const [],
    this.disabledAppVersions = const [],
    this.flushIntervalSec = 15.0,
    this.maxBatchSize = 50,
    this.sampleRate = 1.0,
    this.inAppCooldownSec = 0.0,
    this.debugDeviceIds = const [],
    this.webViewBridgeOverrideJs,
  });

  factory CypienRemoteConfig.fromMap(Map<Object?, Object?> map) {
    List<String> stringList(Object? raw) => raw is List
        ? raw.whereType<String>().toList(growable: false)
        : const <String>[];

    final rawModules = map['modules'];
    return CypienRemoteConfig(
      sdkEnabled: map['sdkEnabled'] as bool? ?? true,
      effectiveEnabled: map['effectiveEnabled'] as bool? ?? true,
      modules: CypienRemoteModulesConfig.fromMap(
        rawModules is Map<Object?, Object?> ? rawModules : null,
      ),
      disabledSdkVersions: stringList(map['disabledSdkVersions']),
      disabledAppVersions: stringList(map['disabledAppVersions']),
      flushIntervalSec: (map['flushIntervalSec'] as num?)?.toDouble() ?? 15.0,
      maxBatchSize: (map['maxBatchSize'] as num?)?.toInt() ?? 50,
      sampleRate: (map['sampleRate'] as num?)?.toDouble() ?? 1.0,
      inAppCooldownSec: (map['inAppCooldownSec'] as num?)?.toDouble() ?? 0.0,
      debugDeviceIds: stringList(map['debugDeviceIds']),
      webViewBridgeOverrideJs: map['webViewBridgeOverrideJs'] as String?,
    );
  }
}
