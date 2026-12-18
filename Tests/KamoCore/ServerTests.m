#import "KamoTest.h"
#import <KamoCore/KamoCore.h>

#include <arpa/inet.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

/// Sends a raw HTTP request to 127.0.0.1:port and returns everything read until EOF.
static NSString *RawHTTP(uint16_t port, NSString *request) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    struct timeval timeout = {5, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0) {
        close(fd);
        return nil;
    }
    NSData *data = [request dataUsingEncoding:NSUTF8StringEncoding];
    const char *bytes = data.bytes;
    size_t sent = 0;
    while (sent < data.length) {
        ssize_t n = write(fd, bytes + sent, data.length - sent);
        if (n <= 0) break;
        sent += (size_t)n;
    }
    NSMutableData *received = [NSMutableData data];
    char buffer[4096];
    ssize_t n;
    while ((n = read(fd, buffer, sizeof buffer)) > 0) [received appendBytes:buffer length:(NSUInteger)n];
    close(fd);
    return [[NSString alloc] initWithData:received encoding:NSUTF8StringEncoding];
}

KAMO_TEST(ServerEndToEnd) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[KamoMethodSpoofingMiddleware new]];
    [app.router get:@"/hello/:name" handler:^id(KamoContext *ctx) {
        return @{@"hello": [ctx param:@"name"]};
    }];
    [app.router delete:@"/posts/:id" handler:^id(KamoContext *ctx) {
        return [NSString stringWithFormat:@"deleted %@", [ctx param:@"id"]];
    }];

    NSError *error = nil;
    KTAssertTrue([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
    if (error) KTFail(@"listen failed: %@", error);
    uint16_t port = app.server.port;
    KTAssertTrue(port != 0);

    NSString *response = RawHTTP(port, @"GET /hello/kamo HTTP/1.1\r\nHost: localhost\r\nAccept: application/json\r\nConnection: close\r\n\r\n");
    KTAssertContains(response, @"HTTP/1.1 200");
    KTAssertContains(response, @"application/json");
    KTAssertContains(response, @"kamo");

    response = RawHTTP(port, @"GET /missing HTTP/1.1\r\nHost: localhost\r\nAccept: application/json\r\nConnection: close\r\n\r\n");
    KTAssertContains(response, @"HTTP/1.1 404");

    NSString *form = @"_method=DELETE";
    response = RawHTTP(port, [NSString stringWithFormat:@"POST /posts/9 HTTP/1.1\r\nHost: localhost\r\n"
                                                          "Content-Type: application/x-www-form-urlencoded\r\n"
                                                          "Content-Length: %lu\r\nConnection: close\r\n\r\n%@",
                                                          (unsigned long)form.length, form]);
    KTAssertContains(response, @"HTTP/1.1 200");
    KTAssertContains(response, @"deleted 9");

    [app stop];
}

KAMO_TEST(ServeBlocksUntilStopped) {
    KamoApplication *app = [KamoApplication new];
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"up"; }];
    KamoLogLevel previous = [KamoLogger sharedLogger].level;
    [KamoLogger sharedLogger].level = KamoLogLevelWarn;

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block int exitCode = -1;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        exitCode = [app runWithArguments:@[ @"./app", @"serve", @"--host", @"127.0.0.1", @"--port=0" ]];
        dispatch_semaphore_signal(done);
    });

    // Wait for the server to come up.
    for (int i = 0; i < 200 && !app.server.running; i++) usleep(10000);
    KTAssertTrue(app.server.running);
    if (app.server.running) {
        NSString *response = RawHTTP(app.server.port, @"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        KTAssertContains(response, @"up");
    }

    [app stop];
    long timedOut = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    KTAssertEqual(timedOut, 0);
    KTAssertEqual(exitCode, 0);
    [KamoLogger sharedLogger].level = previous;
}

KAMO_TEST(AppPoweredByReachesTheServer) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    KTAssertEqualObjects(app.poweredBy, @"Kamo");
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"up"; }];
    NSError *error = nil;
    KTAssertTrue([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
    NSString *response = RawHTTP(app.server.port, @"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
    KTAssertContains(response, @"\r\nX-Powered-By: Kamo\r\n");
    response = RawHTTP(app.server.port, @"GET /missing HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
    KTAssertContains(response, @"HTTP/1.1 404");
    KTAssertContains(response, @"\r\nX-Powered-By: Kamo\r\n");
    [app stop];

    KamoApplication *quiet = [KamoApplication new];
    quiet.poweredBy = nil;
    [quiet.router get:@"/" handler:^id(KamoContext *ctx) { return @"up"; }];
    KTAssertTrue([quiet listenOnHost:@"127.0.0.1" port:0 error:&error]);
    response = RawHTTP(quiet.server.port, @"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
    KTAssertContains(response, @"up");
    KTAssertFalse([response.lowercaseString containsString:@"x-powered-by"]);
    [quiet stop];
}
