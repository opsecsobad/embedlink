// EmbedLink ⇄ LinuxKit: boots the embedded Debian on demand and hands out its terminal.
// The only LinuxKit-facing header Swift sees (via EmbedLink-Bridging-Header.h); vendor headers stay in LKHost.m.
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, LKHostState) {
    LKHostStateIdle = 0,
    LKHostStatePreparing,
    LKHostStateRunning,
    LKHostStateFailed,
};

@interface LKHost : NSObject

@property (class, readonly) LKHost *shared;
@property (readonly) LKHostState state;
@property (readonly, nullable) NSString *errorMessage;
/// Debian is already unpacked (later starts take seconds, the first one minutes).
@property (readonly) BOOL rootInstalled;
/// The app bundle carries the Debian image (root.tar.gz).
@property (readonly) BOOL bundleHasRoot;

/// Unpacks Debian on first use (slow, off the main thread), then boots it once per app launch.
/// `command` is what each terminal session runs. The completion runs on the main queue (nil = running).
- (void)startWithLaunchCommand:(NSArray<NSString *> *)command completion:(void (^)(NSString *_Nullable error))completion;

/// LinuxKit's terminal (xterm.js) running the launch command; created on first call, then reused.
/// When the command exits, LinuxKit starts it again.
- (UIViewController *)terminalViewController;

/// Rewrites /etc/resolv.conf from the iPhone's current DNS servers (call after network changes).
- (void)refreshNetwork;

@end

NS_ASSUME_NONNULL_END
