#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/// Thin wrapper around ImageCaptureCore. All callbacks arrive on the main queue.
API_AVAILABLE(ios(15.2))
@interface USBTransport : NSObject
@property (nonatomic, copy, nullable) void (^onReady)(NSString *name);
@property (nonatomic, copy, nullable) void (^onLost)(NSString *reason);
- (void)start;
- (void)stop;
- (void)send:(NSData *)command outData:(nullable NSData *)outData
  completion:(void (^)(NSData *first, NSData *second, NSError * _Nullable error))completion;
@end
NS_ASSUME_NONNULL_END
