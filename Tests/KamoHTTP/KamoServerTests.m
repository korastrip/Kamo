#import "KamoTest.h"
#import <KamoHTTP/KamoHTTP.h>

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#if defined(MSG_NOSIGNAL)
#define KT_SEND_FLAGS MSG_NOSIGNAL
#else
#define KT_SEND_FLAGS 0
#endif

#pragma mark Raw socket client

@interface KTResponse : NSObject
@property (nonatomic) NSInteger status;
@property (nonatomic, copy) NSString *head;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *headers; // lowercased names
@property (nonatomic, copy) NSData *body;
@property (nonatomic, readonly) NSString *text;
@end

@implementation KTResponse
- (NSString *)text { return [[NSString alloc] initWithData:self.body encoding:NSUTF8StringEncoding]; }
@end

/// Blocking HTTP client on a raw socket: no NSURLSession (unreliable on GNUstep).
@interface KTClient : NSObject
@property (nonatomic, readonly) int fd;
- (instancetype)initWithPort:(uint16_t)port host:(NSString *)host;
- (BOOL)send:(NSString *)string;
- (BOOL)sendData:(NSData *)data;
- (nullable KTResponse *)readResponse;
- (nullable KTResponse *)readResponseToHead:(BOOL)head;
/// YES if the server closes the connection within `timeout` seconds.
- (BOOL)waitForCloseWithin:(NSTimeInterval)timeout;
- (void)close;
@end

@implementation KTClient {
    NSMutableData *_buffer;
}

