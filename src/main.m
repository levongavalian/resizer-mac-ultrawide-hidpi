// Resizer — a tiny BetterDisplay-style menu bar app for macOS.
//
//  • Lists every resolution your displays support, including ones macOS hides.
//  • "Custom resolution": any size you like (HiDPI too), done the BetterDummy way:
//    create a virtual display with that mode and mirror the real screen onto it.
//  • Remembers custom sizes per display and can open at login.

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ServiceManagement/ServiceManagement.h>
#include <math.h>
#include <signal.h>

// SMAppService (macOS 13+) is only touched after a runtime NSClassFromString check.
#pragma clang diagnostic ignored "-Wunguarded-availability"
#pragma clang diagnostic ignored "-Wunguarded-availability-new"

// ─── Private CoreGraphics API (macOS 11+) — declarations only ─────────────────
// The classes are looked up at runtime with NSClassFromString.

@interface CGVirtualDisplayDescriptor : NSObject
@property (retain, nonatomic) dispatch_queue_t queue;
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (nonatomic) CGPoint whitePoint;
@property (copy, nonatomic) void (^terminationHandler)(id, id);
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (retain, nonatomic) NSArray *modes;
@property (nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property (readonly, nonatomic) CGDirectDisplayID displayID;
@end

static const unsigned kVirtualVendor = 0xF0F0;

// ─── Display helpers ──────────────────────────────────────────────────────────

static void spin(double seconds) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static NSArray *allModes(CGDirectDisplayID d, BOOL includeHidden) {
    NSDictionary *opts = includeHidden
        ? @{ (__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES }
        : nil;
    CFArrayRef arr = CGDisplayCopyAllDisplayModes(d, (__bridge CFDictionaryRef)opts);
    return arr ? CFBridgingRelease(arr) : @[];
}

static BOOL isHiDPI(CGDisplayModeRef m) {
    return CGDisplayModeGetPixelWidth(m) > CGDisplayModeGetWidth(m);
}

static NSString *sizeKey(CGDisplayModeRef m) {
    return [NSString stringWithFormat:@"%zux%zu-%d",
            CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m), isHiDPI(m)];
}

static NSString *modeTitle(CGDisplayModeRef m) {
    NSString *t = [NSString stringWithFormat:@"%zu × %zu", CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m)];
    return isHiDPI(m) ? [t stringByAppendingString:@"   HiDPI"] : t;
}

// Exactly w x h points, matching the HiDPI filter (-1 = either). Prefers usable, HiDPI, high Hz.
static CGDisplayModeRef pickMode(NSArray *modes, int w, int h, int hidpi) {
    CGDisplayModeRef best = NULL;
    double bestScore = -1;
    for (id obj in modes) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)obj;
        if ((int)CGDisplayModeGetWidth(m) != w || (int)CGDisplayModeGetHeight(m) != h) continue;
        BOOL hi = isHiDPI(m);
        if ((hidpi == 1 && !hi) || (hidpi == 0 && hi)) continue;
        double score = CGDisplayModeGetRefreshRate(m);
        if (hi) score += 1000;
        if (CGDisplayModeIsUsableForDesktopGUI(m)) score += 10000;
        if (score > bestScore) { bestScore = score; best = m; }
    }
    return best;
}

// One entry per size (+HiDPI flag), usable for the desktop, sorted big → small.
static NSArray *collapse(NSArray *modes, double preferHz, NSSet *excludeKeys) {
    NSMutableDictionary *best = [NSMutableDictionary dictionary];
    for (id obj in modes) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)obj;
        if (!CGDisplayModeIsUsableForDesktopGUI(m)) continue;
        NSString *k = sizeKey(m);
        if ([excludeKeys containsObject:k]) continue;
        id prev = best[k];
        if (!prev) { best[k] = obj; continue; }
        CGDisplayModeRef p = (__bridge CGDisplayModeRef)prev;
        double rp = CGDisplayModeGetRefreshRate(p), rm = CGDisplayModeGetRefreshRate(m);
        BOOL mPref = fabs(rm - preferHz) < 0.6, pPref = fabs(rp - preferHz) < 0.6;
        if ((mPref && !pPref) || (mPref == pPref && rm > rp)) best[k] = obj;
    }
    return [best.allValues sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        CGDisplayModeRef x = (__bridge CGDisplayModeRef)a, y = (__bridge CGDisplayModeRef)b;
        size_t xw = CGDisplayModeGetWidth(x), yw = CGDisplayModeGetWidth(y);
        if (xw != yw) return xw > yw ? NSOrderedAscending : NSOrderedDescending;
        size_t xh = CGDisplayModeGetHeight(x), yh = CGDisplayModeGetHeight(y);
        if (xh != yh) return xh > yh ? NSOrderedAscending : NSOrderedDescending;
        if (isHiDPI(x) != isHiDPI(y)) return isHiDPI(x) ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
}

