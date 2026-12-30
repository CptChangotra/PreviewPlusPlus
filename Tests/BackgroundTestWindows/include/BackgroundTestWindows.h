#import <AppKit/AppKit.h>

/// The level the app asked for. `window.level` is always the one beneath the wallpaper during tests.
NSWindowLevel requestedWindowLevel(NSWindow *_Nonnull window);
