#import "KamoCLITemplates.h"
#import "KamoCLITemplateData.h"

NSString *KamoCLITemplate(NSString *name) {
    const char *wanted = name.UTF8String;
    for (unsigned long i = 0; i < KamoCLITemplateEntryCount; i++) {
        KamoCLITemplateEntry entry = KamoCLITemplateEntries[i];
        if (strcmp(entry.name, wanted) == 0) {
            return [[NSString alloc] initWithBytes:entry.bytes
                                            length:entry.length
                                          encoding:NSUTF8StringEncoding];
        }
    }
    return nil;
}

NSArray<NSString *> *KamoCLITemplateNames(NSString *prefix) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (unsigned long i = 0; i < KamoCLITemplateEntryCount; i++) {
        NSString *name = [NSString stringWithUTF8String:KamoCLITemplateEntries[i].name];
        if ([name hasPrefix:prefix]) [names addObject:name];
    }
    [names sortUsingSelector:@selector(compare:)];
    return names;
}

NSString *KamoCLIRenderTemplate(NSString *source, NSDictionary<NSString *, NSString *> *values) {
    NSMutableString *output = [NSMutableString stringWithCapacity:source.length];
    NSUInteger position = 0;
    NSUInteger length = source.length;

    while (position < length) {
        NSRange open = [source rangeOfString:@"%{" options:0 range:NSMakeRange(position, length - position)];
        if (open.location == NSNotFound) break;
        NSRange close = [source rangeOfString:@"}" options:0
                                        range:NSMakeRange(NSMaxRange(open), length - NSMaxRange(open))];
        if (close.location == NSNotFound) break;

        NSString *key = [source substringWithRange:NSMakeRange(NSMaxRange(open), close.location - NSMaxRange(open))];
        NSString *value = values[key];
        [output appendString:[source substringWithRange:NSMakeRange(position, open.location - position)]];
        if (value) {
            [output appendString:value];
        } else {
            [output appendString:[source substringWithRange:NSMakeRange(open.location, NSMaxRange(close) - open.location)]];
        }
        position = NSMaxRange(close);
    }
    [output appendString:[source substringFromIndex:position]];
    return output;
}
