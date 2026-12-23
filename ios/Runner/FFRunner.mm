#import "FFRunner.h"
#include <ffmpegkit/ffmpegkit_wrapper.h>

// Lives on the heap and is never freed: FFmpegKit may deliver a last statistics callback after
// the session ends, and a few bytes per conversion are cheaper than a use-after-free.
typedef struct {
    double durationMs;
    void *progress;  // a retained block
} RunContext;

static void onStatistics(FFmpegSessionHandle session, int64_t elapsed, int64_t time, int64_t size,
                         double bitrate, double speed, int64_t frame, double fps, double quality,
                         int64_t dup, int64_t drop, void *userData) {
    RunContext *context = (RunContext *)userData;
    if (!context || !context->progress || context->durationMs <= 0 || time < 0) return;
    void (^progress)(double) = (__bridge void (^)(double))context->progress;
    // Documented as milliseconds; some builds report a thousand times that.
    double t = (double)time;
    if (t > context->durationMs * 1.5) t /= 1000.0;
    progress(MIN(1.0, t / context->durationMs));
}

@implementation FFRunner

+ (void)initialize {
    if (self == [FFRunner class]) {
        // Errors only; the full log is large and slows conversions down.
        ffmpeg_kit_config_set_log_level(FFMPEG_KIT_LOG_LEVEL_ERROR);
    }
}

+ (int)run:(NSArray<NSString *> *)arguments
    duration:(double)duration
    progress:(void (^)(double))progress
         log:(NSString **)log {
    int count = (int)arguments.count;
    const char **argv = (const char **)calloc(count + 1, sizeof(char *));
    for (int i = 0; i < count; i++) argv[i] = strdup(arguments[i].UTF8String);

    RunContext *context = (RunContext *)calloc(1, sizeof(RunContext));
    context->durationMs = duration * 1000;
    context->progress = progress ? (__bridge_retained void *)[progress copy] : NULL;

    FFmpegSessionHandle session =
        ffmpeg_kit_create_session_from_argv_with_callbacks(count, argv, NULL, NULL, onStatistics, context);
    ffmpeg_kit_session_execute(session);
    int code = (int)ffmpeg_kit_session_get_return_code(session);
    char *output = ffmpeg_kit_session_get_output(session);
    if (log) *log = output ? @(output) : @"";
    if (output) ffmpeg_kit_free(output);
    ffmpeg_kit_handle_release(session);

    for (int i = 0; i < count; i++) free((void *)argv[i]);
    free(argv);
    return code;
}

+ (void)cancel {
    ffmpeg_kit_cancel();
}

@end
