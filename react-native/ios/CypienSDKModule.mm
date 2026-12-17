#import "CypienSDKModule.h"
#import <React/RCTLog.h>
#import "CypienSDKReactNative-Swift.h"

// ── Helpers ────────────────────────────────────────────────────────────────

static NSDictionary<NSString *, id> * _Nullable rnMapToNative(NSDictionary * _Nullable map) {
    return map;
}

static NSArray<NSDictionary *> * rnArrayToItems(NSArray * _Nullable arr) {
    if (!arr) return @[];
    return (NSArray<NSDictionary *> *)arr;
}

// Singleton for event sending from Swift
static CypienSDKModule *_sharedInstance = nil;

// ── Module ─────────────────────────────────────────────────────────────────

@implementation CypienSDKModule

RCT_EXPORT_MODULE(CypienSDK)

+ (BOOL)requiresMainQueueSetup {
    return NO;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sharedInstance = self;
    }
    return self;
}

+ (instancetype)sharedInstance {
    return _sharedInstance;
}

- (NSArray<NSString *> *)supportedEvents {
    return @[@"CypienInterestUpdated", @"CypienDynamicAction", @"CypienDynamicListing", @"CypienTrigger"];
}

// All methods are called on a background queue; UI-safe because CypienSDK is
// internally thread-safe (all Swift actors / serial queues).
- (dispatch_queue_t)methodQueue {
    return dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
}

// MARK: - Initialize

RCT_EXPORT_METHOD(initialize:(NSDictionary *)config) {
    [CypienRNBridge initializeWithConfig:config];
    [CypienRNBridge wireEventListenersWithEmitter:self];
}

// MARK: - Screen / Event

RCT_EXPORT_METHOD(trackScreen:(NSString *)screenName
                  title:(NSString * _Nullable)title
                  params:(NSDictionary * _Nullable)params) {
    [CypienRNBridge trackScreen:screenName title:title params:rnMapToNative(params)];
}

RCT_EXPORT_METHOD(track:(NSString *)event
                  params:(NSDictionary * _Nullable)params) {
    [CypienRNBridge track:event params:rnMapToNative(params)];
}

// MARK: - User

RCT_EXPORT_METHOD(setUserId:(NSString *)userId) {
    [CypienRNBridge setUserId:userId];
}

RCT_EXPORT_METHOD(setUserProperties:(NSDictionary *)properties) {
    [CypienRNBridge setUserProperties:properties];
}

RCT_EXPORT_METHOD(resetUser) {
    [CypienRNBridge resetUser];
}

// MARK: - GDPR & Consent

RCT_EXPORT_METHOD(setTrackingConsent:(BOOL)granted) {
    [CypienRNBridge setTrackingConsent:granted];
}

RCT_EXPORT_METHOD(setLocationConsent:(BOOL)granted) {
    [CypienRNBridge setLocationConsent:granted];
}

