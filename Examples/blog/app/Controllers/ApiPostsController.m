#import "ApiPostsController.h"
#import "app/Models/Post.h"
#import "app/Models/User.h"
#import "app/Validators/PostValidator.h"

// Models adopt KamoJSONRepresentable: returning them sends JSON, or a
// property list when the client sends `Accept: application/x-plist`.
@implementation ApiPostsController

/// GET /api/posts
- (id)index:(KamoContext *)ctx {
    return [[[[[Post query] preload:@"author"] orderByDesc:@"created_at"] orderByDesc:@"id"] all];
}

/// GET /api/posts/:id
- (id)show:(KamoContext *)ctx {
    Post *post = [Post findOrFail:[ctx param:@"id"]];
    [post load:@"author"];
    return post;
}

/// POST /api/posts with `Authorization: Bearer <token>` (route middleware
/// "api.auth": the session cookie is not accepted, since /api skips CSRF).
/// Invalid input answers 422 with the errors.
- (id)store:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[PostValidator schema]];
    Post *post = [[Post alloc] initWithAttributes:data];
    post.userId = ((User *)ctx.auth.user).id;
    NSError *error = nil;
    if (![post save:&error]) KamoAbort(500, error.localizedDescription);

    [ctx.response status:201];
    return post;
}

@end
