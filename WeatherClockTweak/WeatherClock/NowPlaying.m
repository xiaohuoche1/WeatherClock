#import "NowPlaying.h"
#import <objc/runtime.h>
#import <dlfcn.h>
#import <CoreFoundation/CoreFoundation.h>

typedef void (*WCGetInfoFn)(dispatch_queue_t queue, void (^block)(CFDictionaryRef info));
typedef void (*WCIsPlayingFn)(dispatch_queue_t queue, void (^block)(Boolean playing));
typedef void (*WCGetClientFn)(dispatch_queue_t queue, void (^block)(id client));
typedef BOOL (*WCSendCommandFn)(int command, CFDictionaryRef userInfo);

static WCGetInfoFn wc_getInfo = NULL;
static WCIsPlayingFn wc_isPlaying = NULL;
static WCGetClientFn wc_getClient = NULL;
static WCSendCommandFn wc_sendCommand = NULL;
static dispatch_queue_t wc_npQueue = NULL;
static BOOL wc_mrLoaded = NO;

static void wc_loadMediaRemote(void) {
    if (wc_mrLoaded) return;
    wc_mrLoaded = YES;
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!h) return;
    wc_getInfo = (WCGetInfoFn)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    wc_isPlaying = (WCIsPlayingFn)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    wc_getClient = (WCGetClientFn)dlsym(h, "MRMediaRemoteGetNowPlayingClient");
    wc_sendCommand = (WCSendCommandFn)dlsym(h, "MRMediaRemoteSendCommand");
    wc_npQueue = dispatch_queue_create("com.jiboteng.weatherclock.nowplaying", DISPATCH_QUEUE_SERIAL);
}

@implementation WCNowPlayingItem
@end

@implementation WCNowPlaying

+ (instancetype)shared {
    static WCNowPlaying *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[WCNowPlaying alloc] init]; });
    return s;
}

+ (BOOL)sendCommand:(NSInteger)command {
    wc_loadMediaRemote();
    if (!wc_sendCommand) return NO;
    @try {
        return wc_sendCommand((int)command, NULL) ? YES : NO;
    } @catch (NSException *e) {
        return NO;
    }
}

- (void)fetch:(void (^)(WCNowPlayingItem *_Nullable item))completion {
    wc_loadMediaRemote();
    if (!wc_getInfo || !wc_npQueue) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil); });
        return;
    }
    __block NSString *clientBundle = nil;
    if (wc_getClient) {
        wc_getClient(wc_npQueue, ^(id client) {
            @try {
                // 不同系统版本里这个属性名不一样，逐个试
                for (NSString *k in @[@"bundleIdentifier", @"clientApplicationBundleIdentifier",
                                      @"_bundleIdentifier", @"bundleID"]) {
                    id v = [client valueForKey:k];
                    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) {
                        clientBundle = v;
                        break;
                    }
                }
            } @catch (NSException *e) { }
        });
    }

    __block CFDictionaryRef info = NULL;
    wc_getInfo(wc_npQueue, ^(CFDictionaryRef d) {
        if (d) info = CFRetain(d);
        dispatch_async(dispatch_get_main_queue(), ^{
            WCNowPlayingItem *item = [self itemFromDictionary:(__bridge NSDictionary *)info];
            if (item && item.bundleId.length == 0 && clientBundle.length > 0) item.bundleId = clientBundle;
            if (info) CFRelease(info);
            if (completion) completion(item);
        });
    });
}

- (WCNowPlayingItem *)itemFromDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]] || d.count == 0) return nil;

    NSString *title = [self stringIn:d keys:@[@"kMRMediaRemoteNowPlayingInfoTitle", @"Title"]];
    NSString *artist = [self stringIn:d keys:@[@"kMRMediaRemoteNowPlayingInfoArtist", @"Artist"]];
    NSString *album = [self stringIn:d keys:@[@"kMRMediaRemoteNowPlayingInfoAlbum", @"Album"]];
    if (title.length == 0 && artist.length == 0) return nil;

    WCNowPlayingItem *it = [[WCNowPlayingItem alloc] init];
    it.title = title ?: @"";
    it.artist = artist ?: @"";
    it.album = album ?: @"";
    it.bundleId = [self stringIn:d keys:@[@"kMRMediaRemoteNowPlayingInfoClientBundleIdentifier",
                                          @"kMRMediaRemoteNowPlayingInfoBundleIdentifier",
                                          @"kMRNowPlayingClientBundleIdentifier",
                                          @"ClientBundleIdentifier",
                                          @"bundleIdentifier"]] ?: @"";

    NSNumber *elapsed = [self numberIn:d keys:@[@"kMRMediaRemoteNowPlayingInfoElapsedTime", @"ElapsedTime"]];
    NSNumber *duration = [self numberIn:d keys:@[@"kMRMediaRemoteNowPlayingInfoDuration", @"Duration"]];
    it.elapsed = elapsed ? elapsed.doubleValue : 0;
    it.duration = duration ? duration.doubleValue : 0;

    id rate = d[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] ?: d[@"PlaybackRate"];
    it.playing = (![rate isKindOfClass:[NSNumber class]] || [rate doubleValue] > 0);

    NSData *art = nil;
    for (NSString *k in @[@"kMRMediaRemoteNowPlayingInfoArtworkData", @"ArtworkData"]) {
        id v = d[k];
        if ([v isKindOfClass:[NSData class]] && [(NSData *)v length] > 0) { art = v; break; }
    }
    if (art) {
        UIImage *img = [UIImage imageWithData:art];
        if (img) it.artwork = img;
    }
    return it;
}

- (nullable NSString *)stringIn:(NSDictionary *)d keys:(NSArray *)keys {
    for (NSString *k in keys) {
        id v = d[k];
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return v;
    }
    return nil;
}

- (nullable NSNumber *)numberIn:(NSDictionary *)d keys:(NSArray *)keys {
    for (NSString *k in keys) {
        id v = d[k];
        if ([v isKindOfClass:[NSNumber class]]) return v;
    }
    return nil;
}

@end