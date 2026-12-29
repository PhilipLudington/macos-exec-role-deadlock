// Tries to reproduce a macOS kernel deadlock between execve() and a change of the launching
// app's role to or from Background. See README.md. CAN FREEZE THE WHOLE MAC.
//
// One program, built as two apps:
//   ExecLauncher.app    launches /usr/bin/true nonstop (it stands in for a busy Terminal)
//   FullScreenGame.app  declares itself a game and enters and leaves full screen, which makes
//                       macOS move the other apps, ExecLauncher included, to Background and back
#import <Cocoa/Cocoa.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/wait.h>
#include <unistd.h>

static atomic_ulong gLaunches, gFailures;
static atomic_int gStuckPid;
static atomic_bool gStop;
static int gLog = -1;
static NSString *gFlag; // exists once an exec is stuck, so the game app stops too

// Every line goes to the log and is flushed to the disk, so it survives a forced restart.
static void say(NSString *text) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [f stringFromDate:NSDate.date], text];
    const char *c = line.UTF8String;
    if (gLog >= 0) { (void)write(gLog, c, strlen(c)); fcntl(gLog, F_FULLFSYNC); }
}

// fork + execve in a loop. The pipe is close-on-exec, so the parent sees end-of-file as soon
// as the exec completes. No end-of-file for 10 seconds means the exec itself is stuck.
static void *worker(void *unused) {
    (void)unused;
    char *const argv[] = {"/usr/bin/true", NULL};
    char *const envp[] = {NULL};
    while (!gStop) {
        int p[2];
        if (pipe(p) != 0) { atomic_fetch_add(&gFailures, 1); usleep(10000); continue; }
        fcntl(p[0], F_SETFD, FD_CLOEXEC);
        fcntl(p[1], F_SETFD, FD_CLOEXEC);
        pid_t pid = fork();
        if (pid == 0) { execve(argv[0], argv, envp); _exit(127); }
        close(p[1]);
        if (pid < 0) { close(p[0]); atomic_fetch_add(&gFailures, 1); usleep(10000); continue; }
        struct pollfd pf = {.fd = p[0], .events = POLLIN};
        int r;
        do { r = poll(&pf, 1, 10000); } while (r < 0 && errno == EINTR);
        close(p[0]);
        if (r == 0) {
            int none = 0;
            if (atomic_compare_exchange_strong(&gStuckPid, &none, pid))
                @autoreleasepool { say([NSString stringWithFormat:@"STUCK: exec of pid %d has not finished after 10 s", pid]); [NSData.data writeToFile:gFlag atomically:NO]; }
            gStop = true;
            return NULL; // never wait for it: it cannot finish
        }
        int st = 0;
        while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
        if (WIFEXITED(st) && WEXITSTATUS(st) == 0) atomic_fetch_add(&gLaunches, 1);
        else atomic_fetch_add(&gFailures, 1);
    }
    return NULL;
}

@interface App : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property NSTextField *label;
@property int workers, seconds;
@property double interval;
@property NSDate *start;
@property unsigned long flips;
@property BOOL reported, game;
@end

@implementation App
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 520, 120)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    self.window.title = self.game ? @"FullScreenGame" : @"ExecLauncher";
    self.window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    self.label = [NSTextField wrappingLabelWithString:@"Starting"];
    self.label.frame = NSMakeRect(20, 20, 480, 80);
    [self.window.contentView addSubview:self.label];
    [self.window makeKeyAndOrderFront:nil];
    self.start = NSDate.date;
    say([NSString stringWithFormat:@"%@ start pid=%d workers=%d seconds=%d interval=%.2f %@", self.window.title, getpid(),
        self.workers, self.seconds, self.interval, NSProcessInfo.processInfo.operatingSystemVersionString]);
    for (int i = 0; i < self.workers; i++) {
        pthread_t t;
        if (pthread_create(&t, NULL, worker, NULL) == 0) pthread_detach(t);
    }
    if (self.game) [NSTimer scheduledTimerWithTimeInterval:self.interval target:self selector:@selector(flip:) userInfo:nil repeats:YES];
    [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
- (void)flip:(NSTimer *)t {
    if (gStop) return;
    self.flips++;
    [NSApp activateIgnoringOtherApps:YES];
    [self.window toggleFullScreen:nil];
}
- (void)tick:(NSTimer *)t {
    NSString *s = self.game ? [NSString stringWithFormat:@"FullScreenGame toggles=%lu", self.flips]
        : [NSString stringWithFormat:@"ExecLauncher launches=%lu failures=%lu", atomic_load(&gLaunches), atomic_load(&gFailures)];
    if (self.game && !gStop && [NSFileManager.defaultManager fileExistsAtPath:gFlag]) {
        gStop = true;
        say(@"FullScreenGame stopping: an exec is stuck");
        if (self.window.styleMask & NSWindowStyleMaskFullScreen) [self.window toggleFullScreen:nil];
        self.label.stringValue = @"REPRODUCED. Restart this Mac now.";
        return;
    }
    if (self.game && gStop) return;
    int stuck = gStuckPid;
    if (stuck) {
        if (self.reported) return;
        self.reported = YES;
        NSString *m = [NSString stringWithFormat:@"REPRODUCED: exec of pid %d has not finished after 10 s. %@", stuck, s];
        say(m);
        self.label.stringValue = [m stringByAppendingString:@" Restart this Mac now."];
        return;
    }
    self.label.stringValue = s;
    double up = -self.start.timeIntervalSinceNow;
    if ((long)up % 10 == 0) say(s);
    if (up >= self.seconds) {
        gStop = true;
        say([@"finished, no stuck exec. " stringByAppendingString:s]);
        [NSApp terminate:nil];
    }
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        App *a = [App new];
        a.workers = (int)[d integerForKey:@"workers"];
        a.seconds = [d objectForKey:@"seconds"] ? (int)[d integerForKey:@"seconds"] : 600;
        a.interval = [d objectForKey:@"interval"] ? [d doubleForKey:@"interval"] : 3;
        a.game = [NSBundle.mainBundle.bundleIdentifier hasSuffix:@"FullScreenGame"];
        if (a.workers < 0 || a.workers > 64 || a.seconds < 1 || a.interval < 1) return 64;
        NSString *log = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/ExecRoleDeadlock.log"];
        gFlag = [log stringByAppendingString:@".stuck"];
        gLog = open(log.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = a;
        [app run];
    }
    return 0;
}