- (instancetype)initWithPort:(uint16_t)port host:(NSString *)host {
    if ((self = [super init])) {
        _buffer = [NSMutableData data];
        BOOL v6 = [host containsString:@":"];
        _fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0);
        struct timeval tv = { 5, 0 };
        setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
        setsockopt(_fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
#if defined(SO_NOSIGPIPE)
        int one = 1;
        setsockopt(_fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
        int rc;
        if (v6) {
            struct sockaddr_in6 addr = { 0 };
            addr.sin6_family = AF_INET6;
            addr.sin6_port = htons(port);
            inet_pton(AF_INET6, host.UTF8String, &addr.sin6_addr);
            rc = connect(_fd, (struct sockaddr *)&addr, sizeof addr);
        } else {
            struct sockaddr_in addr = { 0 };
            addr.sin_family = AF_INET;
            addr.sin_port = htons(port);
            inet_pton(AF_INET, host.UTF8String, &addr.sin_addr);
            rc = connect(_fd, (struct sockaddr *)&addr, sizeof addr);
        }
        if (rc != 0) {
            close(_fd);
            return nil;
        }
    }
    return self;
}

- (instancetype)initWithPort:(uint16_t)port {
    return [self initWithPort:port host:@"127.0.0.1"];
}

- (void)dealloc { [self close]; }

- (void)close {
    if (_fd >= 0) { close(_fd); _fd = -1; }
}

- (BOOL)send:(NSString *)string { return [self sendData:[string dataUsingEncoding:NSUTF8StringEncoding]]; }

- (BOOL)sendData:(NSData *)data {
    const char *p = data.bytes;
    size_t left = data.length;
    while (left > 0) {
        ssize_t n = send(_fd, p, left, KT_SEND_FLAGS);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return NO;
        p += n;
        left -= (size_t)n;
    }
    return YES;
}

- (BOOL)fill {
    char buf[16384];
    ssize_t n;
    do { n = recv(_fd, buf, sizeof buf, 0); } while (n < 0 && errno == EINTR);
    if (n <= 0) return NO;
    [_buffer appendBytes:buf length:(NSUInteger)n];
    return YES;
}

- (KTResponse *)readResponse { return [self readResponseToHead:NO]; }

- (KTResponse *)readResponseToHead:(BOOL)head {
    NSData *separator = [NSData dataWithBytes:"\r\n\r\n" length:4];
    NSRange end;
    while ((end = [_buffer rangeOfData:separator options:0 range:NSMakeRange(0, _buffer.length)]).location == NSNotFound) {
        if (![self fill]) return nil;
    }
    NSString *headText = [[NSString alloc] initWithData:[_buffer subdataWithRange:NSMakeRange(0, end.location)]
                                               encoding:NSUTF8StringEncoding];
    [_buffer replaceBytesInRange:NSMakeRange(0, NSMaxRange(end)) withBytes:NULL length:0];
    NSArray *lines = [headText componentsSeparatedByString:@"\r\n"];
    KTResponse *res = [KTResponse new];
    res.head = headText;
    NSArray *statusParts = [lines[0] componentsSeparatedByString:@" "];
    res.status = statusParts.count > 1 ? [statusParts[1] integerValue] : 0;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (NSString *line in [lines subarrayWithRange:NSMakeRange(1, lines.count - 1)]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *name = [line substringToIndex:colon.location].lowercaseString;
        NSString *value = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        headers[name] = headers[name] ? [NSString stringWithFormat:@"%@\n%@", headers[name], value] : value;
    }
    res.headers = headers;
    if (res.status == 100) return res;
    NSUInteger length = head ? 0 : (NSUInteger)[headers[@"content-length"] integerValue];
    while (_buffer.length < length) {
        if (![self fill]) return nil;
    }
    res.body = [_buffer subdataWithRange:NSMakeRange(0, length)];
    [_buffer replaceBytesInRange:NSMakeRange(0, length) withBytes:NULL length:0];
    return res;
}

- (BOOL)waitForCloseWithin:(NSTimeInterval)timeout {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while ([limit timeIntervalSinceNow] > 0) {
        struct pollfd pfd = { .fd = _fd, .events = POLLIN };
        int ready = poll(&pfd, 1, (int)([limit timeIntervalSinceNow] * 1000) + 1);
        if (ready <= 0) continue;
        char buf[4096];
        ssize_t n = recv(_fd, buf, sizeof buf, 0);
        if (n == 0) return YES;
        if (n < 0 && errno != EINTR && errno != EAGAIN) return YES; // reset counts as closed
    }
    return NO;
}

@end

#pragma mark Test server

static KamoServer *StartServer(KamoServerHandler handler, void (^configure)(KamoServer *)) {
    KamoServer *server = [[KamoServer alloc] initWithHandler:handler];
    if (configure) configure(server);
    NSError *error = nil;
    if (![server startOnHost:@"127.0.0.1" port:0 error:&error]) {
        KTFail(@"server did not start: %@", error);
        return nil;
    }
    return server;
}

static KamoServerHandler EchoHandler(void) {
    return ^(KamoRequest *req, KamoResponse *res) {
        if ([req.path isEqualToString:@"/boom"]) {
            [NSException raise:NSInternalInconsistencyException format:@"boom"];
        }
        if ([req.path isEqualToString:@"/close"]) [res header:@"Connection" value:@"close"];
        [res json:@{ @"method": req.method, @"path": req.path, @"query": req.query,
                     @"body": [[NSString alloc] initWithData:req.body encoding:NSUTF8StringEncoding] ?: @"",
                     @"ip": req.ip ?: @"", @"version": req.httpVersion }];
    };
}

static NSDictionary *JSONOf(KTResponse *res) {
    return [NSJSONSerialization JSONObjectWithData:res.body options:0 error:NULL];
}

#pragma mark Tests

KAMO_TEST(ServerStartsOnRandomPortAndAnswers) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTAssertTrue(server.isRunning);
    KTAssertTrue(server.port > 0);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    KTAssertNotNil(client);
    [client send:@"GET /hello?x=1 HTTP/1.1\r\nHost: test\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 200);
    KTAssertEqualObjects(JSONOf(res)[@"path"], @"/hello");
    KTAssertEqualObjects(JSONOf(res)[@"query"][@"x"], @"1");
    KTAssertEqualObjects(JSONOf(res)[@"ip"], @"127.0.0.1");
    KTAssertEqualObjects(res.headers[@"connection"], @"keep-alive");
    KTAssertEqualObjects(res.headers[@"content-type"], @"application/json; charset=utf-8");
    KTAssertNotNil(res.headers[@"date"]);
    [server stop];
    KTAssertFalse(server.isRunning);
}

KAMO_TEST(ServerKeepsConnectionsAlive) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    for (int i = 0; i < 5; i++) {
        [client send:[NSString stringWithFormat:@"GET /n/%d HTTP/1.1\r\nHost: t\r\n\r\n", i]];
        KTResponse *res = [client readResponse];
        KTAssertEqualObjects(JSONOf(res)[@"path"], ([NSString stringWithFormat:@"/n/%d", i]));
    }
    [server stop];
}

