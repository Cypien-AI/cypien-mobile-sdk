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
  final String endpointURL;
  /// Pass null to have the SDK fetch settings from the backend automatically.
  final CypienWorkspaceSettings? workspaceSettings;
  final bool debugMode;
  final int emitInterval;
  final bool autoInterceptNetwork;
  /// Android geofence slots allocated by the host app. Zero disables geofencing.
  final int maxCypienGeofences;

  const CypienConfig({
    required this.workspaceId,
    required this.apiKey,
    required this.endpointURL,
    this.workspaceSettings,
    this.debugMode = false,
    this.emitInterval = 15,
    this.autoInterceptNetwork = false,
    this.maxCypienGeofences = 0,
  });

  Map<String, dynamic> toMap() => {
        'workspaceId': workspaceId,
        'apiKey': apiKey,
        'endpointURL': endpointURL,
        if (workspaceSettings != null)
          'workspaceSettings': workspaceSettings!.toMap(),
        'debugMode': debugMode,
        'emitInterval': emitInterval,
        'autoInterceptNetwork': autoInterceptNetwork,
        'maxCypienGeofences': maxCypienGeofences,
      };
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
        if (currency != null)     'currency': currency,
        if (price != null)        'price': price,
        if (quantity != null)     'quantity': quantity,
        if (itemBrand != null)    'itemBrand': itemBrand,
        if (itemCategory != null) 'itemCategory': itemCategory,
        if (itemVariant != null)  'itemVariant': itemVariant,
        if (index != null)        'index': index,
        if (itemListId != null)   'itemListId': itemListId,
        if (itemListName != null) 'itemListName': itemListName,
        if (discount != null)     'discount': discount,
        if (coupon != null)       'coupon': coupon,
      };
}
