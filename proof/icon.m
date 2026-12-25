// macOS's icon service never answers on GitHub's Macs. Every alert asks it for the application's icon, so an app with an
// alert hangs there for ever. This answers in its place, with the app's own icon. Loaded with DYLD_INSERT_LIBRARIES, only in proofs.
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
static NSImage *answer(void) {
    static NSImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *file = [[NSBundle mainBundle] pathForResource:@"AppIcon" ofType:@"icns"];
        icon = file ? [[NSImage alloc] initWithContentsOfFile:file] : nil;
        if (!icon) icon = [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }];
        if (getenv("ICON_LOG")) NSLog(@"icon answered here, from %@", file);
    });
    return icon;
}
// The share menu waits on the main thread for the sharing service, which does not answer either. Without its session the menu
// lists what it knows by itself.
__attribute__((constructor)) static void answerSharingRequests(void) {
    dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_LAZY);
    Method session = class_getInstanceMethod(NSClassFromString(@"SFShareSheetSessionManager"), NSSelectorFromString(@"requestSessionForConfiguration:"));
    if (session) method_setImplementation(session, imp_implementationWithBlock(^id(id manager, id configuration) { return nil; }));
}
__attribute__((constructor)) static void answerIconRequests(void) {
    setvbuf(stdout, NULL, _IONBF, 0); // What the app prints reaches app.log at once, also when it is killed later.
    IMP reply = imp_implementationWithBlock(^NSImage *(id workspace, id request) { return answer(); });
    for (NSString *name in @[@"iconForFile:", @"iconForFiles:", @"iconForFileType:", @"iconForContentType:", @"_iconForURL:"]) {
        Method method = class_getInstanceMethod([NSWorkspace class], NSSelectorFromString(name));
        if (method) method_setImplementation(method, reply);
    }
    // Recent items and some menus make their icons this way. An initializer hands over a reference of its own.
    Method initializer = class_getInstanceMethod([NSImage class], NSSelectorFromString(@"_initWithIconRef:"));
    if (initializer) method_setImplementation(initializer, imp_implementationWithBlock(^const void *(__unsafe_unretained id image, void *icon) {
        return CFBridgingRetain(answer());
    }));
}
