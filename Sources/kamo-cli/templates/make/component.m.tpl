#import "%{className}.h"

// Use it inside any node block, or return it from a route:
//     %{className}(@"Hello", nil, ^{ P(nil, @"Some text"); });
KamoNode *%{className}(NSString *title, NSString *_Nullable classes, KamoChildren _Nullable body) {
    return Div(TwMerge(@"rounded-lg bg-white p-6 shadow-sm", classes), ^{
        H2(@"text-lg font-semibold text-gray-900", title);
        if (body) Div(@"mt-2 text-gray-600", body);
    });
}
