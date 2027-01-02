#import "USBTransport.h"
#import <ImageCaptureCore/ImageCaptureCore.h>
#import <sys/types.h>

@interface USBTransport () <ICDeviceBrowserDelegate, ICCameraDeviceDelegate, ICCameraDeviceDownloadDelegate>
@property (nonatomic, strong) ICDeviceBrowser *browser;
@property (nonatomic, strong) ICCameraDevice *camera;
@property (nonatomic, strong) NSMutableDictionary<NSString *, ICCameraFile *> *filesById;
@property (nonatomic, strong) NSMutableDictionary<NSString *, void (^)(UIImage * _Nullable)> *thumbCallbacks;
@property (nonatomic, strong) NSMutableDictionary<NSString *, void (^)(NSURL * _Nullable, NSError * _Nullable)> *downloadCallbacks;
@property (nonatomic, strong) NSMutableDictionary<NSString *, void (^)(double)> *downloadProgressCallbacks;
@property (nonatomic, strong) NSMutableSet<NSString *> *stopAfterCurrentDownloadKeys;
@property (nonatomic, assign, readwrite) BOOL catalogReady;
@property (nonatomic, assign) BOOL notifyPending;
@property (nonatomic, assign) NSInteger activeThumbs;
@property (nonatomic, assign) NSInteger openRetries;
@end

@implementation USBTransport

- (instancetype)init {
    self = [super init];
    if (self) {
        _filesById = [NSMutableDictionary dictionary];
        _thumbCallbacks = [NSMutableDictionary dictionary];
        _downloadCallbacks = [NSMutableDictionary dictionary];
        _downloadProgressCallbacks = [NSMutableDictionary dictionary];
        _stopAfterCurrentDownloadKeys = [NSMutableSet set];
        _catalogReady = NO;
    }
    return self;
}

- (void)start {
    self.catalogReady = NO;
    self.openRetries = 0;
    self.browser = [[ICDeviceBrowser alloc] init];
    self.browser.delegate = self;
    self.browser.browsedDeviceTypeMask = (ICDeviceTypeMask)(ICDeviceTypeMaskCamera | ICDeviceLocationTypeMaskLocal);
    // The simulator's browser lacks this method; USB now starts at launch, so never crash on it.
    if (![self.browser respondsToSelector:@selector(requestControlAuthorizationWithCompletion:)]) {
        if (self.onLost) self.onLost(@"USB camera access is not available on this device");
        return;
    }
    [self.browser requestControlAuthorizationWithCompletion:^(ICAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.browser) return; // stopped while waiting for permission
            if ([status isEqualToString:ICAuthorizationStatusAuthorized]) {
                [self.browser start];
            } else if (self.onLost) {
                self.onLost(@"Camera control permission denied (check Settings)");
            }
        });
    }];
}

- (void)stop {
    self.catalogReady = NO;
    ICCameraDevice *camera = self.camera;
    if (camera) {
        [camera requestCloseSession];
    }
    // Resolve pending app callbacks before detaching the device delegate.
    NSError *stopError = [NSError errorWithDomain:@"usb" code:4
                                         userInfo:@{NSLocalizedDescriptionKey: @"USB camera disconnected during file export"}];
    NSArray *pendingDownloads = [self.downloadCallbacks allValues];
    [self.downloadCallbacks removeAllObjects];
    [self.downloadProgressCallbacks removeAllObjects];
    [self.stopAfterCurrentDownloadKeys removeAllObjects];
    for (void (^cb)(NSURL * _Nullable, NSError * _Nullable) in pendingDownloads) {
        cb(nil, stopError);
    }
    // ImageCaptureCore does not zero these, so clear them or it may message freed memory.
    self.camera.delegate = nil;
    self.browser.delegate = nil;
    [self.browser stop];
    self.browser = nil;
    self.camera = nil;
    [self.filesById removeAllObjects];
    [self.thumbCallbacks removeAllObjects];
    self.activeThumbs = 0;
}

