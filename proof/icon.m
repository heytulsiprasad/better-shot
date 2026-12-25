// GitHub's Macs never answer the request for an application's icon, and every alert makes that request, so an app with an
// alert hangs there for ever. This hands the app its own icon file at launch. Loaded with DYLD_INSERT_LIBRARIES, only in proofs.
#import <AppKit/AppKit.h>
__attribute__((constructor)) static void giveIcon(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSString *file = [[NSBundle mainBundle] pathForResource:@"AppIcon" ofType:@"icns"];
        NSImage *icon = file ? [[NSImage alloc] initWithContentsOfFile:file] : nil;
        [NSApp setApplicationIconImage:icon ?: [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }]];
    }];
}
