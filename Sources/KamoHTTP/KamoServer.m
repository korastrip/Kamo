#import "KamoServer.h"
#import "KamoHTTPParser.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#if defined(MSG_NOSIGNAL)
static const int KamoSendFlags = MSG_NOSIGNAL;
#else
static const int KamoSendFlags = 0; // SO_NOSIGPIPE is set on the socket instead.
#endif

enum { KamoReadChunk = 64 * 1024 };
static const size_t KamoMaxReadPerEvent = 1024 * 1024;
static const NSTimeInterval KamoLingerTimeout = 2;

// One read buffer per thread, reused by every connection that thread serves:
// a 64 KiB malloc per read event takes the allocator's large-block lock.
// Heap, not stack: GCD worker threads have small stacks and the handler runs
// below the reading frame.
static pthread_key_t KamoReadBufferKey;

static void KamoCreateReadBufferKey(void) {
    pthread_key_create(&KamoReadBufferKey, free);
}

static char *KamoThreadReadBuffer(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, KamoCreateReadBufferKey);
    char *buffer = pthread_getspecific(KamoReadBufferKey);
    if (buffer == NULL) {
        buffer = malloc(KamoReadChunk);
        if (buffer && pthread_setspecific(KamoReadBufferKey, buffer) != 0) {
            free(buffer);
            buffer = NULL;
        }
    }
    return buffer;
}

static double KamoMonotonicNow(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

// Writes everything or fails. The socket is non-blocking, so wait with poll()
// when the send buffer is full; give up after `timeout` seconds of no progress.
static BOOL KamoWriteAll(int fd, const void *buffer, size_t length, NSTimeInterval timeout) {
    const char *p = buffer;
    while (length > 0) {
        ssize_t n = send(fd, p, length, KamoSendFlags);
        if (n > 0) {
            p += n;
            length -= (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            struct pollfd pfd = { .fd = fd, .events = POLLOUT };
            int ready;
            do {
                ready = poll(&pfd, 1, (int)(timeout * 1000));
            } while (ready < 0 && errno == EINTR);
            if (ready <= 0) return NO;
            if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) return NO;
            continue;
        }
        return NO;
    }
    return YES;
}

static void KamoConfigureClientSocket(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
#if defined(SO_NOSIGPIPE)
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
}

static NSString *KamoAddressString(const struct sockaddr *addr, socklen_t length) {
    char host[NI_MAXHOST];
    if (getnameinfo(addr, length, host, sizeof host, NULL, 0, NI_NUMERICHOST) != 0) return nil;
    NSString *string = [NSString stringWithUTF8String:host];
    if ([string hasPrefix:@"::ffff:"] && [string rangeOfString:@"."].location != NSNotFound) {
        string = [string substringFromIndex:7];
    }
    return string;
}

#pragma mark - KamoServerConnection

@class KamoServerConnection;

@interface KamoServer ()
@property (nonatomic, copy, readonly) KamoServerHandler handler;
- (void)connectionDidClose:(KamoServerConnection *)connection;
@end

/// One client connection. Everything runs on the connection's serial queue:
/// reading, parsing, calling the handler and writing. Connections run in
/// parallel because each serial queue targets the global concurrent queue,
/// and idle keep-alive connections hold no thread.
@interface KamoServerConnection : NSObject
- (instancetype)initWithSocket:(int)fd remoteAddress:(nullable NSString *)remoteAddress server:(KamoServer *)server;
- (void)start;
- (void)closeWhenIdle;
@end

@implementation KamoServerConnection {
    int _fd;
    NSString *_remoteAddress;
    __weak KamoServer *_server;
    KamoServerHandler _handler;
    NSTimeInterval _keepAliveTimeout;
    NSTimeInterval _readTimeout;
    NSString *_poweredBy;

    dispatch_queue_t _queue;
    dispatch_source_t _readSource;
    dispatch_source_t _timer;
    double _deadline;

    KamoHTTPParser *_parser;
    BOOL _closed;
    BOOL _eof;
    BOOL _lingering;
    BOOL _stopping;
    BOOL _inRequest;
    BOOL _sentContinue;
}

- (instancetype)initWithSocket:(int)fd remoteAddress:(NSString *)remoteAddress server:(KamoServer *)server {
    if ((self = [super init])) {
        _fd = fd;
        _remoteAddress = [remoteAddress copy];
        _server = server;
        _handler = server.handler;
        _keepAliveTimeout = server.keepAliveTimeout > 0 ? server.keepAliveTimeout : 5;
        _readTimeout = server.readTimeout > 0 ? server.readTimeout : 30;
        _poweredBy = [server.poweredBy copy];
        _parser = [KamoHTTPParser new];
        _parser.maxBodySize = server.maxBodySize;
        _parser.maxHeaderSize = server.maxHeaderSize;
        _queue = dispatch_queue_create("dev.kamo.http.connection", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)start {
    // All connection state is only touched on _queue, setup included.
    dispatch_async(_queue, ^{
        int fd = self->_fd;
        self->_readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, self->_queue);
        self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_queue);
        // These blocks keep the connection alive until both sources are cancelled.
        // Each event drains its own pool: libdispatch on Linux has none, so
        // objects autoreleased outside the handler's pool would pile up.
        dispatch_source_set_event_handler(self->_readSource, ^{
            @autoreleasepool {
                [self onReadable];
            }
        });
        dispatch_source_set_cancel_handler(self->_readSource, ^{ close(fd); });
        dispatch_source_set_event_handler(self->_timer, ^{
            @autoreleasepool {
                [self onTimer];
            }
        });
        [self armTimer:self->_keepAliveTimeout];
        dispatch_resume(self->_timer);
        dispatch_resume(self->_readSource);
    });
}

- (void)closeWhenIdle {
    dispatch_async(_queue, ^{
        self->_stopping = YES;
        if (!self->_inRequest && !self->_closed) [self closeNow];
    });
}

- (void)armTimer:(NSTimeInterval)seconds {
    _deadline = KamoMonotonicNow() + seconds;
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER, 50 * NSEC_PER_MSEC);
}

