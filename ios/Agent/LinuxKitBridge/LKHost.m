// EmbedLink ⇄ LinuxKit glue. Reuses LinuxKit's own boot (AppDelegate -boot) and terminal
// (Terminal.storyboard / TerminalViewController) from libiSHApp, without LinuxKit's app/scene delegates.
// The agent itself runs headless (Remote Control); the terminal only shows what it's doing.
#import "LKHost.h"
#import "AppDelegate.h"
#import "AppGroup.h"
#import "Roots.h"
#import "SceneDelegate.h"
#import "Theme.h"
#import "TerminalViewController.h"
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
@property (nonatomic, nullable) TerminalViewController *terminal;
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

/// Terminal colours matching EmbedLink's pixel look (night background, ember cursor).
+ (Theme *)embedLinkTheme {
    Palette *p = [[Palette alloc] initWithForegroundColor:@"#ffe9c9"
                                          backgroundColor:@"#1a1433"
                                              cursorColor:@"#ff7a1a"
                                    colorPaletteOverrides:@[
        @"#120d24", @"#ff8aa8", @"#74f0b8", @"#ffd479", @"#5ac8fa", @"#c79bff", @"#7fe7e7", @"#ffe9c9",
        @"#4b4370", @"#ffa8bd", @"#a5f5d0", @"#ffe3a3", @"#8fdcff", @"#dcc2ff", @"#a8f3f3", @"#ffffff",
    ]];
    return [[Theme alloc] initWithName:@"embedlink" palette:p appearance:ThemeAppearance.alwaysDark];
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
    if (self.terminalCommand.count > 0)
        prefs.launchCommand = self.terminalCommand;
    prefs.theme = [LKHost embedLinkTheme];
    prefs.colorScheme = ColorSchemeAlwaysDark;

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

- (UIViewController *)terminalViewController {
    NSAssert(self.state == LKHostStateRunning, @"start LinuxKit first");
    if (self.terminal == nil) {
        UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"Terminal" bundle:nil];
        TerminalViewController *vc = (TerminalViewController *) [storyboard instantiateInitialViewController];
        currentTerminalViewController = vc;
        [vc startNewSession];
        self.terminal = vc;
    }
    currentTerminalViewController = self.terminal;
    return self.terminal;
}

- (void)refreshNetwork {
    if (self.state == LKHostStateRunning)
        [self.linuxKit configureDns];
}

@end
