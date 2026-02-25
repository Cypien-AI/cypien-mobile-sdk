#import <React/RCTBridgeModule.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * React Native bridge for the native CypienSDK (Swift).
 * Exposes all SDK methods to JavaScript via the RCTBridgeModule protocol.
 */
@interface CypienSDKModule : NSObject <RCTBridgeModule>
@end

NS_ASSUME_NONNULL_END
