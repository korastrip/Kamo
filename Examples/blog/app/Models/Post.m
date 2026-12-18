#import "Post.h"
#import "User.h"

@implementation Post

+ (NSArray<NSString *> *)fillable {
    return @[@"title", @"body"];
}

- (KamoQuery<User *> *)author {
    return [self belongsTo:User.class];
}

- (NSString *)authorName {
    if (![self isPreloaded:@"author"]) [self load:@"author"];
    User *author = [self preloaded:@"author"];
    return author.name;
}

- (BOOL)isWrittenBy:(User *)user {
    return user.id && [self.userId isEqualToNumber:user.id];
}

@end