KAMO_TEST(ServerAnswersPipelinedRequestsInOrder) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET /a HTTP/1.1\r\n\r\nPOST /b HTTP/1.1\r\nContent-Length: 2\r\n\r\nhiGET /c HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects(JSONOf([client readResponse])[@"path"], @"/a");
    KTResponse *b = [client readResponse];
    KTAssertEqualObjects(JSONOf(b)[@"body"], @"hi");
    KTAssertEqualObjects(JSONOf([client readResponse])[@"path"], @"/c");
    [server stop];
}

KAMO_TEST(ServerHonoursConnectionClose) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET / HTTP/1.1\r\nConnection: close\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 200);
    KTAssertEqualObjects(res.headers[@"connection"], @"close");
    KTAssertTrue([client waitForCloseWithin:3]);

    KTClient *byHandler = [[KTClient alloc] initWithPort:server.port];
    [byHandler send:@"GET /close HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects([byHandler readResponse].headers[@"connection"], @"close");
    KTAssertTrue([byHandler waitForCloseWithin:3]);
    [server stop];
}

KAMO_TEST(ServerSupportsHTTP10) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET /old HTTP/1.0\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqualObjects(JSONOf(res)[@"version"], @"HTTP/1.0");
    KTAssertEqualObjects(res.headers[@"connection"], @"close");
    KTAssertTrue([client waitForCloseWithin:3]);

    KTClient *ka = [[KTClient alloc] initWithPort:server.port];
    [ka send:@"GET /1 HTTP/1.0\r\nConnection: keep-alive\r\n\r\n"];
    KTAssertEqualObjects([ka readResponse].headers[@"connection"], @"keep-alive");
    [ka send:@"GET /2 HTTP/1.0\r\nConnection: keep-alive\r\n\r\n"];
    KTAssertEqualObjects(JSONOf([ka readResponse])[@"path"], @"/2");
    [server stop];
}

KAMO_TEST(ServerAnswersWhenClientHalfCloses) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET /half HTTP/1.1\r\n\r\n"];
    shutdown(client.fd, SHUT_WR);
    KTResponse *res = [client readResponse];
    KTAssertEqualObjects(JSONOf(res)[@"path"], @"/half");
    KTAssertTrue([client waitForCloseWithin:3]);
    [server stop];
}

KAMO_TEST(ServerAnswersPipelinedRequestsAfterHalfClose) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET /a HTTP/1.1\r\n\r\nGET /b HTTP/1.1\r\n\r\nGET /c HTTP/1.1\r\n\r\n"];
    shutdown(client.fd, SHUT_WR);
    KTAssertEqualObjects(JSONOf([client readResponse])[@"path"], @"/a");
    KTAssertEqualObjects(JSONOf([client readResponse])[@"path"], @"/b");
    KTAssertEqualObjects(JSONOf([client readResponse])[@"path"], @"/c");
    KTAssertTrue([client waitForCloseWithin:3]);
    [server stop];
}

KAMO_TEST(ServerIgnoresBlankLinesBetweenRequests) {
    KamoServer *server = StartServer(EchoHandler(), ^(KamoServer *s) {
        s.keepAliveTimeout = 0.3;
        s.readTimeout = 1;
    });
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"POST / HTTP/1.1\r\nContent-Length: 2\r\n\r\nhi\r\n"];
    KTAssertEqualObjects(JSONOf([client readResponse])[@"body"], @"hi");
    // Idle again: the keep-alive timeout closes it, no unsolicited 408.
    KTAssertNil([client readResponse]);

    KTClient *second = [[KTClient alloc] initWithPort:server.port];
    [second send:@"\r\n\r\nGET /after HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects(JSONOf([second readResponse])[@"path"], @"/after");
    [server stop];
}

