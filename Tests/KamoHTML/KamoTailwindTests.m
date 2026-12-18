#import "KamoTest.h"
#import <KamoHTML/KamoHTML.h>

static NSString *Merge(NSString *classes) {
    return [KamoTailwind mergeClasses:classes];
}

#pragma mark Tw

KAMO_TEST(TwJoinsNormalizesAndDeduplicates) {
    KTAssertEqualObjects(Tw(), @"");
    KTAssertEqualObjects(Tw(@"  px-4\n py-2  "), @"px-4 py-2");
    KTAssertEqualObjects(Tw(@"a b", @"b c", @"a"), @"a b c");
    BOOL active = NO, primary = YES;
    KTAssertEqualObjects(Tw(@"btn", active ? @"ring-2" : nil, primary ? @"bg-blue-600" : nil, @"end"),
                         @"btn bg-blue-600 end");
    KTAssertEqualObjects(Tw(nil, [NSNull null], @""), @"");
}

KAMO_TEST(TwConditionsDictionariesAndArrays) {
    BOOL disabled = YES;
    NSString *classes = Tw(@"btn", @{@"opacity-50 cursor-not-allowed": @(disabled), @"hidden": @NO,
                                     @"a-null": [NSNull null], @"z-string": @"yes"});
    KTAssertEqualObjects(classes, @"btn opacity-50 cursor-not-allowed z-string");
    KTAssertEqualObjects(Tw(@[@"a", @[@"b", [NSNull null]], @{@"c": @YES}], @"d"), @"a b c d");
    KTAssertEqualObjects(KamoClassNamesFromArray(@[@"x y", @{@"z": @1}]), @"x y z");
    KTAssertThrows(Tw(@"a", @42));
}

KAMO_TEST(TwMergeResolvesConflicts) {
    NSString *callerClasses = @"p-2 bg-red-500";
    KTAssertEqualObjects(TwMerge(@"rounded p-4 bg-white", callerClasses), @"rounded p-2 bg-red-500");
    KTAssertEqualObjects(TwMerge(@"p-4", (NSString *)nil), @"p-4");
    KTAssertEqualObjects(TwMerge(@"px-2", @{@"px-6": @YES}), @"px-6");
}

#pragma mark mergeClasses

KAMO_TEST(MergeLastClassOfAGroupWins) {
    KTAssertEqualObjects(Merge(@"p-2 p-4"), @"p-4");
    KTAssertEqualObjects(Merge(@"block flex hidden"), @"hidden");
    KTAssertEqualObjects(Merge(@"absolute relative"), @"relative");
    KTAssertEqualObjects(Merge(@"w-4 w-full h-4 h-screen"), @"w-full h-screen");
    KTAssertEqualObjects(Merge(@"font-bold font-medium font-sans font-mono"), @"font-medium font-mono");
    KTAssertEqualObjects(Merge(@"rounded rounded-lg"), @"rounded-lg");
    KTAssertEqualObjects(Merge(@"shadow shadow-lg"), @"shadow-lg");
    KTAssertEqualObjects(Merge(@"gap-2 gap-4"), @"gap-4");
    KTAssertEqualObjects(Merge(@"flex-row flex-col"), @"flex-col");
    KTAssertEqualObjects(Merge(@"flex-1 flex-none"), @"flex-none");
    KTAssertEqualObjects(Merge(@"items-start items-center justify-start justify-between"), @"items-center justify-between");
    KTAssertEqualObjects(Merge(@"grid-cols-2 grid-cols-3 col-span-2 col-span-full"), @"grid-cols-3 col-span-full");
    KTAssertEqualObjects(Merge(@"z-10 z-20 opacity-50 opacity-100"), @"z-20 opacity-100");
    KTAssertEqualObjects(Merge(@"leading-6 leading-8 tracking-tight tracking-wide"), @"leading-8 tracking-wide");
    KTAssertEqualObjects(Merge(@"min-h-screen min-h-0 max-w-sm max-w-2xl"), @"min-h-0 max-w-2xl");
    KTAssertEqualObjects(Merge(@"overflow-auto overflow-hidden"), @"overflow-hidden");
    KTAssertEqualObjects(Merge(@"transition transition-colors duration-100 duration-300"), @"transition-colors duration-300");
}

