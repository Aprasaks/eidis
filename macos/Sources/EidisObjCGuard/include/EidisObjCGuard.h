#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 2026-12-12: Swift cannot catch Objective-C exceptions. When AVAudioEngine throws one
/// (e.g. "Failed to create tap due to format mismatch") inside a Swift Task, AppKit swallows it,
/// the Swift concurrency runtime is left with a dangling executor pointer, and the app dies a
/// moment later in WebKit's main-thread check (crashes 12-08, 12-09, 12-12).
/// Run the block; returns nil when it finished, or "name: reason" of the exception it caught.
NSString * _Nullable EidisCatchObjC(NS_NOESCAPE void (^block)(void));

NS_ASSUME_NONNULL_END