static CGError setMode(CGDirectDisplayID d, CGDisplayModeRef m, CGConfigureOption how) {
    CGDisplayConfigRef cfg;
    CGError e = CGBeginDisplayConfiguration(&cfg);
    if (e) return e;
    e = CGConfigureDisplayWithDisplayMode(cfg, d, m, NULL);
    if (e) { CGCancelDisplayConfiguration(cfg); return e; }
    return CGCompleteDisplayConfiguration(cfg, how);
}

static CGError setMirror(CGDirectDisplayID d, CGDirectDisplayID master) {
    CGDisplayConfigRef cfg;
    CGError e = CGBeginDisplayConfiguration(&cfg);
    if (e) return e;
    e = CGConfigureDisplayMirrorOfDisplay(cfg, d, master);
    if (e) { CGCancelDisplayConfiguration(cfg); return e; }
    return CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession);
}

// Stable per-monitor key (display IDs can change between reboots).
static NSString *savedKey(CGDirectDisplayID d) {
    return [NSString stringWithFormat:@"custom-%u-%u-%u",
            CGDisplayVendorNumber(d), CGDisplayModelNumber(d), CGDisplaySerialNumber(d)];
}

// ─── A running custom resolution ──────────────────────────────────────────────

@interface VirtualSession : NSObject
@property (strong) CGVirtualDisplay *display;
@property int w, h;
@property BOOL hidpi;
@end
@implementation VirtualSession
@end

// ─── App ──────────────────────────────────────────────────────────────────────

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property (strong) NSStatusItem *statusItem;
@property (strong) NSMenu *menu;
@property (strong) NSMutableDictionary<NSNumber *, VirtualSession *> *sessions;
@property (strong) NSMutableDictionary<NSNumber *, NSString *> *names;
@property (strong) NSMutableArray *signalSources;
- (BOOL)isOurVirtual:(CGDirectDisplayID)d;
- (void)restoreSaved;
@end

static void displayChanged(CGDirectDisplayID d, CGDisplayChangeSummaryFlags flags, void *info);

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.sessions = [NSMutableDictionary dictionary];
    self.names = [NSMutableDictionary dictionary];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ @"hidpi" : @YES }];

    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage *img = [NSImage imageWithSystemSymbolName:@"display" accessibilityDescription:@"Resizer"];
    if (img) { [img setTemplate:YES]; self.statusItem.button.image = img; }
    else self.statusItem.button.title = @"Resizer";
    self.menu = [[NSMenu alloc] init];
    self.menu.delegate = self;
    self.statusItem.menu = self.menu;

    // Quit cleanly (restoring displays) if we're asked to stop from outside.
    self.signalSources = [NSMutableArray array];
    int sigs[] = { SIGTERM, SIGINT, SIGHUP };
    for (int i = 0; i < 3; i++) {
        signal(sigs[i], SIG_IGN);
        dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, sigs[i], 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(src, ^{ [NSApp terminate:nil]; });
        dispatch_resume(src);
        [self.signalSources addObject:src];
    }

    CGDisplayRegisterReconfigurationCallback(displayChanged, (__bridge void *)self);

    // Re-apply remembered custom resolutions.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self restoreSaved];
    });
}

- (void)applicationWillTerminate:(NSNotification *)note {
    for (NSNumber *d in self.sessions.allKeys) [self stopVirtualOn:d.unsignedIntValue];
}

// ── Displays ──

- (BOOL)isOurVirtual:(CGDirectDisplayID)d {
    if (CGDisplayVendorNumber(d) == kVirtualVendor) return YES;
    for (VirtualSession *s in self.sessions.allValues)
        if (s.display.displayID == d) return YES;
    return NO;
}

