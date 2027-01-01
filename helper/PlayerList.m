// Lists every app that is playing something, not only the one macOS follows.
// Prints one line of JSON each time the list changes, and ends when Veylit does.
//
// It only reads. macOS sends every command to the player it follows, whichever
// player the command names, so there is nothing here to pause or skip with.

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <unistd.h>

static const NSTimeInterval kEvery = 1;
/// Pictures often arrive a moment after the title.
static const int kPictureTries = 6;

typedef void (*GetClients)(dispatch_queue_t, void (^)(NSArray *));
typedef void (*GetClient)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*ClientString)(id);
typedef int (*ClientPID)(id);
typedef id (*GetOrigin)(void);
typedef CFTypeRef (*MakePath)(id, id, id);
typedef void (*GetInfo)(id, bool, dispatch_queue_t, void (^)(NSDictionary *, id));
typedef void (*GetState)(id, dispatch_queue_t, void (^)(unsigned int));

static GetClients getClients;
static GetClient getMain;
static ClientString bundleOf, parentOf;
static ClientPID pidOf;
static GetOrigin localOrigin;
static MakePath makePath;
static GetInfo getInfo;
static GetState getState;
static dispatch_queue_t queue;

static BOOL load(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!h) return NO;
    getClients = (GetClients)dlsym(h, "MRMediaRemoteGetNowPlayingClients");
    getMain = (GetClient)dlsym(h, "MRMediaRemoteGetNowPlayingClient");
    bundleOf = (ClientString)dlsym(h, "MRNowPlayingClientGetBundleIdentifier");
    parentOf = (ClientString)dlsym(h, "MRNowPlayingClientGetParentAppBundleIdentifier");
    pidOf = (ClientPID)dlsym(h, "MRNowPlayingClientGetProcessIdentifier");
    localOrigin = (GetOrigin)dlsym(h, "MRMediaRemoteGetLocalOrigin");
    makePath = (MakePath)dlsym(h, "MRNowPlayingPlayerPathCreate");
    getInfo = (GetInfo)dlsym(h, "MRMediaRemoteGetNowPlayingInfoForPlayer");
    getState = (GetState)dlsym(h, "MRMediaRemoteGetPlaybackStateForPlayer");
    return getClients && getMain && bundleOf && parentOf && pidOf && localOrigin && makePath && getInfo && getState;
}

/// Waits for one answer. NO when macOS didn't give one in time.
static BOOL ask(void (^start)(dispatch_block_t done)) {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    start(^{ dispatch_semaphore_signal(s); });
    return dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0;
}

static NSString *text(NSDictionary *info, NSString *key) {
    id v = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    return [v isKindOfClass:NSString.class] ? v : @"";
}
static double number(NSDictionary *info, NSString *key) {
    id v = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    double n = [v isKindOfClass:NSNumber.class] ? [v doubleValue] : 0;
    return isfinite(n) ? n : 0;
}

/// Everyone who is playing, or nil if macOS didn't answer: that isn't the same as nobody.
static NSArray *players(NSMutableDictionary<NSString *, NSNumber *> *tries, NSMutableDictionary *pictures) {
    __block NSArray *clients = nil;
    __block id first = nil;
    if (!ask(^(dispatch_block_t done) { getClients(queue, ^(NSArray *a) { clients = [a copy] ?: @[]; done(); }); })) return nil;
    if (!ask(^(dispatch_block_t done) { getMain(queue, ^(id c) { first = c; done(); }); })) return nil;
    int mainPID = first ? pidOf(first) : 0;

    NSMutableArray *list = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id client in clients) {
        NSString *bundle = (__bridge NSString *)bundleOf(client), *parent = (__bridge NSString *)parentOf(client);
        int pid = pidOf(client);
        if (!bundle.length) continue;
        id path = (__bridge_transfer id)makePath(localOrigin(), client, nil);
        if (!path) continue;

        __block NSDictionary *info = nil;
        __block unsigned int state = 0;
        if (!ask(^(dispatch_block_t done) { getInfo(path, false, queue, ^(NSDictionary *i, id a) { info = [i copy]; done(); }); })) return nil;
        if (!ask(^(dispatch_block_t done) { getState(path, queue, ^(unsigned int s) { state = s; done(); }); })) return nil;
        NSString *title = text(info, @"Title");
        if (!title.length) continue;

        NSString *track = [NSString stringWithFormat:@"%@|%d|%@|%@|%@", bundle, pid, title, text(info, @"Artist"), text(info, @"Album")];
        [seen addObject:track];
        int tried = tries[track].intValue;
        if (tried < kPictureTries) {
            __block NSData *picture = nil;
            ask(^(dispatch_block_t done) { getInfo(path, true, queue, ^(NSDictionary *i, id a) {
                id d = i[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                // The song may have changed since: its picture would go to the wrong one.
                if ([d isKindOfClass:NSData.class] && [text(i, @"Title") isEqualToString:title]) picture = [d copy];
                done();
            }); });
            if (picture.length) pictures[track] = [picture base64EncodedStringWithOptions:0];
            tries[track] = @(picture.length ? kPictureTries : tried + 1);
        }

        NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
        [list addObject:@{
            @"id": [NSString stringWithFormat:@"%@|%d", bundle, pid], @"track": track,
            @"app": parent.length ? parent : bundle, @"title": title, @"artist": text(info, @"Artist"),
            @"playing": state == 1 ? @YES : @NO, @"main": pid == mainPID && pid > 0 ? @YES : @NO,
            @"duration": @(number(info, @"Duration")), @"elapsed": @(number(info, @"ElapsedTime")), @"rate": @(number(info, @"PlaybackRate")),
            @"stamp": @([stamp isKindOfClass:NSDate.class] ? stamp.timeIntervalSince1970 : 0),
        }];
    }
    for (NSString *track in tries.allKeys) if (![seen containsObject:track]) [tries removeObjectForKey:track];
    [list sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];
    return list;
}

__attribute__((visibility("default"))) void veylit_list_players(void) {
    if (!load()) { fprintf(stderr, "This version of macOS doesn't list players.\n"); exit(2); }
    queue = dispatch_queue_create("veylit.players", DISPATCH_QUEUE_SERIAL);
    NSMutableDictionary *tries = [NSMutableDictionary dictionary];
    NSArray *last = nil;
    pid_t parent = getppid();
    while (getppid() == parent) {
        @autoreleasepool {
            NSMutableDictionary *pictures = [NSMutableDictionary dictionary];
            NSArray *now = players(tries, pictures);
            if (now && (pictures.count || ![now isEqual:last])) {
                NSData *line = [NSJSONSerialization dataWithJSONObject:@{@"players": now, @"pictures": pictures} options:0 error:nil];
                if (line) {
                    fwrite(line.bytes, 1, line.length, stdout); fputc('\n', stdout);
                    if (fflush(stdout) != 0) exit(0);
                    last = now;
                }
            }
        }
        [NSThread sleepForTimeInterval:kEvery];
    }
    exit(0);
}