- (void)onTimer {
    if (_closed) return;
    // A timer event queued before the deadline moved is stale.
    if (KamoMonotonicNow() + 0.05 < _deadline) return;
    if (_lingering) {
        [self closeNow];
    } else if (_inRequest) {
        [self sendErrorStatus:408 message:@"Request Timeout"];
    } else {
        [self closeNow];
    }
}

- (void)onReadable {
    if (_closed) return;
    char *buffer = KamoThreadReadBuffer();
    if (buffer == NULL) { [self closeNow]; return; }
    size_t total = 0;
    while (total < KamoMaxReadPerEvent) {
        ssize_t n = read(_fd, buffer, KamoReadChunk);
        if (n > 0) {
            total += (size_t)n;
            if (!_lingering) [_parser appendBytes:buffer length:(NSUInteger)n];
            continue;
        }
        if (n == 0) { _eof = YES; break; }
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) break;
        [self closeNow];
        return;
    }
    if (_lingering) {
        if (_eof) [self closeNow];
        return;
    }
    [self processBuffer];
    if (_eof && !_closed) [self closeNow];
}

- (void)processBuffer {
    while (!_closed && !_lingering) {
        KamoHTTPParserState state = [_parser parse];
        if (state == KamoHTTPParserStateComplete) {
            KamoRequest *request = [_parser takeRequest];
            [self handleRequest:request];
            continue;
        }
        if (state == KamoHTTPParserStateError) {
            [self sendErrorStatus:_parser.errorStatusCode message:_parser.errorMessage];
            return;
        }
        if (state == KamoHTTPParserStateBody && _parser.expectsContinue && !_sentContinue) {
            _sentContinue = YES;
            static const char continueLine[] = "HTTP/1.1 100 Continue\r\n\r\n";
            if (!KamoWriteAll(_fd, continueLine, sizeof continueLine - 1, _readTimeout)) {
                [self closeNow];
                return;
            }
        }
        break;
    }
    if (_closed || _lingering) return;
    if (_parser.hasPartialRequest && !_inRequest) {
        _inRequest = YES;
        [self armTimer:_readTimeout];
    }
}

- (void)handleRequest:(KamoRequest *)request {
    _inRequest = NO;
    _sentContinue = NO;
    request.remoteAddress = _remoteAddress;
    NSString *method = request.method;
    KamoResponse *response = [KamoResponse new];
    response.request = request;

    @autoreleasepool {
        @try {
            _handler(request, response);
        } @catch (NSException *exception) {
            fprintf(stderr, "KamoServer: unhandled exception in handler: %s: %s\n",
                    exception.name.UTF8String ?: "?", exception.reason.UTF8String ?: "");
            response = [self internalErrorResponseForRequest:request];
        } @catch (id exception) {
            fprintf(stderr, "KamoServer: unhandled exception in handler\n");
            response = [self internalErrorResponseForRequest:request];
        }
    }

    NSString *connectionHeader = [response headerValue:@"Connection"];
    // After the client's EOF, requests it already pipelined are still
    // answered; the connection closes once they are drained.
    BOOL keepAlive = request.keepAlive && !_stopping && (!_eof || _parser.hasPartialRequest) &&
                     !(connectionHeader && [connectionHeader caseInsensitiveCompare:@"close"] == NSOrderedSame);
    BOOL head = [method isEqualToString:@"HEAD"];

    if (![self writeResponse:response keepAlive:keepAlive head:head]) {
        [self closeNow];
        return;
    }
    if (!keepAlive) {
        [self closeGracefully];
        return;
    }
    [self armTimer:_keepAliveTimeout];
}