- (void)dealloc {
    _camera.delegate = nil;
    _browser.delegate = nil;
}

- (void)send:(NSData *)command outData:(NSData *)outData
  completion:(void (^)(NSData *, NSData *, NSError *))completion {
    if (!self.camera) {
        NSError *err = [NSError errorWithDomain:@"usb" code:1 userInfo:@{NSLocalizedDescriptionKey: @"USB camera not connected"}];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion([NSData data], [NSData data], err);
        });
        return;
    }
    [self.camera requestSendPTPCommand:command outData:outData
                            completion:^(NSData *a, NSData *b, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(a ?: [NSData data], b ?: [NSData data], error);
        });
    }];
}

#pragma mark Card Browser Helpers
- (void)collectFilesFromItems:(NSArray<ICCameraItem *> *)items into:(NSMutableArray<ICCameraFile *> *)outFiles {
    for (ICCameraItem *item in items) {
        if ([item isKindOfClass:[ICCameraFile class]]) {
            [outFiles addObject:(ICCameraFile *)item];
        } else if ([item isKindOfClass:[ICCameraFolder class]]) {
            NSArray<ICCameraItem *> *children = ((ICCameraFolder *)item).contents;
            if (children.count > 0) {
                [self collectFilesFromItems:children into:outFiles];
            }
        }
    }
}

- (NSString *)identifierForFile:(ICCameraFile *)file {
    NSString *name = file.name ?: @"ITEM";
    NSString *parent = file.parentFolder.name ?: @"";
    return [NSString stringWithFormat:@"%@/%@-%p", parent, name, file];
}

- (void)notifyMediaChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.notifyPending) return;
        self.notifyPending = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            self.notifyPending = NO;
            if (self.onMediaChanged) self.onMediaChanged();
        });
    });
}

- (NSArray<NSDictionary<NSString *, id> *> *)mediaFileDescriptors {
    NSMutableArray<NSDictionary<NSString *, id> *> *out = [NSMutableArray array];
    if (!self.camera) {
        [self.filesById removeAllObjects];
        return out;
    }

    NSMutableArray<ICCameraFile *> *collected = [NSMutableArray array];
    NSArray<ICCameraItem *> *mediaItems = self.camera.mediaFiles ?: @[];
    if (mediaItems.count > 0) {
        [self collectFilesFromItems:mediaItems into:collected];
    }
    if (collected.count == 0 && self.camera.contents.count > 0) {
        [self collectFilesFromItems:self.camera.contents into:collected];
    }

    // Preserve active identifier mappings so in-flight thumbnail/download callbacks stay valid.
    NSMutableSet<NSString *> *activeIds = [NSMutableSet set];
    for (ICCameraFile *file in collected) {
        NSString *name = file.name ?: @"ITEM";
        NSString *identifier = [self identifierForFile:file];
        [activeIds addObject:identifier];
        self.filesById[identifier] = file;

        NSString *lower = name.lowercaseString;
        BOOL isVideo = [lower hasSuffix:@".mp4"] || [lower hasSuffix:@".mov"] || [lower hasSuffix:@".crm"] || [lower hasSuffix:@".mxf"] || [lower hasSuffix:@".mts"];
        NSMutableDictionary<NSString *, id> *dict = [NSMutableDictionary dictionary];
        dict[@"id"] = identifier;
        dict[@"name"] = name;
        dict[@"path"] = file.parentFolder.name ? [NSString stringWithFormat:@"%@/%@", file.parentFolder.name, name] : name;
        dict[@"isVideo"] = @(isVideo);
        dict[@"size"] = @(file.fileSize);
        if (file.creationDate) dict[@"date"] = file.creationDate;
        [out addObject:dict];
    }

    // Prune removed files only if no download callback is pending for them.
    NSArray<NSString *> *existingKeys = [self.filesById allKeys];
    for (NSString *key in existingKeys) {
        if (![activeIds containsObject:key] && !self.downloadCallbacks[key]) {
            [self.filesById removeObjectForKey:key];
        }
    }
    return out;
}

