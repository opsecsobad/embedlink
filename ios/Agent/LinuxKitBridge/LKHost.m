// EmbedLink ⇄ LinuxKit glue. Reuses LinuxKit's own boot (AppDelegate -boot) from libiSHApp, without LinuxKit's
// app/scene delegates or its terminal: the Agent runs headless (Remote Control).
#import "LKHost.h"
#import "AppDelegate.h"
#import "AppGroup.h"
#import "Roots.h"
#import "SceneDelegate.h"
#import "UserPreferences.h"

// Private methods of LinuxKit's AppDelegate (app/AppDelegate.m).
@interface AppDelegate (EmbedLinkBoot)
- (int)boot;
- (void)configureDns;
@end

// LinuxKit's AppDelegate starts a GDB remote stub on port 1234 for development (app/DebugServer.c, which
// libiSHApp doesn't contain). EmbedLink never wants a debug port open on the phone: this stub satisfies
// the reference and does nothing.
void debug_server_start(int port) {
    (void)port;
}

@interface LKHost ()
@property (readwrite) LKHostState state;
@property (readwrite, nullable) NSString *errorMessage;
@property (nonatomic, nullable) AppDelegate *linuxKit;
@property (nonatomic) NSMutableArray<void (^)(NSString *_Nullable)> *waiting;
@end

@implementation LKHost

+ (LKHost *)shared {
    static LKHost *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [LKHost new]; });
    return shared;
}

- (instancetype)init {
    if (self = [super init])
        _waiting = [NSMutableArray new];
    return self;
}

- (BOOL)bundleHasRoot {
    return [NSBundle.mainBundle URLForResource:@"root" withExtension:@"tar.gz"] != nil;
}

- (BOOL)rootInstalled {
    NSURL *roots = [ContainerURL() URLByAppendingPathComponent:@"roots"];
    NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:roots.path error:nil];
    return names.count > 0;
}

- (void)finish:(NSString *_Nullable)error {
    self.errorMessage = error;
    self.state = error ? LKHostStateFailed : LKHostStateRunning;
    NSArray *callbacks = [self.waiting copy];
    [self.waiting removeAllObjects];
    for (void (^cb)(NSString *_Nullable) in callbacks)
        cb(error);
}

- (void)startWithBootCommand:(NSArray<NSString *> *)bootCommand completion:(void (^)(NSString *_Nullable))completion {
    NSAssert(NSThread.isMainThread, @"LKHost runs on the main thread");
    if (self.state == LKHostStateRunning) {
        completion(nil);
        return;
    }
    [self.waiting addObject:[completion copy]];
    if (self.state == LKHostStatePreparing)
        return;
    if (self.state == LKHostStateFailed && self.linuxKit != nil) {
        // The kernel can only boot once per process.
        [self finish:self.errorMessage ?: @"Debian failed to start. Quit and reopen EmbedLink to try again."];
        return;
    }
    self.state = LKHostStatePreparing;
    self.errorMessage = nil;

    UserPreferences *prefs = UserPreferences.shared;
    prefs.bootCommand = bootCommand;

    if (!self.rootInstalled && !self.bundleHasRoot) {
        [self finish:@"This build doesn't include the Debian image (root.tar.gz)."];
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // First use: unpacks root.tar.gz from the app bundle into the app's container (slow).
        NSString *error = nil;
        @try {
            Roots *roots = Roots.instance;
            if (roots.defaultRoot == nil || ![roots.roots containsObject:roots.defaultRoot])
                error = @"Unpacking Debian failed (not enough free space?).";
        } @catch (NSException *e) {
            error = [NSString stringWithFormat:@"Unpacking Debian failed: %@", e.reason];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                [self finish:error];
                return;
            }
            self.linuxKit = [AppDelegate new];
            int err = [self.linuxKit boot];
            if (err < 0) {
                NSLog(@"[LKHost] boot failed: %d", err);
                [self finish:[NSString stringWithFormat:@"Debian failed to boot (error %d). Quit and reopen EmbedLink to try again.", err]];
                return;
            }
            NSLog(@"[LKHost] Debian is running");
            [self finish:nil];
        });
    });
}

- (void)refreshNetwork {
    if (self.state == LKHostStateRunning)
        [self.linuxKit configureDns];
}

@end