- (NSArray<NSNumber *> *)physicalDisplays {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGGetOnlineDisplayList(16, ids, &n);
    NSMutableArray *out = [NSMutableArray array];
    for (uint32_t i = 0; i < n; i++)
        if (![self isOurVirtual:ids[i]]) [out addObject:@(ids[i])];
    return out;
}

- (NSString *)nameFor:(CGDirectDisplayID)d {
    for (NSScreen *s in NSScreen.screens) {
        NSNumber *n = s.deviceDescription[@"NSScreenNumber"];
        if (n.unsignedIntValue == d && s.localizedName.length) {
            self.names[@(d)] = s.localizedName;   // mirrored screens vanish from NSScreen, so cache
            return s.localizedName;
        }
    }
    if (self.names[@(d)]) return self.names[@(d)];
    return CGDisplayIsBuiltin(d) ? @"Built-in Display" : [NSString stringWithFormat:@"Display %u", d];
}

// Width/height ratio of the panel's native pixels.
- (double)aspectFor:(CGDirectDisplayID)d {
    size_t bw = 0, bh = 0;
    for (id obj in allModes(d, YES)) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)obj;
        if (CGDisplayModeGetPixelWidth(m) > bw) {
            bw = CGDisplayModeGetPixelWidth(m);
            bh = CGDisplayModeGetPixelHeight(m);
        }
    }
    return (bw && bh) ? (double)bw / (double)bh : 16.0 / 9.0;
}

- (int)nativeWidthFor:(CGDirectDisplayID)d {
    size_t bw = 0;
    for (id obj in allModes(d, YES))
        bw = MAX(bw, CGDisplayModeGetPixelWidth((__bridge CGDisplayModeRef)obj));
    return bw ? (int)bw : 3840;
}

// ── Monitors plugged in / unplugged / waking up ──

static void displayChanged(CGDirectDisplayID d, CGDisplayChangeSummaryFlags flags, void *info) {
    AppDelegate *me = (__bridge AppDelegate *)info;
    if (flags & kCGDisplayBeginConfigurationFlag) return;
    if (flags & kCGDisplayRemoveFlag) {
        // Ignore mirroring shuffles: only act if the monitor is really gone.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (me.sessions[@(d)] && !CGDisplayIsOnline(d)) {
                [me.sessions removeObjectForKey:@(d)];   // drop the orphaned virtual display
            }
        });
    }
    if (flags & kCGDisplayAddFlag) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([me isOurVirtual:d]) return;
            [NSObject cancelPreviousPerformRequestsWithTarget:me selector:@selector(restoreSaved) object:nil];
            [me performSelector:@selector(restoreSaved) withObject:nil afterDelay:2.0];
        });
    }
}

// ── Menu ──

- (NSMenuItem *)item:(NSString *)title action:(SEL)action rep:(id)rep {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    it.target = self;
    it.representedObject = rep;
    return it;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];

    for (NSNumber *num in [self physicalDisplays]) {
        CGDirectDisplayID d = num.unsignedIntValue;
        NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:[self nameFor:d] action:nil keyEquivalent:@""];
        header.enabled = NO;
        [menu addItem:header];
        [self addItemsForDisplay:d to:menu];
        [menu addItem:NSMenuItem.separatorItem];
    }

    Class smClass = NSClassFromString(@"SMAppService");   // macOS 13+
    if (smClass) {
        SMAppService *svc = [smClass mainAppService];
        NSMenuItem *login = [self item:@"Open at Login" action:@selector(toggleLogin:) rep:nil];
        login.state = svc.status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:login];
    }
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Resizer" action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target = NSApp;
    [menu addItem:quit];
}