- (KamoResponse *)internalErrorResponseForRequest:(KamoRequest *)request {
    KamoResponse *response = [KamoResponse new];
    response.request = request;
    response.statusCode = 500;
    [response text:@"Internal Server Error"];
    return response;
}

- (BOOL)writeResponse:(KamoResponse *)response keepAlive:(BOOL)keepAlive head:(BOOL)head {
    NSInteger status = response.statusCode;
    BOOL bodyless = (status >= 100 && status < 200) || status == 204 || status == 304;

    if (response.filePath != nil && !bodyless) {
        int file = open(response.filePath.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
        struct stat st;
        if (file >= 0 && fstat(file, &st) == 0 && S_ISREG(st.st_mode)) {
            NSData *headData = [response serializedHeadWithContentLength:(unsigned long long)st.st_size
                                                               keepAlive:keepAlive
                                                               poweredBy:_poweredBy];
            BOOL ok = KamoWriteAll(_fd, headData.bytes, headData.length, _readTimeout);
            if (ok && !head) {
                char *buffer = KamoThreadReadBuffer();
                ok = buffer != NULL;
                off_t left = st.st_size;
                while (ok && left > 0) {
                    ssize_t n = read(file, buffer, (size_t)MIN((off_t)KamoReadChunk, left));
                    if (n < 0 && errno == EINTR) continue;
                    if (n <= 0) { ok = NO; break; }
                    ok = KamoWriteAll(_fd, buffer, (size_t)n, _readTimeout);
                    left -= n;
                }
            }
            close(file);
            return ok;
        }
        if (file >= 0) close(file);
        // The file vanished between -file: and now.
        KamoRequest *request = response.request;
        response = [KamoResponse new];
        response.request = request;
        [response notFound:@"Not Found"];
        bodyless = NO;
    }

    NSData *body = bodyless ? nil : response.body;
    NSData *headData = [response serializedHeadWithContentLength:body.length keepAlive:keepAlive poweredBy:_poweredBy];
    if (head || body.length == 0) {
        return KamoWriteAll(_fd, headData.bytes, headData.length, _readTimeout);
    }
    if (body.length <= KamoReadChunk) {
        NSMutableData *packet = [headData mutableCopy];
        [packet appendData:body];
        return KamoWriteAll(_fd, packet.bytes, packet.length, _readTimeout);
    }
    return KamoWriteAll(_fd, headData.bytes, headData.length, _readTimeout) &&
           KamoWriteAll(_fd, body.bytes, body.length, _readTimeout);
}

- (void)sendErrorStatus:(NSInteger)status message:(NSString *)message {
    KamoResponse *response = [KamoResponse new];
    response.statusCode = status;
    [response text:message.length ? message : KamoHTTPReasonPhrase(status)];
    if (![self writeResponse:response keepAlive:NO head:NO]) {
        [self closeNow];
        return;
    }
    [self closeGracefully];
}

// Half-closes and drains what the client still sends for a moment, so the
// response is not destroyed by a TCP reset caused by unread input.
- (void)closeGracefully {
    if (_closed || _lingering) return;
    _lingering = YES;
    _inRequest = NO;
    shutdown(_fd, SHUT_WR);
    if (_eof) {
        [self closeNow];
        return;
    }
    [self armTimer:KamoLingerTimeout];
}

- (void)closeNow {
    if (_closed) return;
    _closed = YES;
    dispatch_source_cancel(_timer);
    dispatch_source_cancel(_readSource);
    [_server connectionDidClose:self];
}

@end

#pragma mark - KamoServer

@implementation KamoServer {
    KamoServerHandler _handler;
    NSLock *_lock;
    NSMutableSet<KamoServerConnection *> *_connections;
    dispatch_queue_t _acceptQueue;
    dispatch_source_t _listenSource;
    dispatch_semaphore_t _listenClosed;
}

- (instancetype)init {
    return [self initWithHandler:^(KamoRequest *request, KamoResponse *response) {
        [response notFound:nil];
    }];
}

- (instancetype)initWithHandler:(KamoServerHandler)handler {
    if ((self = [super init])) {
        _handler = [handler copy];
        _maxBodySize = 10 * 1024 * 1024;
        _maxHeaderSize = 64 * 1024;
        _keepAliveTimeout = 5;
        _readTimeout = 30;
        _poweredBy = @"Kamo";
        _lock = [NSLock new];
        _connections = [NSMutableSet set];
        _acceptQueue = dispatch_queue_create("dev.kamo.http.accept", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (KamoServerHandler)handler {
    return _handler;
}

static NSError *KamoPOSIXError(int code, NSString *what) {
    NSString *message = [NSString stringWithFormat:@"%@: %s", what, strerror(code)];
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

- (BOOL)startOnHost:(NSString *)host port:(uint16_t)port error:(NSError **)error {
    [_lock lock];
    BOOL running = _running;
    [_lock unlock];
    if (running) {
        if (error) *error = KamoPOSIXError(EALREADY, @"Server already running");
        return NO;
    }

    struct addrinfo hints;
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_flags = AI_PASSIVE | AI_NUMERICSERV;
    const char *node = (host.length == 0 || [host isEqualToString:@"*"]) ? NULL : host.UTF8String;
    char service[8];
    snprintf(service, sizeof service, "%u", (unsigned)port);

    struct addrinfo *results = NULL;
    int gai = getaddrinfo(node, service, &hints, &results);
    if (gai != 0) {
        if (error) {
            NSString *message = [NSString stringWithFormat:@"Cannot resolve %@: %s", host, gai_strerror(gai)];
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EADDRNOTAVAIL
                                     userInfo:@{ NSLocalizedDescriptionKey: message }];
        }
        return NO;
    }

    int fd = -1;
    int lastError = EADDRNOTAVAIL;
    for (struct addrinfo *ai = results; ai != NULL; ai = ai->ai_next) {
        fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0) { lastError = errno; continue; }
        int one = 1, zero = 0;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
        if (ai->ai_family == AF_INET6) {
            // "::" accepts IPv4 clients too.
            setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &zero, sizeof zero);
        }
        if (bind(fd, ai->ai_addr, ai->ai_addrlen) == 0 && listen(fd, 512) == 0) break;
        lastError = errno;
        close(fd);
        fd = -1;
    }
    freeaddrinfo(results);
    if (fd < 0) {
        if (error) {
            *error = KamoPOSIXError(lastError, [NSString stringWithFormat:@"Cannot listen on %@:%u", host, (unsigned)port]);
        }
        return NO;
    }

    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);

    struct sockaddr_storage bound;
    socklen_t boundLength = sizeof bound;
    uint16_t actualPort = port;
    if (getsockname(fd, (struct sockaddr *)&bound, &boundLength) == 0) {
        if (bound.ss_family == AF_INET) actualPort = ntohs(((struct sockaddr_in *)&bound)->sin_port);
        else if (bound.ss_family == AF_INET6) actualPort = ntohs(((struct sockaddr_in6 *)&bound)->sin6_port);
    }

    dispatch_semaphore_t closed = dispatch_semaphore_create(0);
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, _acceptQueue);
    __weak KamoServer *weakSelf = self;
    dispatch_source_set_event_handler(source, ^{
        @autoreleasepool {
            [weakSelf acceptConnectionsOnSocket:fd];
        }
    });
    dispatch_source_set_cancel_handler(source, ^{
        close(fd);
        dispatch_semaphore_signal(closed);
    });

    [_lock lock];
    _listenSource = source;
    _listenClosed = closed;
    _port = actualPort;
    _running = YES;
    [_lock unlock];
    dispatch_resume(source);
    return YES;
}