KAMO_TEST(MergeKeepsDifferentGroups) {
    KTAssertEqualObjects(Merge(@"p-4 m-4 text-lg text-red-500 bg-white border border-gray-200 font-bold"),
                         @"p-4 m-4 text-lg text-red-500 bg-white border border-gray-200 font-bold");
    KTAssertEqualObjects(Merge(@"text-left text-center"), @"text-center");
    KTAssertEqualObjects(Merge(@"text-sm text-lg/7"), @"text-lg/7");
    KTAssertEqualObjects(Merge(@"text-red-500 text-blue-500/50"), @"text-blue-500/50");
    KTAssertEqualObjects(Merge(@"text-sm text-gray-600 text-base"), @"text-gray-600 text-base");
    KTAssertEqualObjects(Merge(@"bg-red-500 bg-cover bg-center bg-blue-500"), @"bg-cover bg-center bg-blue-500");
    KTAssertEqualObjects(Merge(@"border-2 border-red-500 border-4 border-dashed"), @"border-red-500 border-4 border-dashed");
    KTAssertEqualObjects(Merge(@"shadow-lg shadow-black/20"), @"shadow-lg shadow-black/20");
    KTAssertEqualObjects(Merge(@"ring ring-2 ring-blue-500 ring-offset-2"), @"ring-2 ring-blue-500 ring-offset-2");
    KTAssertEqualObjects(Merge(@"space-x-2 space-y-4 space-x-4"), @"space-y-4 space-x-4");
    KTAssertEqualObjects(Merge(@"underline line-through uppercase lowercase italic not-italic"),
                         @"line-through lowercase not-italic");
    KTAssertEqualObjects(Merge(@"custom-class p-2 another p-3"), @"custom-class another p-3");
}

KAMO_TEST(MergeSidesAndAxes) {
    KTAssertEqualObjects(Merge(@"p-4 px-2"), @"p-4 px-2");
    KTAssertEqualObjects(Merge(@"px-2 p-4"), @"p-4");
    KTAssertEqualObjects(Merge(@"pt-2 pl-2 py-4"), @"pl-2 py-4");
    KTAssertEqualObjects(Merge(@"mx-2 ml-4"), @"mx-2 ml-4");
    KTAssertEqualObjects(Merge(@"ml-4 mr-4 mx-auto"), @"mx-auto");
    KTAssertEqualObjects(Merge(@"top-0 left-0 inset-0"), @"inset-0");
    KTAssertEqualObjects(Merge(@"inset-0 top-4"), @"inset-0 top-4");
    KTAssertEqualObjects(Merge(@"w-4 h-4 size-8"), @"size-8");
    KTAssertEqualObjects(Merge(@"gap-x-2 gap-4"), @"gap-4");
    KTAssertEqualObjects(Merge(@"rounded-tl-lg rounded-t-none rounded-r"), @"rounded-t-none rounded-r");
    KTAssertEqualObjects(Merge(@"rounded-t-lg rounded-xl"), @"rounded-xl");
    KTAssertEqualObjects(Merge(@"border-t-2 border-x border-0"), @"border-0");
    KTAssertEqualObjects(Merge(@"border-l-red-500 border-x-blue-500"), @"border-x-blue-500");
    KTAssertEqualObjects(Merge(@"overflow-x-auto overflow-hidden"), @"overflow-hidden");
}

KAMO_TEST(MergeIsVariantAware) {
    KTAssertEqualObjects(Merge(@"bg-white hover:bg-gray-100 hover:bg-gray-200"), @"bg-white hover:bg-gray-200");
    KTAssertEqualObjects(Merge(@"p-2 md:p-4 lg:p-6 md:p-8"), @"p-2 lg:p-6 md:p-8");
    KTAssertEqualObjects(Merge(@"md:hover:text-red-500 hover:md:text-blue-500"), @"hover:md:text-blue-500");
    KTAssertEqualObjects(Merge(@"dark:bg-black bg-white dark:bg-gray-900"), @"bg-white dark:bg-gray-900");
    KTAssertEqualObjects(Merge(@"group-hover:block hidden group-hover:flex"), @"hidden group-hover:flex");
    KTAssertEqualObjects(Merge(@"[&>*]:p-2 [&>*]:p-4"), @"[&>*]:p-4");
}

