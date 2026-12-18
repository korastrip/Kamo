#import "KamoTest.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char *name;
    const char *file;
    KamoTestFunction fn;
} KamoTestEntry;

static KamoTestEntry *gTests = NULL;
static size_t gTestCount = 0;
static size_t gTestCapacity = 0;
static size_t gCurrentFailures = 0;

void KamoTestRegister(const char *name, const char *file, KamoTestFunction fn) {
    if (gTestCount == gTestCapacity) {
        gTestCapacity = gTestCapacity ? gTestCapacity * 2 : 64;
        gTests = realloc(gTests, gTestCapacity * sizeof(KamoTestEntry));
    }
    gTests[gTestCount++] = (KamoTestEntry){ name, file, fn };
}

void KamoTestFail(const char *file, int line, NSString *message) {
    gCurrentFailures++;
    const char *base = strrchr(file, '/');
    fprintf(stderr, "    %s:%d: %s\n", base ? base + 1 : file, line, message.UTF8String);
}

NSString *KamoTestTemporaryDirectory(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *name = [NSString stringWithFormat:@"kamo-tests-%d", (int)getpid()];
        dir = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
    });
    return dir;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const char *filter = argc > 1 ? argv[1] : NULL;
        size_t passed = 0, failed = 0, skipped = 0;

        for (size_t i = 0; i < gTestCount; i++) {
            KamoTestEntry t = gTests[i];
            if (filter && !strstr(t.name, filter)) {
                skipped++;
                continue;
            }
            gCurrentFailures = 0;
            @autoreleasepool {
                @try {
                    t.fn();
                } @catch (NSException *e) {
                    KamoTestFail(t.file, 0, [NSString stringWithFormat:@"uncaught %@: %@", e.name, e.reason]);
                } @catch (id e) {
                    KamoTestFail(t.file, 0, [NSString stringWithFormat:@"uncaught exception: %@", e]);
                }
            }
            if (gCurrentFailures == 0) {
                passed++;
                printf("  \u2713 %s\n", t.name);
            } else {
                failed++;
                printf("  \u2717 %s\n", t.name);
            }
            fflush(stdout);
        }

        printf("\n%zu passed, %zu failed", passed, failed);
        if (skipped) printf(", %zu skipped", skipped);
        printf("\n");

        NSString *tmp = KamoTestTemporaryDirectory();
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
        return failed == 0 ? 0 : 1;
    }
}
