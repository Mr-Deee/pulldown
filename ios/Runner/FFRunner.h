#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs ffmpeg in-process through FFmpegKit (iOS apps can't start other programs).
@interface FFRunner : NSObject

/// Runs one ffmpeg command and waits for it. `arguments` leave out the program name.
/// `progress` gets 0...1 as media time passes `duration` seconds (when it's known).
/// Returns ffmpeg's exit code (0 = success); `log` gets its error output.
+ (int)run:(NSArray<NSString *> *)arguments
    duration:(double)duration
    progress:(nullable void (^)(double fraction))progress
         log:(NSString *_Nullable *_Nullable)log;

/// Stops any ffmpeg command that is running.
+ (void)cancel;

@end

NS_ASSUME_NONNULL_END