- (void)fetchThumbnailForIdentifier:(NSString *)identifier
                         completion:(void (^)(UIImage * _Nullable))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        ICCameraFile *file = self.filesById[identifier];
        if (!file) { completion(nil); return; }
        CGImageRef rawThumb = file.thumbnail;
        if (rawThumb != NULL) {
            CGImageRetain(rawThumb);
            UIImage *img = [UIImage imageWithCGImage:rawThumb];
            CGImageRelease(rawThumb);
            completion(img);
            return;
        }
        if (self.activeThumbs >= 4) { completion(nil); return; }
        self.activeThumbs += 1;
        self.thumbCallbacks[identifier] = completion;
        [file requestThumbnail];
    });
}

- (void)downloadFileForIdentifier:(NSString *)identifier
                           toURL:(NSURL *)destinationURL
                         progress:(void (^)(double))progress
                       completion:(void (^)(NSURL * _Nullable, NSError * _Nullable))completion {
    ICCameraFile *file = self.filesById[identifier];
    if (!file || !self.camera) {
        NSError *err = [NSError errorWithDomain:@"usb" code:2 userInfo:@{NSLocalizedDescriptionKey: @"File not found on camera card"}];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, err); });
        return;
    }
    NSURL *folderURL = [destinationURL URLByDeletingLastPathComponent];
    NSString *filename = [destinationURL lastPathComponent];
    NSString *key = [self identifierForFile:file];
    self.downloadCallbacks[key] = completion;
    if (progress) self.downloadProgressCallbacks[key] = [progress copy];
    NSDictionary<ICDownloadOption, id> *opts = @{
        ICDownloadsDirectoryURL: folderURL,
        ICSaveAsFilename: filename,
        ICOverwrite: @YES
    };
    [self.camera requestDownloadFile:file options:opts downloadDelegate:self
               didDownloadSelector:@selector(didDownloadFile:error:options:contextInfo:) contextInfo:nil];
}

- (void)requestStopAfterCurrentDownload {
    dispatch_async(dispatch_get_main_queue(), ^{
        // The iOS ImageCaptureCore SDK does not expose ICCameraDevice.cancelDownload.
        // Stop the export queue cooperatively after the in-flight file finishes.
        [self.stopAfterCurrentDownloadKeys addObjectsFromArray:self.downloadCallbacks.allKeys];
    });
}

- (void)didReceiveDownloadProgressForFile:(ICCameraFile *)file
                         downloadedBytes:(off_t)downloadedBytes
                                 maxBytes:(off_t)maxBytes {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *key = [self identifierForFile:file];
        void (^progress)(double) = self.downloadProgressCallbacks[key];
        if (!progress) return;
        if (maxBytes <= 0) {
            progress(0.0);
            return;
        }
        double fraction = (double)downloadedBytes / (double)maxBytes;
        progress(MIN(1.0, MAX(0.0, fraction)));
    });
}

- (void)didDownloadFile:(ICCameraFile *)file error:(NSError *)error options:(NSDictionary *)options contextInfo:(void *)contextInfo {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *key = [self identifierForFile:file];
        void (^cb)(NSURL * _Nullable, NSError * _Nullable) = self.downloadCallbacks[key];
        BOOL stopAfterCurrent = [self.stopAfterCurrentDownloadKeys containsObject:key];
        [self.stopAfterCurrentDownloadKeys removeObject:key];
        [self.downloadCallbacks removeObjectForKey:key];
        [self.downloadProgressCallbacks removeObjectForKey:key];
        if (!cb) return;
        if (error) {
            cb(nil, error);
            return;
        }
        NSURL *dir = options[ICDownloadsDirectoryURL];
        NSString *savedName = options[ICSavedFilename] ?: options[ICSaveAsFilename] ?: file.name;
        NSURL *finalURL = (dir && savedName) ? [dir URLByAppendingPathComponent:savedName] : nil;
        if (stopAfterCurrent) {
            if (finalURL) [[NSFileManager defaultManager] removeItemAtURL:finalURL error:nil];
            NSError *stopError = [NSError errorWithDomain:@"usb" code:5
                userInfo:@{NSLocalizedDescriptionKey: @"Export stopped after the active file finished"}];
            cb(nil, stopError);
            return;
        }
        cb(finalURL, nil);
    });
}

