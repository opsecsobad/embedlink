// EmbedLink ⇄ LinuxKit: boots the embedded Debian on demand. No terminal: Debian's init starts the agent
// daemon (embedlink-agentd), which the app drives through files in Documents/.agent.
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

/// Unpacks Debian on first use (slow, off the main thread), then boots it once per app launch with `bootCommand`
/// as PID 1. The completion runs on the main queue (nil = running).
- (void)startWithBootCommand:(NSArray<NSString *> *)bootCommand completion:(void (^)(NSString *_Nullable error))completion;

/// Rewrites /etc/resolv.conf from the iPhone's current DNS servers (call after network changes).
- (void)refreshNetwork;

@end

NS_ASSUME_NONNULL_END