- (void)addItemsForDisplay:(CGDirectDisplayID)d to:(NSMenu *)menu {
    VirtualSession *session = self.sessions[@(d)];

    NSString *currentKey = nil;
    double currentHz = 0;
    CGDisplayModeRef cur = CGDisplayCopyDisplayMode(d);
    if (cur) {
        currentKey = sizeKey(cur);
        currentHz = CGDisplayModeGetRefreshRate(cur);
        CGDisplayModeRelease(cur);
    }
    if (session) currentKey = nil;   // the real mode isn't what you're seeing

    NSArray *normal = collapse(allModes(d, NO), currentHz, nil);
    NSMutableSet *normalKeys = [NSMutableSet set];
    for (id obj in normal) [normalKeys addObject:sizeKey((__bridge CGDisplayModeRef)obj)];
    NSArray *hidden = collapse(allModes(d, YES), currentHz, normalKeys);

    // Active custom resolution
    if (session) {
        NSString *t = [NSString stringWithFormat:@"Custom: %d × %d%@", session.w, session.h, session.hidpi ? @"   HiDPI" : @""];
        NSMenuItem *on = [self item:t action:nil rep:nil];
        on.state = NSControlStateValueOn;
        [menu addItem:on];
        [menu addItem:[self item:@"Back to Normal" action:@selector(stopCustom:) rep:@(d)]];
    }

    // Standard modes
    for (id obj in normal) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)obj;
        NSMenuItem *it = [self item:modeTitle(m) action:@selector(chooseMode:) rep:@{ @"d" : @(d), @"m" : obj }];
        if ([sizeKey(m) isEqualToString:currentKey]) it.state = NSControlStateValueOn;
        [menu addItem:it];
    }

    // Hidden modes
    if (hidden.count) {
        NSMenu *sub = [[NSMenu alloc] init];
        for (id obj in hidden) {
            CGDisplayModeRef m = (__bridge CGDisplayModeRef)obj;
            NSMenuItem *it = [self item:modeTitle(m) action:@selector(chooseMode:) rep:@{ @"d" : @(d), @"m" : obj }];
            if ([sizeKey(m) isEqualToString:currentKey]) it.state = NSControlStateValueOn;
            [sub addItem:it];
        }
        NSMenuItem *more = [[NSMenuItem alloc] initWithTitle:@"More Resolutions" action:nil keyEquivalent:@""];
        more.submenu = sub;
        [menu addItem:more];
    }

    // Custom (virtual) resolutions sized to this panel's shape, up to its native width
    // (e.g. 5120×1440 and 6400×1800 on a 7680×2160 57" ultrawide).
    NSMenu *custom = [[NSMenu alloc] init];
    double aspect = [self aspectFor:d];
    int nativeW = [self nativeWidthFor:d];
    int widths[] = { 1280, 1440, 1600, 1800, 1920, 2048, 2240, 2560, 2880, 3200, 3440, 3840,
                     4480, 5120, 5760, 6400, 7680 };
    for (int i = 0; i < (int)(sizeof widths / sizeof widths[0]); i++) {
        int w = widths[i], h = ((int)lround(w / aspect)) & ~1;
        if (w > nativeW || h < 600) continue;
        NSMenuItem *it = [self item:[NSString stringWithFormat:@"%d × %d", w, h]
                             action:@selector(choosePreset:)
                                rep:@{ @"d" : @(d), @"w" : @(w), @"h" : @(h) }];
        if (session && session.w == w && session.h == h) it.state = NSControlStateValueOn;
        [custom addItem:it];
    }
    [custom addItem:NSMenuItem.separatorItem];
    [custom addItem:[self item:@"Other Size…" action:@selector(chooseOther:) rep:@(d)]];
    NSMenuItem *sharp = [self item:@"Sharp Text (HiDPI)" action:@selector(toggleHiDPI:) rep:@(d)];
    sharp.state = [NSUserDefaults.standardUserDefaults boolForKey:@"hidpi"] ? NSControlStateValueOn : NSControlStateValueOff;
    [custom addItem:sharp];

    NSMenuItem *customItem = [[NSMenuItem alloc] initWithTitle:@"Custom Resolution" action:nil keyEquivalent:@""];
    customItem.submenu = custom;
    [menu addItem:customItem];
}

// ── Actions ──

- (void)chooseMode:(NSMenuItem *)sender {
    NSDictionary *r = sender.representedObject;
    CGDirectDisplayID d = [r[@"d"] unsignedIntValue];
    CGDisplayModeRef m = (__bridge CGDisplayModeRef)r[@"m"];
    [self forgetCustomOn:d];
    if (self.sessions[@(d)]) { [self stopVirtualOn:d]; spin(0.7); }
    CGError e = setMode(d, m, kCGConfigurePermanently);
    if (e) [self alert:@"Couldn't switch resolution"
                  text:[NSString stringWithFormat:@"macOS refused this mode (error %d).", e]];
}

- (void)choosePreset:(NSMenuItem *)sender {
    NSDictionary *r = sender.representedObject;
    [self applyCustomOn:[r[@"d"] unsignedIntValue] w:[r[@"w"] intValue] h:[r[@"h"] intValue]];
}