KAMO_TEST(ServerAcceptsChunkedUploads) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"POST /up HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nKamo\r\n"];
    usleep(50 * 1000);
    [client send:@"6\r\n rocks\r\n0\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 200);
    KTAssertEqualObjects(JSONOf(res)[@"body"], @"Kamo rocks");
    [server stop];
}

KAMO_TEST(ServerHandlesLargeBodies) {
    KamoServer *server = StartServer(^(KamoRequest *req, KamoResponse *res) {
        [res send:req.body];
    }, nil);
    NSMutableData *payload = [NSMutableData dataWithLength:3 * 1024 * 1024];
    unsigned char *bytes = payload.mutableBytes;
    for (NSUInteger i = 0; i < payload.length; i++) bytes[i] = (unsigned char)(i * 31);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    __block BOOL sent = NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        sent = [client send:[NSString stringWithFormat:@"PUT /big HTTP/1.1\r\nContent-Length: %lu\r\n\r\n", (unsigned long)payload.length]] &&
               [client sendData:payload];
        dispatch_semaphore_signal(done);
    });
    KTResponse *res = [client readResponse];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    KTAssertTrue(sent);
    KTAssertEqual(res.status, 200);
    KTAssertEqualObjects(res.body, payload);
    [server stop];
}

KAMO_TEST(ServerRejectsOversizedBodiesWith413) {
    KamoServer *server = StartServer(EchoHandler(), ^(KamoServer *s) { s.maxBodySize = 1024; });
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"POST / HTTP/1.1\r\nContent-Length: 5000\r\n\r\n"];
    [client sendData:[NSMutableData dataWithLength:2000]];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 413);
    KTAssertEqualObjects(res.headers[@"connection"], @"close");
    KTAssertTrue([client waitForCloseWithin:5]);

    KTClient *chunked = [[KTClient alloc] initWithPort:server.port];
    [chunked send:@"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n800\r\n"];
    KTAssertEqual([chunked readResponse].status, 413);
    [server stop];
}

KAMO_TEST(ServerRejectsHugeHeadersWith431) {
    KamoServer *server = StartServer(EchoHandler(), ^(KamoServer *s) { s.maxHeaderSize = 1024; });
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    NSString *big = [@"" stringByPaddingToLength:4000 withString:@"x" startingAtIndex:0];
    [client send:[NSString stringWithFormat:@"GET / HTTP/1.1\r\nX-Big: %@\r\n\r\n", big]];
    KTAssertEqual([client readResponse].status, 431);
    [server stop];
}

