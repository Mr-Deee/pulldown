#import "PyEngine.h"
#import "FFRunner.h"
#include <Python/Python.h>

static void (^eventHandler)(NSString *, NSString *);
static BOOL started;
static NSString *startError;

// _pulldown.event(job_id, json): how pulldown_engine.py reports progress.
static PyObject *pulldown_event(PyObject *self, PyObject *args) {
    const char *jobId, *json;
    if (!PyArg_ParseTuple(args, "ss", &jobId, &json)) return NULL;
    void (^handler)(NSString *, NSString *) = eventHandler;
    if (handler) handler(@(jobId), @(json));
    Py_RETURN_NONE;
}

// _pulldown.ffmpeg(job_id, [arguments], duration_seconds) -> (exit_code, log)
// Runs ffmpeg without holding the interpreter, so cancel() and progress keep working.
static PyObject *pulldown_ffmpeg(PyObject *self, PyObject *args) {
    const char *jobId;
    PyObject *list;
    double duration;
    if (!PyArg_ParseTuple(args, "sO!d", &jobId, &PyList_Type, &list, &duration)) return NULL;
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    for (Py_ssize_t i = 0; i < PyList_Size(list); i++) {
        const char *text = PyUnicode_AsUTF8(PyList_GetItem(list, i));
        if (!text) return NULL;
        [arguments addObject:@(text)];
    }
    NSString *job = @(jobId);
    void (^handler)(NSString *, NSString *) = eventHandler;
    __block int code = 0;
    __block NSString *log = nil;
    Py_BEGIN_ALLOW_THREADS
    code = [FFRunner run:arguments
                duration:duration
                progress:^(double fraction) {
                    if (handler) handler(job, [NSString stringWithFormat:@"{\"type\":\"convert\",\"fraction\":%.4f}", fraction]);
                }
                     log:&log];
    Py_END_ALLOW_THREADS
    return Py_BuildValue("(is)", code, (log ?: @"").UTF8String);
}

// _pulldown.ffmpeg_cancel(): stops a running ffmpeg.
static PyObject *pulldown_ffmpeg_cancel(PyObject *self, PyObject *args) {
    [FFRunner cancel];
    Py_RETURN_NONE;
}

static PyMethodDef pulldownMethods[] = {
    {"event", pulldown_event, METH_VARARGS, NULL},
    {"ffmpeg", pulldown_ffmpeg, METH_VARARGS, NULL},
    {"ffmpeg_cancel", pulldown_ffmpeg_cancel, METH_NOARGS, NULL},
    {NULL, NULL, 0, NULL},
};

static struct PyModuleDef pulldownModule = {PyModuleDef_HEAD_INIT, "_pulldown", NULL, -1, pulldownMethods};

static PyObject *PyInit_pulldown(void) { return PyModule_Create(&pulldownModule); }

static NSString *currentException(void) {
    PyObject *exc = PyErr_GetRaisedException();
    if (!exc) return @"Unknown Python error";
    PyObject *text = PyObject_Str(exc);
    NSString *message = text ? @(PyUnicode_AsUTF8(text) ?: "Python error") : @"Python error";
    Py_XDECREF(text);
    Py_DECREF(exc);
    return message;
}

@implementation PyEngine

+ (void)setEventHandler:(void (^)(NSString *, NSString *))handler {
    eventHandler = [handler copy];
}

+ (NSString *)startWithPaths:(NSArray<NSString *> *)paths {
    @synchronized(self) {
        if (started) return startError;
        started = YES;

        setenv("NO_COLOR", "1", 1);
        NSString *resources = [[NSBundle mainBundle] resourcePath];
        NSString *home = [resources stringByAppendingPathComponent:@"python"];

        PyImport_AppendInittab("_pulldown", PyInit_pulldown);

        PyPreConfig preconfig;
        PyPreConfig_InitPythonConfig(&preconfig);
        preconfig.utf8_mode = 1;
        PyStatus status = Py_PreInitialize(&preconfig);
        if (PyStatus_Exception(status)) return startError = @(status.err_msg ?: "Python failed to start");

        PyConfig config;
        PyConfig_InitPythonConfig(&config);
        config.use_system_logger = 1;
        config.buffered_stdio = 0;
        config.write_bytecode = 0;  // The app bundle is read-only.
        config.install_signal_handlers = 0;
        config.parse_argv = 0;

        wchar_t *wide = Py_DecodeLocale(home.UTF8String, NULL);
        status = PyConfig_SetString(&config, &config.home, wide);
        PyMem_RawFree(wide);
        if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
        PyConfig_Clear(&config);
        if (PyStatus_Exception(status)) return startError = @(status.err_msg ?: "Python failed to start");

        // Python works out its own search path while starting and drops anything added to the
        // config beforehand, so our folders go on sys.path now that it's running.
        PyObject *sysPath = PySys_GetObject("path");  // borrowed
        for (NSInteger i = (NSInteger)paths.count - 1; i >= 0 && sysPath; i--) {
            PyObject *item = PyUnicode_FromString(paths[i].UTF8String);
            if (item) PyList_Insert(sysPath, 0, item);
            Py_XDECREF(item);
        }
        if (!sysPath) {
            PyEval_SaveThread();
            return startError = @"Python started without sys.path";
        }

        // Let other threads take the interpreter; every call below takes it back.
        PyEval_SaveThread();
        return nil;
    }
}

+ (NSString *)call:(NSString *)function argument:(NSString *)argument error:(NSString **)error {
    if (!started || startError) {
        if (error) *error = startError ?: @"Python isn't running";
        return nil;
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    NSString *answer = nil;
    NSString *failure = nil;
    PyObject *module = PyImport_ImportModule("pulldown_engine");
    PyObject *callable = module ? PyObject_GetAttrString(module, function.UTF8String) : NULL;
    PyObject *result = NULL;
    if (callable) {
        result = argument ? PyObject_CallFunction(callable, "s", argument.UTF8String)
                          : PyObject_CallNoArgs(callable);
    }
    if (result) {
        PyObject *text = PyObject_Str(result);
        const char *utf8 = text ? PyUnicode_AsUTF8(text) : NULL;
        if (utf8) answer = @(utf8);
        else failure = currentException();
        Py_XDECREF(text);
    } else {
        failure = currentException();
    }
    Py_XDECREF(result);
    Py_XDECREF(callable);
    Py_XDECREF(module);
    PyGILState_Release(gil);
    if (failure && error) *error = failure;
    return answer;
}

@end