RCT_EXPORT_METHOD(getWebViewBridgeContext:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge getWebViewBridgeContext:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(optOut) {
    [CypienRNBridge optOut];
}

RCT_EXPORT_METHOD(optIn) {
    [CypienRNBridge optIn];
}

RCT_EXPORT_METHOD(deleteUserData) {
    [CypienRNBridge deleteUserData];
}

// MARK: - Session

RCT_EXPORT_METHOD(forceNewSession) {
    [CypienRNBridge forceNewSession];
}

// MARK: - Search

RCT_EXPORT_METHOD(trackSearch:(NSString *)query
                  params:(NSDictionary * _Nullable)params) {
    [CypienRNBridge trackSearch:query params:rnMapToNative(params)];
}

// MARK: - Deep Link

RCT_EXPORT_METHOD(handleDeepLink:(NSString *)url) {
    [CypienRNBridge handleDeepLink:url];
}

// MARK: - Form

RCT_EXPORT_METHOD(trackFormStart:(NSString *)formId
                  formName:(NSString * _Nullable)formName) {
    [CypienRNBridge trackFormStart:formId formName:formName];
}

RCT_EXPORT_METHOD(trackFormSubmit:(NSString *)formId
                  formName:(NSString * _Nullable)formName
                  fields:(NSDictionary * _Nullable)fields) {
    [CypienRNBridge trackFormSubmit:formId formName:formName fields:fields];
}

// MARK: - E-Commerce

RCT_EXPORT_METHOD(trackViewItem:(NSDictionary *)item
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value
                  extraParams:(NSDictionary * _Nullable)extraParams) {
    [CypienRNBridge trackViewItem:item currency:currency value:value extraParams:rnMapToNative(extraParams)];
}

RCT_EXPORT_METHOD(trackViewItemList:(NSArray *)items
                  listName:(NSString * _Nullable)listName
                  listId:(NSString * _Nullable)listId) {
    [CypienRNBridge trackViewItemList:rnArrayToItems(items) listName:listName listId:listId];
}

RCT_EXPORT_METHOD(trackSelectItem:(NSDictionary *)item
                  listName:(NSString * _Nullable)listName) {
    [CypienRNBridge trackSelectItem:item listName:listName];
}

RCT_EXPORT_METHOD(trackAddToCart:(NSDictionary *)item
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value) {
    [CypienRNBridge trackAddToCart:item currency:currency value:value];
}

RCT_EXPORT_METHOD(trackRemoveFromCart:(NSDictionary *)item
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value) {
    [CypienRNBridge trackRemoveFromCart:item currency:currency value:value];
}

RCT_EXPORT_METHOD(trackViewCart:(NSArray *)items
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value) {
    [CypienRNBridge trackViewCart:rnArrayToItems(items) currency:currency value:value];
}

RCT_EXPORT_METHOD(trackBeginCheckout:(NSArray *)items
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value
                  coupon:(NSString * _Nullable)coupon) {
    [CypienRNBridge trackBeginCheckout:rnArrayToItems(items) currency:currency value:value coupon:coupon];
}

RCT_EXPORT_METHOD(trackPurchase:(NSString *)transactionId
                  items:(NSArray *)items
                  currency:(NSString *)currency
                  value:(double)value
                  tax:(NSNumber * _Nullable)tax
                  shipping:(NSNumber * _Nullable)shipping
                  coupon:(NSString * _Nullable)coupon
                  paymentMethod:(NSString * _Nullable)paymentMethod) {
    [CypienRNBridge trackPurchase:transactionId
                            items:rnArrayToItems(items)
                         currency:currency
                            value:value
                              tax:tax
                         shipping:shipping
                           coupon:coupon
                    paymentMethod:paymentMethod];
}

RCT_EXPORT_METHOD(trackAddPaymentInfo:(NSArray *)items
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value
                  paymentType:(NSString * _Nullable)paymentType) {
    [CypienRNBridge trackAddPaymentInfo:rnArrayToItems(items) currency:currency value:value paymentType:paymentType];
}

RCT_EXPORT_METHOD(trackAddShippingInfo:(NSArray *)items
                  currency:(NSString *)currency
                  value:(NSNumber * _Nullable)value
                  shippingTier:(NSString * _Nullable)shippingTier) {
    [CypienRNBridge trackAddShippingInfo:rnArrayToItems(items) currency:currency value:value shippingTier:shippingTier];
}

// MARK: - Interest (Phase 2)

RCT_EXPORT_METHOD(getCurrentInterest:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge getCurrentInterest:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(getCurrentSubInterests:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge getCurrentSubInterests:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(interestDetect:(NSString *)source
                  userType:(NSString *)userType
                  trigger:(NSString *)trigger) {
    [CypienRNBridge interestDetect:source userType:userType trigger:trigger];
}

// MARK: - Content (Phase 2)

RCT_EXPORT_METHOD(fetchDescription:(NSString *)sku
                  tag:(NSString *)tag
                  category:(NSString * _Nullable)category
                  lang:(NSString * _Nullable)lang
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge fetchDescription:sku tag:tag category:category lang:lang resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(fetchImage:(NSString *)tag
                  lang:(NSString * _Nullable)lang
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge fetchImage:tag lang:lang resolver:resolve rejecter:reject];
}

// MARK: - A/B Test (Phase 3)

RCT_EXPORT_METHOD(abTestIsInVariant:(NSString *)testUid
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge abTestIsInVariant:testUid resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(abTestGetVariant:(NSString *)testUid
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge abTestGetVariant:testUid resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(abTestEvaluate:(NSString *)screenName sku:(NSString * _Nullable)sku) {
    [CypienRNBridge abTestEvaluate:screenName sku:sku];
}

// MARK: - Experiment V2 (Phase 2)

RCT_EXPORT_METHOD(getExperimentArm:(NSString *)experimentKey
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge getExperimentArm:experimentKey resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(trackExperimentExposure:(NSString *)experimentKey
                  surface:(NSString *)surface
                  placementKey:(NSString * _Nullable)placementKey) {
    [CypienRNBridge trackExperimentExposure:experimentKey surface:surface placementKey:placementKey];
}

// MARK: - Recommendations (Phase 2)

RCT_EXPORT_METHOD(fetchRecommendations:(NSString *)slotKey
                  sku:(NSString * _Nullable)sku
                  limit:(NSNumber * _Nullable)limit
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge fetchRecommendations:slotKey sku:sku limit:limit resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(fetchRecentlyViewed:(nonnull NSNumber *)limit
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge fetchRecentlyViewed:limit resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(trackRecommendationImpression:(NSString *)slotKey
                  cards:(NSArray *)cards
                  strategy:(NSString * _Nullable)strategy
                  listingUid:(NSString * _Nullable)listingUid) {
    [CypienRNBridge trackRecommendationImpression:slotKey cards:cards strategy:strategy listingUid:listingUid];
}

RCT_EXPORT_METHOD(trackRecommendationClick:(NSString *)slotKey
                  card:(NSDictionary *)card
                  rank:(NSNumber * _Nullable)rank
                  strategy:(NSString * _Nullable)strategy
                  listingUid:(NSString * _Nullable)listingUid) {
    [CypienRNBridge trackRecommendationClick:slotKey card:card rank:rank strategy:strategy listingUid:listingUid];
}

// MARK: - GenUI In-App & Zero-Upload Studio (Phase 3)

RCT_EXPORT_METHOD(showInAppPreview:(NSString *)html
                  presentation:(NSString * _Nullable)presentation
                  layerUid:(NSString * _Nullable)layerUid
                  name:(NSString * _Nullable)name) {
    [CypienRNBridge showInAppPreview:html presentation:presentation layerUid:layerUid name:name];
}

RCT_EXPORT_METHOD(refreshInAppManifest:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge refreshInAppManifest:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(dismissInApp) {
    [CypienRNBridge dismissInApp];
}

RCT_EXPORT_METHOD(studioPair:(NSString *)token) {
    [CypienRNBridge studioPair:token];
}

RCT_EXPORT_METHOD(studioUnpair) {
    [CypienRNBridge studioUnpair];
}

RCT_EXPORT_METHOD(studioSnapCurrentScreen:(NSString * _Nullable)screenName) {
    [CypienRNBridge studioSnapCurrentScreen:screenName];
}

// MARK: - Remote Control & Diagnostics (CYP-2141)

RCT_EXPORT_METHOD(getRemoteConfig:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge getRemoteConfig:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(isSdkEnabled:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge isSdkEnabled:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(isModuleEnabled:(NSString *)moduleName
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject) {
    [CypienRNBridge isModuleEnabled:moduleName resolver:resolve rejecter:reject];
}

RCT_EXPORT_METHOD(reportDiagnostic:(NSString *)module
                  severity:(NSString *)severity
                  errorCode:(NSString *)errorCode
                  message:(NSString *)message
                  screenName:(NSString * _Nullable)screenName) {
    [CypienRNBridge reportDiagnostic:module severity:severity errorCode:errorCode message:message screenName:screenName];
}

@end
