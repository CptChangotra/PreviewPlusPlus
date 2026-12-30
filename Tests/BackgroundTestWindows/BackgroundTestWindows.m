// Tests open real windows, which used to cover the screen and take the keyboard while someone was working.
// This puts every test window beneath the wallpaper and stops the test process from becoming the active app.
// It is Objective-C because the code has to run when the test bundle loads, before any test, and Swift can't do that.
#import "BackgroundTestWindows.h"
#import <objc/runtime.h>

static const void *requestedLevelKey = &requestedLevelKey;

NSWindowLevel requestedWindowLevel(NSWindow *window) {
    return [objc_getAssociatedObject(window, requestedLevelKey) integerValue];
}

static IMP replace(Class type, SEL selector, id block) {
    return method_setImplementation(class_getInstanceMethod(type, selector), imp_implementationWithBlock(block));
}

__attribute__((constructor)) static void keepTestWindowsInTheBackground(void) {
    typedef void (*SetLevel)(id, SEL, NSWindowLevel);
    __block SetLevel setLevel = NULL;
    setLevel = (SetLevel)replace(NSWindow.class, @selector(setLevel:), ^(NSWindow *window, NSWindowLevel level) {
        objc_setAssociatedObject(window, requestedLevelKey, @(level), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        setLevel(window, @selector(setLevel:), CGWindowLevelForKey(kCGMinimumWindowLevelKey));
    });

    typedef id (*Init)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
    SEL initializer = @selector(initWithContentRect:styleMask:backing:defer:);
    __block Init init = NULL;
    init = (Init)replace(NSWindow.class, initializer,
                         ^id(id window, NSRect rect, NSWindowStyleMask style, NSBackingStoreType backing, BOOL defer) {
        NSWindow *made = init(window, initializer, rect, style, backing, defer);
        made.level = NSNormalWindowLevel;
        return made;
    });

    // Beneath the wallpaper nothing is ever under the pointer, so look only at the test's own windows, front to back.
    replace(object_getClass(NSWindow.class), @selector(windowNumberAtPoint:belowWindowWithWindowNumber:),
            ^NSInteger(Class type, NSPoint point, NSInteger above) {
        NSArray<NSNumber *> *numbers = [NSWindow windowNumbersWithOptions:0];
        NSUInteger index = above == 0 ? NSNotFound : [numbers indexOfObject:@(above)];
        for (NSUInteger i = index == NSNotFound ? 0 : index + 1; i < numbers.count; i++) {
            NSWindow *window = [NSApp windowWithWindowNumber:numbers[i].integerValue];
            if (window && NSPointInRect(point, window.frame)) return window.windowNumber;
        }
        return 0;
    });

    replace(NSApplication.class, @selector(activate), ^(id app) {});
    replace(NSApplication.class, @selector(activateIgnoringOtherApps:), ^(id app, BOOL ignoring) {});
    replace(NSApplication.class, @selector(setActivationPolicy:), ^BOOL(id app, NSApplicationActivationPolicy policy) { return YES; });
    replace(NSRunningApplication.class, @selector(activateWithOptions:), ^BOOL(id app, NSApplicationActivationOptions options) { return YES; });
}