- (void)chooseOther:(NSMenuItem *)sender {
    CGDirectDisplayID d = [sender.representedObject unsignedIntValue];
    VirtualSession *s = self.sessions[@(d)];

    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Custom Resolution";
    a.informativeText = [NSString stringWithFormat:@"Width × height for %@.", [self nameFor:d]];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 220, 24)];
    NSTextField *wf = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 95, 24)];
    NSTextField *x = [NSTextField labelWithString:@"×"];
    x.frame = NSMakeRect(102, 3, 16, 18);
    NSTextField *hf = [[NSTextField alloc] initWithFrame:NSMakeRect(122, 0, 95, 24)];
    wf.stringValue = [NSString stringWithFormat:@"%d", s ? s.w : 2560];
    hf.stringValue = [NSString stringWithFormat:@"%d", s ? s.h : 1440];
    [v addSubview:wf];
    [v addSubview:x];
    [v addSubview:hf];
    a.accessoryView = v;
    [a addButtonWithTitle:@"Apply"];
    [a addButtonWithTitle:@"Cancel"];
    a.window.initialFirstResponder = wf;

    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] != NSAlertFirstButtonReturn) return;

    int w = wf.intValue, h = hf.intValue;
    if (w < 640 || h < 400 || w > 8192 || h > 4320) {
        [self alert:@"That size won't work" text:@"Use a width from 640 to 8192 and a height from 400 to 4320."];
        return;
    }
    [self applyCustomOn:d w:w h:h];
}

- (void)toggleHiDPI:(NSMenuItem *)sender {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setBool:![ud boolForKey:@"hidpi"] forKey:@"hidpi"];
    CGDirectDisplayID d = [sender.representedObject unsignedIntValue];
    VirtualSession *s = self.sessions[@(d)];
    if (s) [self applyCustomOn:d w:s.w h:s.h];   // re-apply with the new setting
}

- (void)stopCustom:(NSMenuItem *)sender {
    CGDirectDisplayID d = [sender.representedObject unsignedIntValue];
    [self forgetCustomOn:d];
    [self stopVirtualOn:d];
}

- (void)toggleLogin:(NSMenuItem *)sender {
    Class smClass = NSClassFromString(@"SMAppService");   // macOS 13+
    if (!smClass) return;
    SMAppService *svc = [smClass mainAppService];
    NSError *err = nil;
    if (svc.status == SMAppServiceStatusEnabled) [svc unregisterAndReturnError:&err];
    else [svc registerAndReturnError:&err];
    if (svc.status == SMAppServiceStatusRequiresApproval) [smClass openSystemSettingsLoginItems];
    else if (err) [self alert:@"Couldn't change Open at Login" text:err.localizedDescription];
}

// ── Custom resolution engine ──

- (void)applyCustomOn:(CGDirectDisplayID)d w:(int)w h:(int)h {
    BOOL hi = [NSUserDefaults.standardUserDefaults boolForKey:@"hidpi"];
    NSString *err = nil;
    if ([self startVirtualOn:d w:w h:h hidpi:hi error:&err]) {
        [NSUserDefaults.standardUserDefaults setObject:@{ @"w" : @(w), @"h" : @(h), @"hidpi" : @(hi) }
                                                forKey:savedKey(d)];
    } else {
        [self alert:@"Couldn't set custom resolution" text:err ?: @"Unknown error."];
    }
}

- (void)forgetCustomOn:(CGDirectDisplayID)d {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:savedKey(d)];
}

- (void)restoreSaved {
    for (NSNumber *num in [self physicalDisplays]) {
        CGDirectDisplayID d = num.unsignedIntValue;
        NSDictionary *c = [NSUserDefaults.standardUserDefaults dictionaryForKey:savedKey(d)];
        if (!c || self.sessions[num]) continue;
        NSString *err = nil;
        [self startVirtualOn:d w:[c[@"w"] intValue] h:[c[@"h"] intValue] hidpi:[c[@"hidpi"] boolValue] error:&err];
    }
}

- (void)stopVirtualOn:(CGDirectDisplayID)d {
    if (!self.sessions[@(d)]) return;
    setMirror(d, kCGNullDirectDisplay);       // un-mirror the real screen
    [self.sessions removeObjectForKey:@(d)];  // releasing the virtual display removes it
}

