#import "User.h"

@implementation User

+ (NSArray<NSString *> *)fillable {
    return @[@"email", @"password"];
}

+ (NSArray<NSString *> *)hidden {
    return @[@"password"];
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
    return self.password ?: @"";
}

@end