KAMO_TEST(ServerRejectsMalformedRequestsWith400) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    // The last one looks like a TLS ClientHello hitting the plain HTTP port.
    static const unsigned char tls[] = { 0x16, 0x03, 0x01, 0x02, 0x00, 0x01, 0x00, 0x01, 0xfc, 0x03, 0x03, '\r', '\n', '\r', '\n' };
    NSArray<NSData *> *inputs = @[ [@"NONSENSE\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding],
                                   [@"GET / HTTP/1.1\r\nContent-Length: x\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding],
                                   [NSData dataWithBytes:tls length:sizeof tls] ];
    for (NSData *raw in inputs) {
        KTClient *client = [[KTClient alloc] initWithPort:server.port];
        [client sendData:raw];
        KTResponse *res = [client readResponse];
        KTAssertEqual(res.status, 400);
        KTAssertTrue([client waitForCloseWithin:3]);
    }
    KTClient *v2 = [[KTClient alloc] initWithPort:server.port];
    [v2 send:@"GET / HTTP/2.0\r\n\r\n"];
    KTAssertEqual([v2 readResponse].status, 505);
    [server stop];
}

KAMO_TEST(ServerHeadHasLengthButNoBody) {
    KamoServer *server = StartServer(^(KamoRequest *req, KamoResponse *res) {
        [res text:@"twelve bytes"];
    }, nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"HEAD / HTTP/1.1\r\n\r\n"];
    KTResponse *head = [client readResponseToHead:YES];
    KTAssertEqual(head.status, 200);
    KTAssertEqualObjects(head.headers[@"content-length"], @"12");
    // The next response on the same connection must parse cleanly: no stray body bytes.
    [client send:@"GET / HTTP/1.1\r\n\r\n"];
    KTResponse *get = [client readResponse];
    KTAssertEqualObjects(get.text, @"twelve bytes");
    [server stop];
}

KAMO_TEST(ServerStreamsFiles) {
    NSString *path = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"streamed.css"];
    NSMutableData *content = [NSMutableData data];
    for (int i = 0; i < 20000; i++) [content appendData:[[NSString stringWithFormat:@".c%d{}\n", i] dataUsingEncoding:NSUTF8StringEncoding]];
    [content writeToFile:path atomically:YES];
    KamoServer *server = StartServer(^(KamoRequest *req, KamoResponse *res) {
        if ([req.path isEqualToString:@"/download"]) [res download:path filename:@"x.css"];
        else if ([req.path isEqualToString:@"/vanished"]) { res.filePath = @"/no/such/file"; }
        else [res file:path];
    }, nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET / HTTP/1.1\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqualObjects(res.headers[@"content-type"], @"text/css; charset=utf-8");
    KTAssertEqual(res.body.length, content.length);
    KTAssertEqualObjects(res.body, content);
    [client send:@"HEAD / HTTP/1.1\r\n\r\n"];
    KTResponse *head = [client readResponseToHead:YES];
    KTAssertEqual([head.headers[@"content-length"] integerValue], content.length);
    [client send:@"GET /download HTTP/1.1\r\n\r\n"];
    KTAssertContains([client readResponse].headers[@"content-disposition"], @"attachment");
    [client send:@"GET /vanished HTTP/1.1\r\n\r\n"];
    KTAssertEqual([client readResponse].status, 404);
    [server stop];
}

KAMO_TEST(ServerTurnsHandlerExceptionsInto500) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET /boom HTTP/1.1\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 500);
    // The connection and the server survive.
    [client send:@"GET /after HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects(JSONOf([client readResponse])[@"path"], @"/after");
    [server stop];
}

KAMO_TEST(ServerSendsContinueForExpect) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"POST /e HTTP/1.1\r\nExpect: 100-continue\r\nContent-Length: 5\r\n\r\n"];
    KTResponse *interim = [client readResponse];
    KTAssertEqual(interim.status, 100);
    [client send:@"hello"];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 200);
    KTAssertEqualObjects(JSONOf(res)[@"body"], @"hello");

    // Too large: 413 straight away, no 100 Continue.
    KamoServer *small = StartServer(EchoHandler(), ^(KamoServer *s) { s.maxBodySize = 4; });
    KTClient *rejected = [[KTClient alloc] initWithPort:small.port];
    [rejected send:@"POST /e HTTP/1.1\r\nExpect: 100-continue\r\nContent-Length: 5\r\n\r\n"];
    KTAssertEqual([rejected readResponse].status, 413);
    [small stop];
    [server stop];
}

KAMO_TEST(ServerClosesIdleConnectionsAfterKeepAliveTimeout) {
    KamoServer *server = StartServer(EchoHandler(), ^(KamoServer *s) { s.keepAliveTimeout = 0.3; });
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET / HTTP/1.1\r\n\r\n"];
    KTAssertEqual([client readResponse].status, 200);
    KTAssertTrue([client waitForCloseWithin:3]);
    [server stop];
}

KAMO_TEST(ServerTimesOutSlowRequestsWith408) {
    KamoServer *server = StartServer(EchoHandler(), ^(KamoServer *s) { s.readTimeout = 0.3; });
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET / HTTP/1.1\r\nHost: slow"];
    KTResponse *res = [client readResponse];
    KTAssertEqual(res.status, 408);
    [server stop];
}

