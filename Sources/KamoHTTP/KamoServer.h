#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoRequest.h>
#import <KamoHTTP/KamoResponse.h>

NS_ASSUME_NONNULL_BEGIN

/// Called once per request, on a background queue. Fill in `response`
/// synchronously; the server writes it when the block returns.
typedef void (^KamoServerHandler)(KamoRequest *request, KamoResponse *response);

/// A small HTTP/1.1 server: POSIX sockets, one connection per task on a
/// concurrent GCD queue, keep-alive, chunked request bodies, size limits and
/// timeouts. Meant to sit behind a reverse proxy (Caddy, nginx) that does TLS.
@interface KamoServer : NSObject

- (instancetype)initWithHandler:(KamoServerHandler)handler NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Maximum accepted body size in bytes (default 10 MiB). Larger bodies get 413.
@property (nonatomic) NSUInteger maxBodySize;
/// Maximum size of the request line + headers (default 64 KiB). Larger get 431.
@property (nonatomic) NSUInteger maxHeaderSize;
/// Idle time allowed between keep-alive requests (default 5 s).
@property (nonatomic) NSTimeInterval keepAliveTimeout;
/// Time allowed to receive a full request once it started (default 30 s).
@property (nonatomic) NSTimeInterval readTimeout;
/// Value of the X-Powered-By header added to every response that does not set
/// its own, including the error responses the server writes itself (default
/// "Kamo"). nil or empty: no header. Read when a connection is accepted, so set
/// it before -startOnHost:port:error:.
@property (nonatomic, copy, nullable) NSString *poweredBy;

/// Binds and starts accepting connections in the background. Returns NO and
/// fills `error` if the socket cannot be bound. Port 0 picks a free port.
- (BOOL)startOnHost:(NSString *)host port:(uint16_t)port error:(NSError **)error;
/// Stops accepting new connections. In-flight requests finish.
- (void)stop;

@property (nonatomic, readonly, getter=isRunning) BOOL running;
/// The bound port (useful after starting on port 0).
@property (nonatomic, readonly) uint16_t port;

@end

NS_ASSUME_NONNULL_END
