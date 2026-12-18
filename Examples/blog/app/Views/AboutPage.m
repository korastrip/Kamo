#import "AboutPage.h"
#import "StatCard.h"
#import "app/Models/User.h"

KamoNode *AboutPage(NSArray<User *> *authors, NSInteger postCount) {
    return Document(@"About · Blog", ^{
        // The CDN compiles classes in the browser: development only. See
        // README.md for the production stylesheet.
        if ([KamoEnv sharedEnv].isProduction) {
            Stylesheet(@"/css/tailwind.css");
        } else {
            TailwindCDN();
        }
    }, ^{
        AddClass(@"min-h-screen bg-gray-50 text-gray-900 antialiased");
        Nav(@"border-b border-gray-200 bg-white px-6 py-4", ^{
            A(@"font-bold", @{@"href": @"/"}, @"← Blog");
        });
        Main(@"mx-auto max-w-3xl px-6 py-10", ^{
            H1(@"text-3xl font-bold tracking-tight", @"About this blog");
            P(@"mt-3 text-gray-600",
              @"The other pages are Edge-like templates. This one is plain Objective-C: "
              @"tag functions, Tailwind classes and a StatCard component built with KamoVariants.");

            Div(@"mt-8 grid gap-4 sm:grid-cols-3", ^{
                StatCard(@"Authors", [NSString stringWithFormat:@"%lu", (unsigned long)authors.count], @"accent", nil);
                StatCard(@"Posts", [NSString stringWithFormat:@"%ld", (long)postCount], @"success", nil);
                // Caller classes win over the defaults: p-6 becomes p-4.
                StatCard(@"Modules", @"7", nil, @"p-4");
            });

            H2(@"mt-10 text-lg font-semibold", @"Authors");
            Ul(@"mt-3 divide-y divide-gray-200 rounded-xl border border-gray-200 bg-white", ^{
                for (User *author in authors) {
                    NSArray *posts = [author preloaded:@"posts"];
                    Li(@"flex items-baseline justify-between gap-4 px-4 py-3", ^{
                        Span(@"font-medium", author.name);
                        Span(@"text-sm text-gray-500", [NSString stringWithFormat:@"%lu post%@", (unsigned long)posts.count, posts.count == 1 ? @"" : @"s"]);
                    });
                }
                if (authors.count == 0) Li(@"px-4 py-3 text-gray-500", @"Nobody has registered yet.");
            });
        });
    });
}