KAMO_TEST(MergeImportantNegativeAndArbitrary) {
    KTAssertEqualObjects(Merge(@"p-4 !p-2"), @"p-4 !p-2");
    KTAssertEqualObjects(Merge(@"!p-4 !p-2"), @"!p-2");
    KTAssertEqualObjects(Merge(@"p-4! p-2!"), @"p-2!");
    KTAssertEqualObjects(Merge(@"mt-4 -mt-2"), @"-mt-2");
    KTAssertEqualObjects(Merge(@"-translate-x-1/2 translate-x-0"), @"translate-x-0");
    KTAssertEqualObjects(Merge(@"p-4 p-[3px]"), @"p-[3px]");
    KTAssertEqualObjects(Merge(@"w-[calc(100%-2rem)] w-full"), @"w-full");
    KTAssertEqualObjects(Merge(@"text-[14px] text-sm"), @"text-sm");
    KTAssertEqualObjects(Merge(@"text-[#fafafa] text-red-500 text-[14px]"), @"text-red-500 text-[14px]");
    KTAssertEqualObjects(Merge(@"bg-[#0af] bg-(--brand)"), @"bg-(--brand)");
    KTAssertEqualObjects(Merge(@"bg-red-500 bg-[url(/hero.png)]"), @"bg-red-500 bg-[url(/hero.png)]");
    KTAssertEqualObjects(Merge(@"[mask-type:alpha] [mask-type:luminance] [color:red]"),
                         @"[mask-type:luminance] [color:red]");
    KTAssertEqualObjects(Merge(@"font-[550] font-bold"), @"font-bold");
}

KAMO_TEST(MergeDeduplicatesAndHandlesEmptyInput) {
    KTAssertEqualObjects(Merge(@"a b a"), @"b a");
    KTAssertEqualObjects(Merge(nil), @"");
    KTAssertEqualObjects(Merge(@"   "), @"");
    KTAssertEqualObjects([KamoTailwind mergeClasses:@"px-4 py-2" with:@"px-6"], @"py-2 px-6");
    KTAssertEqualObjects([KamoTailwind mergeClasses:nil with:@"px-6"], @"px-6");
    KTAssertEqualObjects([KamoTailwind mergeClasses:@"px-4" with:nil], @"px-4");
}

KAMO_TEST(GroupsOfIndividualClasses) {
    NSDictionary *expected = @{
        @"p-4": @"p", @"hover:px-2": @"px", @"-mt-2": @"mt", @"text-red-500": @"text-color",
        @"text-xl": @"font-size", @"text-center": @"text-align", @"bg-blue-600/50": @"bg-color",
        @"bg-cover": @"bg-size", @"border-t-2": @"border-w-t", @"border-gray-200": @"border-color",
        @"border-dashed": @"border-style", @"rounded-tl-md": @"rounded-tl", @"flex": @"display",
        @"flex-wrap": @"flex-wrap", @"font-semibold": @"font-weight", @"font-serif": @"font-family",
        @"inline-flex": @"display", @"min-w-0": @"min-w", @"justify-items-center": @"justify-items",
        @"ring-offset-2": @"ring-offset-w", @"outline-none": @"outline-style", @"stroke-2": @"stroke-w",
        @"object-cover": @"object-fit", @"list-disc": @"list-type", @"line-clamp-3": @"line-clamp",
    };
    for (NSString *className in expected) {
        KTAssertEqualObjects([KamoTailwind groupForClass:className], expected[className]);
    }
    KTAssertNil([KamoTailwind groupForClass:@"container"]);
    KTAssertNil([KamoTailwind groupForClass:@"btn-primary"]);
    KTAssertNil([KamoTailwind groupForClass:@"prose"]);
}

#pragma mark Variants

