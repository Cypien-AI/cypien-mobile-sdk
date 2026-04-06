#import <React/RCTBridgeModule.h>
#import <React/RCTEventEmitter.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * React Native bridge for the native CypienSDK (Swift).
 * Extends RCTEventEmitter to support sending events to JS (interest, triggers, dynamic actions).
 */
@interface CypienSDKModule : RCTEventEmitter <RCTBridgeModule>
@end

NS_ASSUME_NONNULL_END