- (void)acceptConnectionsOnSocket:(int)listenFD {
    while (YES) {
        struct sockaddr_storage addr;
        socklen_t length = sizeof addr;
        int client = accept(listenFD, (struct sockaddr *)&addr, &length);
        if (client < 0) {
            if (errno == EINTR || errno == ECONNABORTED) continue;
            if (errno == EMFILE || errno == ENFILE || errno == ENOBUFS || errno == ENOMEM) {
                // Out of descriptors: back off instead of spinning on the
                // still-readable listening socket (this queue only accepts).
                usleep(100 * 1000);
            }
            return;
        }
        KamoConfigureClientSocket(client);
        NSString *remote = KamoAddressString((struct sockaddr *)&addr, length);
        KamoServerConnection *connection = [[KamoServerConnection alloc] initWithSocket:client
                                                                          remoteAddress:remote
                                                                                 server:self];
        [_lock lock];
        [_connections addObject:connection];
        [_lock unlock];
        [connection start];
    }
}

- (void)connectionDidClose:(KamoServerConnection *)connection {
    [_lock lock];
    [_connections removeObject:connection];
    [_lock unlock];
}

- (void)stop {
    [_lock lock];
    BOOL wasRunning = _running;
    _running = NO;
    dispatch_source_t source = _listenSource;
    dispatch_semaphore_t closed = _listenClosed;
    _listenSource = nil;
    _listenClosed = nil;
    NSArray *connections = [_connections allObjects];
    [_lock unlock];
    if (!wasRunning) return;

    if (source) {
        dispatch_source_cancel(source);
        // Wait for the cancel handler so the port is really free on return.
        dispatch_semaphore_wait(closed, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    }
    for (KamoServerConnection *connection in connections) [connection closeWhenIdle];
}

@end
