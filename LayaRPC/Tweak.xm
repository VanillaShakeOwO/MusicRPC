#import <Foundation/Foundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// Laya-only Now Playing exporter. This tweak is injected into Laya, so it reads
// only the metadata that Laya itself publishes and writes it to the shared group.
static NSString * const kGroup = @"group.com.music.laya.38594F6UG8";
static NSString * const kFile = @"laya-nowplaying.plist";

static void (*orig_setNowPlayingInfo)(id, SEL, NSDictionary *);

static void LayaExportInfo(NSDictionary *info) {
    if (![info isKindOfClass:NSDictionary.class]) return;
    NSString *title = [info[MPMediaItemPropertyTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyTitle] : @"";
    NSString *artist = [info[MPMediaItemPropertyArtist] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyArtist] : @"";
    NSString *album = [info[MPMediaItemPropertyAlbumTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyAlbumTitle] : @"";
    if (title.length == 0 && artist.length == 0) return;

    NSNumber *duration = [info[MPMediaItemPropertyPlaybackDuration] isKindOfClass:NSNumber.class] ? info[MPMediaItemPropertyPlaybackDuration] : @0;
    NSNumber *elapsed = [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] isKindOfClass:NSNumber.class] ? info[MPNowPlayingInfoPropertyElapsedPlaybackTime] : @0;
    NSNumber *rate = [info[MPNowPlayingInfoPropertyPlaybackRate] isKindOfClass:NSNumber.class] ? info[MPNowPlayingInfoPropertyPlaybackRate] : @1;
    NSNumber *defaultRate = [info[MPNowPlayingInfoPropertyDefaultPlaybackRate] isKindOfClass:NSNumber.class] ? info[MPNowPlayingInfoPropertyDefaultPlaybackRate] : @1;

    NSDictionary *payload = @{
        @"title": title,
        @"artist": artist,
        @"album": album,
        @"duration": duration,
        @"elapsed": elapsed,
        @"rate": rate,
        @"defaultRate": defaultRate,
        @"isPlaying": @([rate doubleValue] > 0.01),
        @"updatedAt": @([[NSDate date] timeIntervalSince1970]),
        @"source": @"Laya"
    };

    NSURL *container = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:kGroup];
    if (!container) return; // The host app's signed entitlements must include this group.
    NSURL *destination = [container URLByAppendingPathComponent:kFile];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:payload format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (data) [data writeToURL:destination options:NSDataWritingAtomic error:nil];
}

static void laya_setNowPlayingInfo(id self, SEL _cmd, NSDictionary *info) {
    orig_setNowPlayingInfo(self, _cmd, info);
    @try { LayaExportInfo(info); } @catch (__unused NSException *e) {}
}

%ctor {
    @autoreleasepool {
        // Only load in Laya. This is an additional guard against accidental injection elsewhere.
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
        if (![bundle isEqualToString:@"com.music.laya.38594F6UG8"]) return;
        Class cls = MPNowPlayingInfoCenter.class;
        SEL original = @selector(setNowPlayingInfo:);
        Method method = class_getInstanceMethod(cls, original);
        if (!method) return;
        IMP replacement = (IMP)laya_setNowPlayingInfo;
        orig_setNowPlayingInfo = (void (*)(id, SEL, NSDictionary *))method_setImplementation(method, (IMP)replacement);
    }
}
