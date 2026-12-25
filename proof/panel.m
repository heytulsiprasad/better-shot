// A trial: an alert whose window may take the keyboard although the app is not the active one.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
__attribute__((constructor)) static void trial(void) {
    if (!getenv("ALERT_PANEL")) return;
    Method method = class_getInstanceMethod([NSAlert class], @selector(runModal));
    NSModalResponse (*original)(id, SEL) = (void *)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^NSModalResponse(NSAlert *alert) {
        alert.window.styleMask |= NSWindowStyleMaskNonactivatingPanel;
        return original(alert, @selector(runModal));
    }));
}
