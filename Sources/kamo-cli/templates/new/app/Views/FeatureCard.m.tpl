#import "FeatureCard.h"

KamoNode *FeatureCard(NSString *title, NSString *_Nullable classes, KamoChildren _Nullable body) {
    return Div(TwMerge(@"rounded-lg bg-white p-4 shadow-sm", classes), ^{
        H2(@"font-semibold text-gray-900", title);
        if (body) Div(@"mt-2 text-gray-600", body);
    });
}
