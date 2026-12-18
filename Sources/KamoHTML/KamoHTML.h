// Umbrella header: #import <KamoHTML/KamoHTML.h> and link Kamo::KamoHTML.
//
// Write HTML in Objective-C with Tailwind classes:
//
//     KamoNode *page = Div(@"min-h-screen bg-gray-50 p-8", ^{
//         H1(@"text-3xl font-bold", @"Hello Kamo");
//         Ul(@"mt-4 space-y-2", ^{
//             for (Post *post in posts) Li(@"text-gray-700", post.title);
//         });
//         A(@"text-blue-600 underline", @{@"href": @"/posts/new"}, @"New post");
//     });
//     return page;   // KamoNode adopts KamoRenderable: rendered as text/html
//
// See docs/contracts/KamoHTML.md.
#import <KamoHTTP/KamoRenderable.h>
#import <KamoHTML/KamoNode.h>
#import <KamoHTML/KamoBuilder.h>
#import <KamoHTML/KamoTags.h>
#import <KamoHTML/KamoTailwind.h>
#import <KamoHTML/KamoVariants.h>
