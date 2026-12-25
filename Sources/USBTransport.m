#import "USBTransport.h"
#import <ImageCaptureCore/ImageCaptureCore.h>

API_AVAILABLE(ios(15.2))
@interface USBTransport () <ICDeviceBrowserDelegate, ICCameraDeviceDelegate, ICCameraDeviceDownloadDelegate>
@property (nonatomic, strong) ICDeviceBrowser *browser;
@property (nonatomic, strong) ICCameraDevice *camera;
@property (nonatomic, strong) NSMutableDictionary<NSString *, ICCameraFile *> *filesById;
@property (nonatomic, strong) NSMutableDictionary<NSString *, void (^)(UIImage * _Nullable)> *thumbCallbacks;
@property (nonatomic, strong) NSMutableDictionary<NSString *, void (^)(NSURL * _Nullable, NSError * _Nullable)> *downloadCallbacks;
@end

@implementation USBTransport

- (instancetype)init {
    self = [super init];
    if (self) {
        _filesById = [NSMutableDictionary dictionary];
        _thumbCallbacks = [NSMutableDictionary dictionary];
        _downloadCallbacks = [NSMutableDictionary dictionary];
    }
    return self;
}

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
    [self.filesById removeAllObjects];
    [self.thumbCallbacks removeAllObjects];
    [self.downloadCallbacks removeAllObjects];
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

#pragma mark Card Browser
- (NSArray<NSDictionary<NSString *, id> *> *)mediaFileDescriptors {
    NSMutableArray<NSDictionary<NSString *, id> *> *out = [NSMutableArray array];
    [self.filesById removeAllObjects];
    if (!self.camera) return out;
    NSArray<ICCameraItem *> *items = self.camera.mediaFiles ?: @[];
    for (ICCameraItem *item in items) {
        if (![item isKindOfClass:[ICCameraFile class]]) continue;
        ICCameraFile *file = (ICCameraFile *)item;
        NSString *name = file.name ?: @"ITEM";
        NSString *identifier = [NSString stringWithFormat:@"%p-%@", file, name];
        self.filesById[identifier] = file;
        NSString *lower = name.lowercaseString;
        BOOL isVideo = [lower hasSuffix:@".mp4"] || [lower hasSuffix:@".mov"] || [lower hasSuffix:@".crm"] || [lower hasSuffix:@".mxf"];
        NSMutableDictionary<NSString *, id> *dict = [NSMutableDictionary dictionary];
        dict[@"id"] = identifier;
        dict[@"name"] = name;
        dict[@"isVideo"] = @(isVideo);
        dict[@"size"] = @(file.fileSize);
        if (file.creationDate) dict[@"date"] = file.creationDate;
        [out addObject:dict];
    }
    return out;
}

- (void)fetchThumbnailForIdentifier:(NSString *)identifier
                         completion:(void (^)(UIImage * _Nullable))completion {
    ICCameraFile *file = self.filesById[identifier];
    if (!file) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        return;
    }
    if (file.thumbnail) {
        UIImage *img = [UIImage imageWithCGImage:file.thumbnail];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(img); });
        return;
    }
    self.thumbCallbacks[identifier] = completion;
    [file requestThumbnail];
}

- (void)downloadFileForIdentifier:(NSString *)identifier
                           toURL:(NSURL *)destinationURL
                      completion:(void (^)(NSURL * _Nullable, NSError * _Nullable))completion {
    ICCameraFile *file = self.filesById[identifier];
    if (!file || !self.camera) {
        NSError *err = [NSError errorWithDomain:@"usb" code:2 userInfo:@{NSLocalizedDescriptionKey: @"File not found on camera card"}];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, err); });
        return;
    }
    NSURL *folderURL = [destinationURL URLByDeletingLastPathComponent];
    NSString *filename = [destinationURL lastPathComponent];
    self.downloadCallbacks[file.name ?: identifier] = completion;
    NSDictionary<ICDownloadOption, id> *opts = @{
        ICDownloadsDirectoryURL: folderURL,
        ICSaveAsFilename: filename,
        ICOverwrite: @YES
    };
    [self.camera requestDownloadFile:file options:opts downloadDelegate:self
               didDownloadSelector:@selector(didDownloadFile:error:options:contextInfo:) contextInfo:nil];
}

- (void)didDownloadFile:(ICCameraFile *)file error:(NSError *)error options:(NSDictionary *)options contextInfo:(void *)contextInfo {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *key = file.name ?: @"";
        void (^cb)(NSURL * _Nullable, NSError * _Nullable) = self.downloadCallbacks[key];
        [self.downloadCallbacks removeObjectForKey:key];
        if (!cb) return;
        if (error) {
            cb(nil, error);
            return;
        }
        NSURL *dir = options[ICDownloadsDirectoryURL];
        NSString *savedName = options[ICSavedFilename] ?: options[ICSaveAsFilename] ?: file.name;
        NSURL *finalURL = (dir && savedName) ? [dir URLByAppendingPathComponent:savedName] : nil;
        cb(finalURL, nil);
    });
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
        [self.filesById removeAllObjects];
        if (self.onLost) self.onLost(@"Camera unplugged");
    });
}

#pragma mark Camera callbacks
- (void)cameraDevice:(ICCameraDevice *)camera didAddItems:(NSArray<ICCameraItem *> *)items {}
- (void)cameraDevice:(ICCameraDevice *)camera didRemoveItems:(NSArray<ICCameraItem *> *)items {}
- (void)cameraDevice:(ICCameraDevice *)camera didRenameItems:(NSArray<ICCameraItem *> *)items {}
- (void)cameraDevice:(ICCameraDevice *)camera didReceiveThumbnail:(CGImageRef)thumbnail forItem:(ICCameraItem *)item error:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIImage *img = thumbnail ? [UIImage imageWithCGImage:thumbnail] : nil;
        NSString *matchedKey = nil;
        for (NSString *key in self.filesById) {
            if (self.filesById[key] == item) { matchedKey = key; break; }
        }
        if (matchedKey) {
            void (^cb)(UIImage * _Nullable) = self.thumbCallbacks[matchedKey];
            [self.thumbCallbacks removeObjectForKey:matchedKey];
            if (cb) cb(img);
        }
    });
}
- (void)cameraDevice:(ICCameraDevice *)camera didReceiveMetadata:(NSDictionary *)metadata forItem:(ICCameraItem *)item error:(NSError *)error {}
- (void)cameraDevice:(ICCameraDevice *)camera didReceivePTPEvent:(NSData *)eventData {}
- (void)cameraDeviceDidChangeCapability:(ICCameraDevice *)camera {}
- (void)deviceDidBecomeReadyWithCompleteContentCatalog:(ICCameraDevice *)device {}
- (void)cameraDeviceDidRemoveAccessRestriction:(ICDevice *)device {}
- (void)cameraDeviceDidEnableAccessRestriction:(ICDevice *)device {}
@end
