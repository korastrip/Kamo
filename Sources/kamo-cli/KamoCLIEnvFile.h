#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A fresh APP_KEY: "base64:" followed by 32 random bytes from /dev/urandom.
/// nil (and `error` set) if /dev/urandom cannot be read.
NSString *_Nullable KamoCLIGenerateAppKey(NSError **error);

/// Value of `key` in .env-formatted text ("KEY=value", optional "export ",
/// quotes and comments). nil if the key is absent.
NSString *_Nullable KamoCLIEnvValue(NSString *contents, NSString *key);

/// Returns `contents` with `key` set to `value`: the first assignment is
/// replaced in place (other lines, comments and order are kept); a missing key
/// is appended. Values with spaces, '#' or quotes are double-quoted.
NSString *KamoCLIEnvSetValue(NSString *contents, NSString *key, NSString *value);

NS_ASSUME_NONNULL_END
