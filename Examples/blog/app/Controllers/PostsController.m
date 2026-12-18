#import "PostsController.h"
#import "app/Models/Post.h"
#import "app/Models/User.h"
#import "app/Validators/PostValidator.h"

@implementation PostsController

/// GET /
- (id)index:(KamoContext *)ctx {
    NSInteger page = MAX(1, [[ctx.request input:@"page" default:@"1"] integerValue]);
    KamoPaginator<Post *> *posts = [[[[[Post query] preload:@"author"] orderByDesc:@"created_at"] orderByDesc:@"id"] paginate:page perPage:5];
    return [ctx view:@"posts/index" with:@{@"posts": posts}];
}

/// GET /posts/:id
- (id)show:(KamoContext *)ctx {
    Post *post = [Post findOrFail:[ctx param:@"id"]];
    return [ctx view:@"posts/show" with:@{
        @"post": post,
        @"canEdit": @([post isWrittenBy:(User *)ctx.auth.user]),
    }];
}

/// GET /posts/create
- (id)create:(KamoContext *)ctx {
    return [ctx view:@"posts/create"];
}

/// POST /posts
- (id)store:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[PostValidator schema]];
    Post *post = [[Post alloc] initWithAttributes:data];
    post.userId = ((User *)ctx.auth.user).id;
    [self save:post];

    [ctx.session flash:@"notification" value:@"Post published."];
    [ctx redirectToRoute:@"posts.show" params:@{@"id": post.id}];
    return nil;
}

/// GET /posts/:id/edit
- (id)edit:(KamoContext *)ctx {
    return [ctx view:@"posts/edit" with:@{@"post": [self ownedPost:ctx]}];
}

/// PUT /posts/:id (a form POST with _method=PUT)
- (id)update:(KamoContext *)ctx {
    Post *post = [self ownedPost:ctx];
    [post fill:[ctx validate:[PostValidator schema]]];
    [self save:post];

    [ctx.session flash:@"notification" value:@"Post updated."];
    [ctx redirectToRoute:@"posts.show" params:@{@"id": post.id}];
    return nil;
}

/// DELETE /posts/:id
- (id)destroy:(KamoContext *)ctx {
    NSError *error = nil;
    if (![[self ownedPost:ctx] delete:&error]) KamoAbort(500, error.localizedDescription);

    [ctx.session flash:@"notification" value:@"Post deleted."];
    [ctx redirectToRoute:@"home" params:nil];
    return nil;
}

#pragma mark Helpers

/// The post from the URL, or 404; 403 unless the current user wrote it.
- (Post *)ownedPost:(KamoContext *)ctx {
    Post *post = [Post findOrFail:[ctx param:@"id"]];
    if (![post isWrittenBy:(User *)ctx.auth.user]) KamoAbort(403, @"Only the author can change this post");
    return post;
}

- (void)save:(Post *)post {
    NSError *error = nil;
    if (![post save:&error]) KamoAbort(500, error.localizedDescription);
}

@end
