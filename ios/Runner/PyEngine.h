#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs Python (with yt-dlp) inside the app. Calls block, so make them off the main thread.
@interface PyEngine : NSObject

/// Receives pulldown_engine's events: a job id and a JSON object. Called on Python's thread.
+ (void)setEventHandler:(void (^)(NSString *jobId, NSString *json))handler;

/// Starts the interpreter once. `paths` go first on sys.path. Returns an error message, or nil.
+ (nullable NSString *)startWithPaths:(NSArray<NSString *> *)paths;

/// Calls pulldown_engine.<function>(argument) and returns its result as text.
+ (nullable NSString *)call:(NSString *)function
                   argument:(nullable NSString *)argument
                      error:(NSString *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END