static KamoVariants *ButtonStyles(void) {
    static KamoVariants *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = [KamoVariants base:@"inline-flex items-center rounded-md font-medium"
                           variants:@{
            @"intent": @{@"primary": @"bg-blue-600 text-white hover:bg-blue-700",
                         @"secondary": @"bg-gray-100 text-gray-900 hover:bg-gray-200",
                         @"danger": @"bg-red-600 text-white"},
            @"size": @{@"sm": @"px-2.5 py-1.5 text-sm", @"md": @"px-4 py-2 text-base"},
            @"block": @{@"true": @"w-full justify-center", @"false": @"w-auto"},
        }
                          compounds:@[
            @{@"intent": @"primary", @"size": @"sm", @"class": @"font-semibold"},
            @{@"intent": @[@"danger", @"secondary"], @"block": @YES, @"class": @"rounded-none"},
        ]
                           defaults:@{@"intent": @"primary", @"size": @"md", @"block": @NO}];
    });
    return styles;
}

KAMO_TEST(VariantsDefaultsAndSelection) {
    KTAssertEqualObjects([ButtonStyles() classes],
        @"inline-flex items-center rounded-md font-medium w-auto bg-blue-600 text-white hover:bg-blue-700 px-4 py-2 text-base");
    KTAssertEqualObjects([ButtonStyles() classes:@{@"intent": @"secondary"}],
        @"inline-flex items-center rounded-md font-medium w-auto bg-gray-100 text-gray-900 hover:bg-gray-200 px-4 py-2 text-base");
    // Unknown values select nothing; NSNull clears a default.
    KTAssertEqualObjects(([ButtonStyles() classes:@{@"intent": @"nope", @"size": [NSNull null], @"block": [NSNull null]}]),
        @"inline-flex items-center rounded-md font-medium");
}

KAMO_TEST(VariantsCompoundsBooleansAndExtra) {
    KTAssertEqualObjects([ButtonStyles() classes:@{@"size": @"sm"}],
        @"inline-flex items-center rounded-md w-auto bg-blue-600 text-white hover:bg-blue-700 px-2.5 py-1.5 text-sm font-semibold");
    KTAssertEqualObjects(([ButtonStyles() classes:@{@"intent": @"danger", @"block": @YES}]),
        @"inline-flex items-center font-medium w-full justify-center bg-red-600 text-white px-4 py-2 text-base rounded-none");
    KTAssertEqualObjects(([ButtonStyles() classes:@{@"intent": @"primary", @"block": @YES}]),
        @"inline-flex items-center rounded-md font-medium w-full justify-center bg-blue-600 text-white hover:bg-blue-700 px-4 py-2 text-base");
    KTAssertEqualObjects([ButtonStyles() classes:nil extra:@"px-8 bg-green-600 mt-4"],
        @"inline-flex items-center rounded-md font-medium w-auto text-white hover:bg-blue-700 py-2 text-base px-8 bg-green-600 mt-4");
}

KAMO_TEST(VariantsDriveAComponent) {
    KamoNode *(^PrimaryButton)(NSString *, NSString *) = ^KamoNode *(NSString *label, NSString *classes) {
        return Button([ButtonStyles() classes:@{@"size": @"sm"} extra:classes], @{@"type": @"submit"}, label);
    };
    KTAssertEqualObjects(PrimaryButton(@"Go", @"bg-black").renderHTML,
        @"<button class=\"inline-flex items-center rounded-md w-auto text-white hover:bg-blue-700 px-2.5 py-1.5 "
        @"text-sm font-semibold bg-black\" type=\"submit\">Go</button>");
}

KAMO_TEST(ConcurrentMergeAndVariants) {
    NSString *expectedMerge = Merge(@"p-2 hover:p-4 md:p-6 p-8 bg-red-500 bg-blue-500 text-sm text-gray-700");
    NSString *expectedVariant = [ButtonStyles() classes:@{@"size": @"sm"} extra:@"mt-2"];
    __block NSUInteger failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(500, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t i) {
        @autoreleasepool {
            BOOL ok = [Merge(@"p-2 hover:p-4 md:p-6 p-8 bg-red-500 bg-blue-500 text-sm text-gray-700")
                          isEqualToString:expectedMerge] &&
                      [[ButtonStyles() classes:@{@"size": @"sm"} extra:@"mt-2"] isEqualToString:expectedVariant];
            if (!ok) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
    KTAssertEqualObjects(expectedMerge, @"hover:p-4 md:p-6 p-8 bg-blue-500 text-sm text-gray-700");
}
