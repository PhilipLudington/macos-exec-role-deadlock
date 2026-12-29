// FullScreenGame: declares itself a game and enters and leaves full screen on a timer. While it
// is full screen, macOS sets the other apps' role to Background. It launches nothing itself.
#import <Cocoa/Cocoa.h>

@interface App : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property double interval, seconds;
@end

@implementation App
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 520, 120)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"FullScreenGame";
    self.window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    [self.window makeKeyAndOrderFront:nil];
    [NSTimer scheduledTimerWithTimeInterval:self.interval target:self selector:@selector(flip:) userInfo:nil repeats:YES];
    [NSTimer scheduledTimerWithTimeInterval:self.seconds target:NSApp selector:@selector(terminate:) userInfo:nil repeats:NO];
}
- (void)flip:(NSTimer *)t {
    // spinner makes this file when a launch is stuck: stop, so the result can be read.
    if ([NSFileManager.defaultManager fileExistsAtPath:
            [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/ExecRoleDeadlock.log.stuck"]]) {
        [NSApp terminate:nil];
        return;
    }
    [NSApp activateIgnoringOtherApps:YES];
    [self.window toggleFullScreen:nil];
}
@end

int main(void) {
    @autoreleasepool {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        App *a = [App new];
        a.interval = [d objectForKey:@"interval"] ? [d doubleForKey:@"interval"] : 3;
        a.seconds = [d objectForKey:@"seconds"] ? [d doubleForKey:@"seconds"] : 600;
        if (a.interval < 1 || a.seconds < 1) return 64;
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = a;
        [app run];
    }
    return 0;
}
