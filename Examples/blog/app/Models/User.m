#import "User.h"
#import "Post.h"

@implementation User

+ (NSArray<NSString *> *)fillable {
    return @[@"name", @"email", @"password"];
}

// Never sent by the API.
+ (NSArray<NSString *> *)hidden {
    return @[@"email", @"password"];
}

- (KamoQuery<Post *> *)posts {
    return [self hasMany:Post.class];
}

- (void)beforeSave {
    if ([self isDirty:@"password"] && self.password && ![self.password hasPrefix:@"$pbkdf2"]) {
        self.password = [[KamoHash sharedHasher] hash:self.password];
    }
}

#pragma mark KamoAuthenticatable

- (id)identifier {
    return self.id;
}

- (NSString *)passwordHash {
    return self.password;
}

@end
