#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface USBTransport : NSObject
@property (nonatomic, copy, nullable) void (^onReady)(NSString *name);
@property (nonatomic, copy, nullable) void (^onLost)(NSString *reason);
@property (nonatomic, copy, nullable) void (^onMediaChanged)(void);
@property (nonatomic, readonly) BOOL catalogReady;

- (void)start;
- (void)stop;
- (void)send:(NSData *)command outData:(nullable NSData *)outData
  completion:(void (^)(NSData *response, NSData *data, NSError * _Nullable error))completion;

/// Card browser helpers via ImageCaptureCore.
- (NSArray<NSDictionary<NSString *, id> *> *)mediaFileDescriptors;
- (void)fetchThumbnailForIdentifier:(NSString *)identifier
                         completion:(void (^)(UIImage * _Nullable image))completion;
- (void)downloadFileForIdentifier:(NSString *)identifier
                           toURL:(NSURL *)destinationURL
                         progress:(void (^)(double fraction))progress
                       completion:(void (^)(NSURL * _Nullable savedURL, NSError * _Nullable error))completion;
/// Requests stopping the export queue after the current iOS ImageCaptureCore download completes.
- (void)requestStopAfterCurrentDownload;
@end

NS_ASSUME_NONNULL_END