KAMO_TEST(ServerHandlesConcurrentClients) {
    __block int32_t active = 0, maxActive = 0;
    NSLock *lock = [NSLock new];
    KamoServer *server = StartServer(^(KamoRequest *req, KamoResponse *res) {
        [lock lock]; active++; if (active > maxActive) maxActive = active; [lock unlock];
        usleep(50 * 1000);
        [lock lock]; active--; [lock unlock];
        [res text:req.path];
    }, nil);
    uint16_t port = server.port;
    const int clients = 16;
    __block int ok = 0;
    NSLock *okLock = [NSLock new];
    dispatch_group_t group = dispatch_group_create();
    for (int i = 0; i < clients; i++) {
        dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{
            KTClient *client = [[KTClient alloc] initWithPort:port];
            for (int j = 0; j < 3; j++) {
                NSString *path = [NSString stringWithFormat:@"/c%d/%d", i, j];
                [client send:[NSString stringWithFormat:@"GET %@ HTTP/1.1\r\n\r\n", path]];
                KTResponse *res = [client readResponse];
                if ([res.text isEqualToString:path]) { [okLock lock]; ok++; [okLock unlock]; }
            }
        });
    }
    dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    KTAssertEqual(ok, clients * 3);
    KTAssertTrue(maxActive > 1);
    [server stop];
}

KAMO_TEST(ServerStopClosesListener) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    uint16_t port = server.port;
    KTClient *idle = [[KTClient alloc] initWithPort:port];
    [idle send:@"GET / HTTP/1.1\r\n\r\n"];
    KTAssertEqual([idle readResponse].status, 200);
    [server stop];
    KTAssertFalse(server.isRunning);
    KTAssertNil([[KTClient alloc] initWithPort:port]);
    KTAssertTrue([idle waitForCloseWithin:3]);
    [server stop]; // idempotent

    // The same port can be bound again right away (SO_REUSEADDR).
    KamoServer *again = [[KamoServer alloc] initWithHandler:EchoHandler()];
    NSError *error = nil;
    KTAssertTrue([again startOnHost:@"127.0.0.1" port:port error:&error]);
    KTAssertEqual(again.port, port);
    KTAssertFalse([again startOnHost:@"127.0.0.1" port:0 error:&error]);
    [again stop];
}

KAMO_TEST(ServerReportsBindErrors) {
    KamoServer *first = StartServer(EchoHandler(), nil);
    KamoServer *second = [[KamoServer alloc] initWithHandler:EchoHandler()];
    NSError *error = nil;
    KTAssertFalse([second startOnHost:@"127.0.0.1" port:first.port error:&error]);
    KTAssertNotNil(error);
    KTAssertFalse([second startOnHost:@"not a host name" port:0 error:&error]);
    [first stop];
}

