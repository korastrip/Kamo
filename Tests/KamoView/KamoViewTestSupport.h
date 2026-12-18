#import <KamoView/KamoView.h>
#import "KamoTest.h"

// Renders an inline template; fails the test (and returns nil) on error.
#define KVRender(engine, source, data) ({                                        \
        NSError *_kv_error = nil;                                               \
        NSString *_kv_out = [(engine) renderString:(source) withData:(data) error:&_kv_error]; \
        if (!_kv_out) KTFail(@"render failed: %@", _kv_error.localizedDescription); \
        _kv_out;                                                                \
    })

// Renders an inline template that must fail; returns the error.
#define KVRenderError(engine, source, data) ({                                   \
        NSError *_kv_error = nil;                                               \
        NSString *_kv_out = [(engine) renderString:(source) withData:(data) error:&_kv_error]; \
        if (_kv_out) KTFail(@"expected an error, got: %@", _kv_out);           \
        _kv_error;                                                              \
    })

// Renders a view file; fails the test (and returns nil) on error.
#define KVRenderView(engine, name, data) ({                                      \
        NSError *_kv_error = nil;                                               \
        NSString *_kv_out = [(engine) renderView:(name) withData:(data) error:&_kv_error]; \
        if (!_kv_out) KTFail(@"render failed: %@", _kv_error.localizedDescription); \
        _kv_out;                                                                \
    })

/// A fresh, empty views directory inside the test temporary directory.
NSString *KVMakeViewsDirectory(void);

/// Writes `files` (name without extension -> source) under `directory`.
void KVWriteViews(NSString *directory, NSDictionary<NSString *, NSString *> *files);

/// An engine on a fresh directory containing `files`.
KamoViewEngine *KVEngineWithViews(NSDictionary<NSString *, NSString *> *files);