- (BOOL)startVirtualOn:(CGDirectDisplayID)d w:(int)w h:(int)h hidpi:(BOOL)hi error:(NSString **)err {
    Class descClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class dispClass = NSClassFromString(@"CGVirtualDisplay");
    Class setClass  = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descClass || !dispClass || !setClass || !modeClass) {
        *err = @"Custom resolutions need macOS 11 (Big Sur) or later.";
        return NO;
    }
    if (self.sessions[@(d)]) { [self stopVirtualOn:d]; spin(0.7); }

    unsigned pw = hi ? (unsigned)w * 2 : (unsigned)w;
    unsigned ph = hi ? (unsigned)h * 2 : (unsigned)h;

    // Borrow the real panel's physical width so text size feels right.
    CGSize mm = CGDisplayScreenSize(d);
    double mmWide = mm.width > 1 ? mm.width : w * 25.4 / 110.0;

    CGVirtualDisplayDescriptor *desc = [[descClass alloc] init];
    desc.queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    desc.name = [NSString stringWithFormat:@"Resizer %d×%d", w, h];
    desc.maxPixelsWide = pw;
    desc.maxPixelsHigh = ph;
    desc.sizeInMillimeters = CGSizeMake(mmWide, mmWide * h / w);
    desc.vendorID = kVirtualVendor;
    desc.productID = 0x1234;
    desc.serialNum = ((unsigned)w << 16) | (unsigned)h;
    desc.redPrimary   = CGPointMake(0.6797, 0.3203);
    desc.greenPrimary = CGPointMake(0.2559, 0.6983);
    desc.bluePrimary  = CGPointMake(0.1494, 0.0557);
    desc.whitePoint   = CGPointMake(0.3125, 0.3291);
    __weak AppDelegate *weakSelf = self;
    desc.terminationHandler = ^(id unused, id gone) {
        dispatch_async(dispatch_get_main_queue(), ^{
            AppDelegate *me = weakSelf;
            VirtualSession *s = me.sessions[@(d)];
            if (s && (id)s.display == gone) {
                setMirror(d, kCGNullDirectDisplay);
                [me.sessions removeObjectForKey:@(d)];
            }
        });
    };

    CGVirtualDisplay *vd = [(CGVirtualDisplay *)[dispClass alloc] initWithDescriptor:desc];
    if (!vd) { *err = @"macOS wouldn't create a virtual display."; return NO; }

    // Give both the pixel size and the point size; with hiDPI=1 macOS offers
    // a w×h (points) HiDPI mode backed by 2w×2h pixels.
    CGVirtualDisplaySettings *settings = [[setClass alloc] init];
    settings.hiDPI = hi ? 1 : 0;
    NSMutableArray *vmodes = [NSMutableArray array];
    [vmodes addObject:[(CGVirtualDisplayMode *)[modeClass alloc] initWithWidth:pw height:ph refreshRate:60]];
    if (hi) [vmodes addObject:[(CGVirtualDisplayMode *)[modeClass alloc] initWithWidth:(unsigned)w height:(unsigned)h refreshRate:60]];
    settings.modes = vmodes;
    if (![vd applySettings:settings]) {
        *err = [NSString stringWithFormat:@"macOS rejected %u × %u pixels. It may be too large for this Mac — try a smaller size or turn off Sharp Text.", pw, ph];
        return NO;
    }
    CGDirectDisplayID vid = vd.displayID;

    NSArray *modes = @[];
    for (int i = 0; i < 50 && modes.count == 0; i++) {
        spin(0.1);
        modes = allModes(vid, YES);
    }
    CGDisplayModeRef m = pickMode(modes, w, h, hi ? 1 : 0);
    if (!m) {
        *err = [NSString stringWithFormat:@"The virtual display didn't offer %d × %d%@.", w, h, hi ? @" HiDPI" : @""];
        return NO;
    }

    CGError e = setMirror(d, vid);
    if (e) {
        *err = [NSString stringWithFormat:@"Couldn't mirror the screen (error %d).", e];
        return NO;
    }
    VirtualSession *s = [[VirtualSession alloc] init];
    s.display = vd;
    s.w = w;
    s.h = h;
    s.hidpi = hi;
    self.sessions[@(d)] = s;

    spin(0.5);
    setMode(vid, m, kCGConfigureForSession);
    return YES;
}

- (void)alert:(NSString *)title text:(NSString *)text {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = title;
    a.informativeText = text;
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
