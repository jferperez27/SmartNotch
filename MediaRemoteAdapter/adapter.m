// Tiny shim loaded into Apple's /usr/bin/perl (a platform binary, which macOS 15.4+ still
// lets talk to the private MediaRemote framework). Same technique as ungive/mediaremote-adapter.
//
//   adapter_stream  prints one JSON object per line whenever now-playing state changes
//   adapter_send    performs one command taken from env SN_CMD (+ SN_POS for seek, seconds)
//
// Perl installs these as XSUBs and calls them as void f(void *interp, void *cv); both unused.
#import <Foundation/Foundation.h>
#include <dlfcn.h>

typedef void (^InfoBlock)(NSDictionary *);
typedef void (^BoolBlock)(Boolean);
typedef void (^PidBlock)(int);

static void (*GetInfo)(dispatch_queue_t, InfoBlock);
static void (*GetIsPlaying)(dispatch_queue_t, BoolBlock);
static void (*GetPid)(dispatch_queue_t, PidBlock);
static void (*RegisterNotes)(dispatch_queue_t);
static Boolean (*SendCommand)(int, NSDictionary *);
static void (*SetElapsed)(double);

static BOOL load(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!h) return NO;
    GetInfo = dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    GetIsPlaying = dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    GetPid = dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID");
    RegisterNotes = dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    SendCommand = dlsym(h, "MRMediaRemoteSendCommand");
    SetElapsed = dlsym(h, "MRMediaRemoteSetElapsedTime");
    return GetInfo && GetIsPlaying && GetPid;
}

static void emit(NSDictionary *d) {
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    if (!j) return;
    fwrite(j.bytes, 1, j.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id nn(id v) { return v ?: [NSNull null]; }

static void snapshot(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    GetInfo(q, ^(NSDictionary *info) {
        GetIsPlaying(q, ^(Boolean playing) {
            GetPid(q, ^(int pid) {
                if (!info || info.count == 0) { emit(@{@"empty": @YES}); return; }
                NSDate *ts = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                NSNumber *rate = info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];
                emit(@{
                    @"title": nn(info[@"kMRMediaRemoteNowPlayingInfoTitle"]),
                    @"artist": nn(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
                    @"album": nn(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]),
                    @"duration": nn(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
                    @"elapsed": nn(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]),
                    @"rate": nn(rate),
                    @"timestamp": ts ? @(ts.timeIntervalSince1970) : [NSNull null],
                    @"playing": @(playing),
                    @"pid": @(pid),
                    @"artwork": art ? [art base64EncodedStringWithOptions:0] : [NSNull null],
                });
            });
        });
    });
}

static dispatch_source_t debounce;
static void schedule(void) {
    // Notifications arrive in bursts; coalesce.
    static dispatch_source_t timer;
    if (timer) dispatch_source_cancel(timer);
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), DISPATCH_TIME_FOREVER, 5 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{ snapshot(); });
    dispatch_resume(timer);
}

/// Exit as soon as SmartNotch does, however it ends (quit, crash, kill -9). The stream only writes
/// when something changes, so without this a helper whose app died while music was paused would
/// never hit the broken pipe and would run on, orphaned, forever.
static dispatch_source_t parentWatch;
static void exitWithParent(void) {
    pid_t parent = getppid();
    if (parent <= 1) exit(0);   // already orphaned
    parentWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)parent, DISPATCH_PROC_EXIT,
                                         dispatch_get_main_queue());
    dispatch_source_set_event_handler(parentWatch, ^{ exit(0); });
    dispatch_resume(parentWatch);
    // The parent may have exited between getppid() and the source starting to watch.
    if (getppid() != parent) exit(0);
}

void adapter_stream(void *interp, void *cv) {
    @autoreleasepool {
        exitWithParent();
        if (!load()) { emit(@{@"error": @"MediaRemote unavailable"}); return; }
        RegisterNotes(dispatch_get_main_queue());
        NSArray *names = @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                           @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                           @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"];
        for (NSString *n in names) {
            [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:nil
                                                          usingBlock:^(NSNotification *x) { schedule(); }];
        }
        snapshot();
        [[NSRunLoop mainRunLoop] run];
    }
}

void adapter_send(void *interp, void *cv) {
    @autoreleasepool {
        if (!load()) return;
        const char *cmd = getenv("SN_CMD");
        if (cmd && SendCommand) SendCommand(atoi(cmd), @{});
        const char *pos = getenv("SN_POS");
        if (pos && SetElapsed) SetElapsed(atof(pos));
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
    }
}
