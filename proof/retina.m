// Gives a GitHub Mac a Retina display of 1920 x 1080 points and makes it the main one, for as long as this runs.
// The displays of those Macs have one pixel for each point, and most people's Macs have four.
// It uses private classes of CoreGraphics, as Chromium does in its own tests.
#import <Cocoa/Cocoa.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) dispatch_queue_t queue;
@property(retain) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, serialNum, productID, vendorID;
@property CGSize sizeInMillimeters;
@property CGPoint whitePoint, redPrimary, greenPrimary, bluePrimary;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property unsigned int hiDPI;
@property(retain) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(readonly) unsigned int displayID;
@end

int main(void) {
    if (!getenv("GITHUB_ACTIONS")) { fprintf(stderr, "runs only on a throwaway GitHub machine\n"); return 1; }
    @autoreleasepool {
        const unsigned int width = 1920, height = 1080;
        CGDirectDisplayID old = CGMainDisplayID();
        CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        descriptor.name = @"Retina";
        descriptor.maxPixelsWide = width * 2; descriptor.maxPixelsHigh = height * 2;
        descriptor.sizeInMillimeters = CGSizeMake(width * 2 * 25.4 / 220, height * 2 * 25.4 / 220);
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);   // Display P3
        descriptor.redPrimary = CGPointMake(0.680, 0.320);
        descriptor.greenPrimary = CGPointMake(0.265, 0.690);
        descriptor.bluePrimary = CGPointMake(0.150, 0.060);
        descriptor.vendorID = 0x3456; descriptor.productID = 0x1234; descriptor.serialNum = 1;
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
        CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        settings.hiDPI = 1;
        settings.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:width height:height refreshRate:60]];
        if (!display || ![display applySettings:settings]) { fprintf(stderr, "no virtual display\n"); return 2; }
        CGDirectDisplayID new = display.displayID;
        [NSThread sleepForTimeInterval:2];

        NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(new, (__bridge CFDictionaryRef)
            @{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES}));
        CGDisplayModeRef retina = NULL;
        for (id item in modes) {
            CGDisplayModeRef mode = (__bridge CGDisplayModeRef)item;
            printf("mode %zu x %zu points, %zu x %zu pixels\n", CGDisplayModeGetWidth(mode), CGDisplayModeGetHeight(mode),
                   CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode));
            if (CGDisplayModeGetWidth(mode) == width && CGDisplayModeGetPixelWidth(mode) == width * 2) retina = mode;
        }
        if (!retina) { fprintf(stderr, "no Retina mode\n"); return 3; }
        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayWithDisplayMode(change, new, retina, NULL);
        CGConfigureDisplayOrigin(change, new, 0, 0);
        CGConfigureDisplayOrigin(change, old, (int32_t)width, 0);
        CGError error = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        [NSThread sleepForTimeInterval:1];
        CGRect bounds = CGDisplayBounds(new);
        printf("result %d, main display is %s, %.0f x %.0f points, %zu pixels wide\n", error, CGMainDisplayID() == new ? "Retina" : "the old one",
               bounds.size.width, bounds.size.height, CGDisplayModeGetPixelWidth((CGDisplayModeRef)CFAutorelease(CGDisplayCopyDisplayMode(new))));
        printf("ready\n"); fflush(stdout);
        dispatch_main();
    }
}
