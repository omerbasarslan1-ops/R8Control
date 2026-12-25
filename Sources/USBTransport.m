#import "USBTransport.h"
#import <ImageCaptureCore/ImageCaptureCore.h>

API_AVAILABLE(ios(15.2))
@interface USBTransport () <ICDeviceBrowserDelegate, ICCameraDeviceDelegate>
@property (nonatomic, strong) ICDeviceBrowser *browser;
@property (nonatomic, strong) ICCameraDevice *camera;
@end

@implementation USBTransport

- (void)start {
    self.browser = [[ICDeviceBrowser alloc] init];
    self.browser.delegate = self;
    self.browser.browsedDeviceTypeMask = (ICDeviceTypeMask)(ICDeviceTypeMaskCamera | ICDeviceLocationTypeMaskLocal);
    [self.browser requestControlAuthorizationWithCompletion:^(ICAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([status isEqualToString:ICAuthorizationStatusAuthorized]) {
                [self.browser start];
            } else if (self.onLost) {
                self.onLost(@"Camera control permission denied (check Settings)");
            }
        });
    }];
}

- (void)stop {
    [self.camera requestCloseSession];
    [self.browser stop];
    self.camera = nil;
}

- (void)send:(NSData *)command outData:(NSData *)outData
  completion:(void (^)(NSData *, NSData *, NSError *))completion {
    if (!self.camera) {
        completion([NSData data], [NSData data], [NSError errorWithDomain:@"usb" code:1 userInfo:nil]);
        return;
    }
    [self.camera requestSendPTPCommand:command outData:outData
                            completion:^(NSData *a, NSData *b, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(a ?: [NSData data], b ?: [NSData data], error);
        });
    }];
}

#pragma mark Browser
- (void)deviceBrowser:(ICDeviceBrowser *)browser didAddDevice:(ICDevice *)device moreComing:(BOOL)moreComing {
    if (![device isKindOfClass:[ICCameraDevice class]] || self.camera) return;
    self.camera = (ICCameraDevice *)device;
    self.camera.delegate = self;
    [self.camera requestOpenSession];
}

- (void)deviceBrowser:(ICDeviceBrowser *)browser didRemoveDevice:(ICDevice *)device moreGoing:(BOOL)moreGoing {
    if (device == self.camera) [self didRemoveDevice:device];
}

#pragma mark Device
- (void)device:(ICDevice *)device didOpenSessionWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (error) {
            if (self.onLost) self.onLost(error.localizedDescription);
        } else if (self.onReady) {
            self.onReady(device.name ?: @"Canon");
        }
    });
}
- (void)device:(ICDevice *)device didCloseSessionWithError:(NSError *)error {}
- (void)didRemoveDevice:(ICDevice *)device {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.camera) return;
        self.camera = nil;
        if (self.onLost) self.onLost(@"Camera unplugged");
    });
}

#pragma mark Unused camera callbacks
- (void)cameraDevice:(ICCameraDevice *)camera didAddItems:(NSArray<ICCameraItem *> *)items {}
- (void)cameraDevice:(ICCameraDevice *)camera didRemoveItems:(NSArray<ICCameraItem *> *)items {}
- (void)cameraDevice:(ICCameraDevice *)camera didRenameItems:(NSArray<ICCameraItem *> *)items {}
- (void)cameraDevice:(ICCameraDevice *)camera didReceiveThumbnail:(CGImageRef)thumbnail forItem:(ICCameraItem *)item error:(NSError *)error {}
- (void)cameraDevice:(ICCameraDevice *)camera didReceiveMetadata:(NSDictionary *)metadata forItem:(ICCameraItem *)item error:(NSError *)error {}
- (void)cameraDevice:(ICCameraDevice *)camera didReceivePTPEvent:(NSData *)eventData {}
- (void)cameraDeviceDidChangeCapability:(ICCameraDevice *)camera {}
- (void)deviceDidBecomeReadyWithCompleteContentCatalog:(ICCameraDevice *)device {}
- (void)cameraDeviceDidRemoveAccessRestriction:(ICDevice *)device {}
- (void)cameraDeviceDidEnableAccessRestriction:(ICDevice *)device {}
@end