KAMO_TEST(ServerListensOnIPv6Wildcard) {
    KamoServer *server = [[KamoServer alloc] initWithHandler:EchoHandler()];
    NSError *error = nil;
    if (![server startOnHost:@"::" port:0 error:&error]) {
        printf("    (skipped: no IPv6 here: %s)\n", error.localizedDescription.UTF8String);
        return;
    }
    KTClient *v4 = [[KTClient alloc] initWithPort:server.port];
    KTAssertNotNil(v4);
    [v4 send:@"GET /v4 HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects(JSONOf([v4 readResponse])[@"ip"], @"127.0.0.1");
    KTClient *v6 = [[KTClient alloc] initWithPort:server.port host:@"::1"];
    if (v6) {
        [v6 send:@"GET /v6 HTTP/1.1\r\n\r\n"];
        KTAssertEqualObjects(JSONOf([v6 readResponse])[@"ip"], @"::1");
    }
    [server stop];
}

KAMO_TEST(ServerSurvivesClientsThatVanish) {
    KamoServer *server = StartServer(^(KamoRequest *req, KamoResponse *res) {
        usleep(100 * 1000);
        [res send:[NSMutableData dataWithLength:4 * 1024 * 1024]];
    }, nil);
    for (int i = 0; i < 3; i++) {
        KTClient *client = [[KTClient alloc] initWithPort:server.port];
        [client send:@"GET / HTTP/1.1\r\n\r\n"];
        struct linger lg = { 1, 0 };
        setsockopt(client.fd, SOL_SOCKET, SO_LINGER, &lg, sizeof lg); // RST on close
        [client close];
    }
    usleep(500 * 1000);
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET / HTTP/1.1\r\n\r\n"];
    KTAssertEqual([client readResponse].body.length, 4 * 1024 * 1024);
    [server stop];
}

KAMO_TEST(ServerIdleConnectionsDoNotBlockNewClients) {
    KamoServer *server = StartServer(EchoHandler(), nil);
    NSMutableArray *idle = [NSMutableArray array];
    for (int i = 0; i < 60; i++) {
        KTClient *client = [[KTClient alloc] initWithPort:server.port];
        if (i % 2 == 0) [client send:@"GET /partial HTTP/1.1\r\n"]; // started, never finished
        if (client) [idle addObject:client];
    }
    NSDate *start = [NSDate date];
    KTClient *fresh = [[KTClient alloc] initWithPort:server.port];
    [fresh send:@"GET /fresh HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects(JSONOf([fresh readResponse])[@"path"], @"/fresh");
    KTAssertTrue(-[start timeIntervalSinceNow] < 1.0);
    [server stop];
}

KAMO_TEST(ServerSendsPoweredByByDefault) {
    KamoServer *server = StartServer(^(KamoRequest *req, KamoResponse *res) {
        if ([req.path isEqualToString:@"/own"]) [res header:@"x-powered-by" value:@"Mine"];
        if ([req.path isEqualToString:@"/boom"]) [NSException raise:NSInternalInconsistencyException format:@"boom"];
        [res text:@"ok"];
    }, nil);
    KTAssertEqualObjects(server.poweredBy, @"Kamo");
    KTClient *client = [[KTClient alloc] initWithPort:server.port];
    [client send:@"GET / HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects([client readResponse].headers[@"x-powered-by"], @"Kamo");
    [client send:@"HEAD / HTTP/1.1\r\n\r\n"];
    KTAssertEqualObjects([client readResponseToHead:YES].headers[@"x-powered-by"], @"Kamo");
    [client send:@"GET /own HTTP/1.1\r\n\r\n"];
    KTResponse *own = [client readResponse];
    KTAssertEqualObjects(own.headers[@"x-powered-by"], @"Mine");
    KTAssertEqual([own.head componentsSeparatedByString:@"owered-"].count, 2);
    [client send:@"GET /boom HTTP/1.1\r\n\r\n"];
    KTResponse *failed = [client readResponse];
    KTAssertEqual(failed.status, 500);
    KTAssertEqualObjects(failed.headers[@"x-powered-by"], @"Kamo");
    // Errors the server answers by itself.
    KTClient *bad = [[KTClient alloc] initWithPort:server.port];
    [bad send:@"NONSENSE\r\n\r\n"];
    KTResponse *rejected = [bad readResponse];
    KTAssertEqual(rejected.status, 400);
    KTAssertEqualObjects(rejected.headers[@"x-powered-by"], @"Kamo");
    [server stop];
}

KAMO_TEST(ServerPoweredByCanBeChangedOrDisabled) {
    KamoServer *custom = StartServer(^(KamoRequest *req, KamoResponse *res) { [res text:@"ok"]; },
                                     ^(KamoServer *s) { s.poweredBy = @"Acme\r\nX: y"; });
    KTClient *client = [[KTClient alloc] initWithPort:custom.port];
    [client send:@"GET / HTTP/1.1\r\n\r\n"];
    KTResponse *res = [client readResponse];
    KTAssertEqualObjects(res.headers[@"x-powered-by"], @"AcmeX: y");
    KTAssertNil(res.headers[@"x"]);
    [custom stop];

    for (NSString *value in @[ @"", [NSNull null] ]) {
        KamoServer *off = StartServer(^(KamoRequest *req, KamoResponse *res) { [res text:@"ok"]; },
                                      ^(KamoServer *s) { s.poweredBy = value == (id)[NSNull null] ? nil : value; });
        KTClient *c = [[KTClient alloc] initWithPort:off.port];
        [c send:@"GET / HTTP/1.1\r\n\r\n"];
        KTResponse *r = [c readResponse];
        KTAssertEqual(r.status, 200);
        KTAssertNil(r.headers[@"x-powered-by"]);
        [off stop];
    }
}