#pragma mark Browser
- (void)deviceBrowser:(ICDeviceBrowser *)browser didAddDevice:(ICDevice *)device moreComing:(BOOL)moreComing {
    if (![device isKindOfClass:[ICCameraDevice class]] || self.camera) return;
    self.catalogReady = NO;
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
            ICCameraDevice *camera = self.camera;
            if (camera && camera == device && self.openRetries < 5) {
                self.openRetries += 1;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (self.camera == camera) [camera requestOpenSession];
                });
            }
        } else if (self.onReady) {
            self.openRetries = 0;
            self.onReady(device.name ?: @"Canon");
        }
    });
}

- (void)device:(ICDevice *)device didCloseSessionWithError:(NSError *)error {}

- (void)didRemoveDevice:(ICDevice *)device {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.camera) return;
        self.catalogReady = NO;
        self.camera = nil;
        [self.filesById removeAllObjects];
        [self.thumbCallbacks removeAllObjects];
        NSError *unplugErr = [NSError errorWithDomain:@"usb" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Camera unplugged"}];
        NSArray *pendingDownloads = [self.downloadCallbacks allValues];
        [self.downloadCallbacks removeAllObjects];
        [self.downloadProgressCallbacks removeAllObjects];
        [self.stopAfterCurrentDownloadKeys removeAllObjects];
        for (void (^cb)(NSURL * _Nullable, NSError * _Nullable) in pendingDownloads) {
            cb(nil, unplugErr);
        }
        self.activeThumbs = 0;
        if (self.onLost) self.onLost(@"Camera unplugged");
    });
}

#pragma mark Camera callbacks
- (void)cameraDevice:(ICCameraDevice *)camera didAddItems:(NSArray<ICCameraItem *> *)items {
    if (items.count > 0) [self notifyMediaChanged];
}

- (void)cameraDevice:(ICCameraDevice *)camera didRemoveItems:(NSArray<ICCameraItem *> *)items {
    if (items.count > 0) [self notifyMediaChanged];
}

- (void)cameraDevice:(ICCameraDevice *)camera didRenameItems:(NSArray<ICCameraItem *> *)items {
    if (items.count > 0) [self notifyMediaChanged];
}

- (void)cameraDevice:(ICCameraDevice *)camera didReceiveThumbnail:(CGImageRef)thumbnail forItem:(ICCameraItem *)item error:(NSError *)error {
    // Convert CGImageRef synchronously before ImageCaptureCore can release it!
    UIImage *img = nil;
    if (thumbnail != NULL) {
        CGImageRetain(thumbnail);
        img = [UIImage imageWithCGImage:thumbnail];
        CGImageRelease(thumbnail);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *matchedKey = nil;
        for (NSString *key in self.filesById) {
            if (self.filesById[key] == item) { matchedKey = key; break; }
        }
        if (self.activeThumbs > 0) self.activeThumbs -= 1;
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

- (void)deviceDidBecomeReadyWithCompleteContentCatalog:(ICCameraDevice *)device {
    self.catalogReady = YES;
    [self notifyMediaChanged];
}

- (void)cameraDeviceDidRemoveAccessRestriction:(ICDevice *)device {}
- (void)cameraDeviceDidEnableAccessRestriction:(ICDevice *)device {}
@end
