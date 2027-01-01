#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <math.h>
#import <stdatomic.h>
#import <string.h>
#import <sys/resource.h>

typedef struct {
    uint64_t rss_bytes;
    uint64_t phys_footprint;
    uint64_t max_rss_bytes;
    uint64_t peak_phys_footprint;
    uint64_t internal_bytes;
    uint64_t external_bytes;
    uint64_t compressed_bytes;
} WaddlyMemInfo;

void waddly_mem_snapshot(WaddlyMemInfo *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    mach_task_basic_info_data_t basic;
    mach_msg_type_number_t basic_count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&basic, &basic_count) == KERN_SUCCESS) {
        out->rss_bytes = basic.resident_size;
    }
    task_vm_info_data_t vm;
    mach_msg_type_number_t vm_count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &vm_count) == KERN_SUCCESS) {
        out->phys_footprint = vm.phys_footprint;
        out->peak_phys_footprint = vm.ledger_phys_footprint_peak;
        out->internal_bytes = vm.internal;
        out->external_bytes = vm.external;
        out->compressed_bytes = vm.compressed;
    }
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) == 0) {
        out->max_rss_bytes = (uint64_t)usage.ru_maxrss;
    }
}

@interface WaddlyPetView : NSView
@end
@implementation WaddlyPetView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)mouseDown:(NSEvent *)event { [self.window performWindowDragWithEvent:event]; }
@end

static NSApplication *g_app;
static NSPanel *g_panel;
static NSView *g_view;
static NSStatusItem *g_status_item;
static NSMenuItem *g_pause_item;
static NSMenuItem *g_status_label;
static id g_menu_target;
static CGImageRef g_frames[9];
static CGColorSpaceRef g_color_space;
static CFMachPortRef g_tap;
static CFRunLoopSourceRef g_tap_source;
static _Atomic uint32_t g_other_keys;
static _Atomic uint32_t g_enter_keys;
static _Atomic uint32_t g_pause_events;
static _Atomic uint32_t g_quit_events;
static BOOL g_paused;

@interface WaddlyMenuTarget : NSObject
- (void)togglePause:(id)sender;
- (void)copyPrompt:(id)sender;
- (void)quitApp:(id)sender;
@end
@implementation WaddlyMenuTarget
- (void)togglePause:(id)sender {
    (void)sender;
    g_paused = !g_paused;
    g_pause_item.title = g_paused ? @"Resume" : @"Pause";
    g_status_label.title = g_paused ? @"Status: Paused" : @"Status: Running";
    atomic_fetch_add(&g_pause_events, 1);
}
- (void)copyPrompt:(id)sender {
    (void)sender;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:@"Draw a cute desktop pet character as a transparent 3x3 animation sprite sheet." forType:NSPasteboardTypeString];
}
- (void)quitApp:(id)sender {
    (void)sender;
    atomic_fetch_add(&g_quit_events, 1);
}
@end

int32_t waddly_gui_init(uint32_t cell_w, uint32_t cell_h, uint32_t pet_size_pt) {
    (void)cell_w;
    (void)cell_h;
    if (g_panel) return 0;
    @autoreleasepool {
        g_app = [NSApplication sharedApplication];
        [g_app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [g_app finishLaunching];

        CGFloat size = (CGFloat)(pet_size_pt > 0 ? pet_size_pt : 128u);
        NSScreen *screen = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
        NSRect visible = screen ? screen.visibleFrame : NSMakeRect(0.0, 0.0, 1440.0, 900.0);
        NSRect frame = NSMakeRect(NSMaxX(visible) - size - 24.0, NSMinY(visible) + 24.0, size, size);
        g_panel = [[NSPanel alloc] initWithContentRect:frame
                                             styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
        g_panel.level = NSFloatingWindowLevel;
        g_panel.opaque = NO;
        g_panel.backgroundColor = [NSColor clearColor];
        g_panel.hasShadow = NO;
        g_panel.hidesOnDeactivate = NO;
        g_panel.movableByWindowBackground = YES;
        g_panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;

        g_view = [[WaddlyPetView alloc] initWithFrame:NSMakeRect(0.0, 0.0, size, size)];
        g_view.wantsLayer = YES;
        g_view.layer.contentsGravity = kCAGravityResizeAspect;
        g_view.layer.magnificationFilter = kCAFilterNearest;
        g_view.layer.minificationFilter = kCAFilterNearest;
        g_view.layer.backgroundColor = [NSColor clearColor].CGColor;
        g_panel.contentView = g_view;
        [g_panel orderFrontRegardless];

        g_color_space = CGColorSpaceCreateDeviceRGB();

        g_status_item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
        g_status_item.button.title = @"W";
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Waddly"];
        g_status_label = [[NSMenuItem alloc] initWithTitle:@"Status: Running" action:nil keyEquivalent:@""];
        g_status_label.enabled = NO;
        [menu addItem:g_status_label];
        WaddlyMenuTarget *target = [[WaddlyMenuTarget alloc] init];
        g_menu_target = target;
        g_pause_item = [[NSMenuItem alloc] initWithTitle:@"Pause" action:@selector(togglePause:) keyEquivalent:@""];
        g_pause_item.target = target;
        [menu addItem:g_pause_item];
        NSMenuItem *copy_item = [[NSMenuItem alloc] initWithTitle:@"Copy Prompt" action:@selector(copyPrompt:) keyEquivalent:@""];
        copy_item.target = target;
        [menu addItem:copy_item];
        NSMenuItem *quit_item = [[NSMenuItem alloc] initWithTitle:@"Quit" action:@selector(quitApp:) keyEquivalent:@""];
        quit_item.target = target;
        [menu addItem:quit_item];
        g_status_item.menu = menu;
    }
    return 1;
}

static void waddly_release_cfdata(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    if (info) CFRelease((CFTypeRef)info);
}

int32_t waddly_gui_upload_frame(uint32_t slot, const uint8_t *rgba, size_t len, uint32_t w, uint32_t h) {
    if (slot >= 9 || !rgba || w == 0 || h == 0) return 0;
    size_t expected = (size_t)w * (size_t)h * 4u;
    if (len < expected) return 0;
    @autoreleasepool {
        if (!g_color_space) g_color_space = CGColorSpaceCreateDeviceRGB();
        CFDataRef data = CFDataCreate(kCFAllocatorDefault, rgba, (CFIndex)expected);
        if (!data) return 0;
        CGDataProviderRef provider = CGDataProviderCreateWithData((void *)data, CFDataGetBytePtr(data), expected, waddly_release_cfdata);
        if (!provider) {
            CFRelease(data);
            return 0;
        }
        CGImageRef image = CGImageCreate((size_t)w, (size_t)h, 8, 32, (size_t)w * 4u, g_color_space,
                                         (CGBitmapInfo)(kCGImageAlphaLast | kCGBitmapByteOrder32Big),
                                         provider, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(provider);
        if (!image) return 0;
        if (g_frames[slot]) CGImageRelease(g_frames[slot]);
        g_frames[slot] = image;
    }
    return 1;
}

void waddly_gui_show_slot(uint32_t slot, int32_t effect_kind, double amplitude) {
    if (!g_view || slot >= 9 || !g_frames[slot]) return;
    @autoreleasepool {
        CALayer *layer = g_view.layer;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        layer.contents = (__bridge id)g_frames[slot];
        [CATransaction commit];

        if (effect_kind == 5) {
            [layer removeAllAnimations];
            return;
        }
        if (effect_kind == 0) return;

        NSArray<NSString *> *keys = @[@"type-bounce", @"enter-impact", @"idle-breathe", @"sleep-breathe"];
        for (NSString *key in keys) [layer removeAnimationForKey:key];

        CAAnimation *animation = nil;
        NSString *animation_key = nil;
        if (effect_kind == 1) {
            CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
            a.fromValue = @0.0;
            a.toValue = @(-amplitude);
            a.duration = 0.09;
            a.autoreverses = YES;
            a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            animation = a;
            animation_key = @"type-bounce";
        } else if (effect_kind == 2) {
            CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
            a.values = @[@1.0, @1.12, @0.96, @1.0];
            a.duration = 0.32;
            a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            animation = a;
            animation_key = @"enter-impact";
        } else if (effect_kind == 3) {
            CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
            a.fromValue = @1.0;
            a.toValue = @1.02;
            a.duration = 1.6;
            a.autoreverses = YES;
            a.repeatCount = INFINITY;
            a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            animation = a;
            animation_key = @"idle-breathe";
        } else if (effect_kind == 4) {
            CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
            a.fromValue = @1.0;
            a.toValue = @1.03;
            a.duration = 2.2;
            a.autoreverses = YES;
            a.repeatCount = INFINITY;
            a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            animation = a;
            animation_key = @"sleep-breathe";
        }
        if (animation && animation_key) [layer addAnimation:animation forKey:animation_key];
    }
}

static CGEventRef waddly_tap_callback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
    (void)proxy;
    (void)info;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (g_tap) CGEventTapEnable(g_tap, true);
        return event;
    }
    if (type == kCGEventKeyDown) {
        int64_t key_code = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        if (key_code == 36 || key_code == 76) {
            atomic_fetch_add(&g_enter_keys, 1);
        } else {
            atomic_fetch_add(&g_other_keys, 1);
        }
    }
    return event;
}

int32_t waddly_gui_start_event_tap(void) {
    if (g_tap && CGEventTapIsEnabled(g_tap)) return 1;
    if (!CGPreflightListenEventAccess()) CGRequestListenEventAccess();
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown);
    g_tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
                             mask, waddly_tap_callback, NULL);
    if (!g_tap) return 0;
    g_tap_source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, g_tap, 0);
    if (!g_tap_source) {
        CFMachPortInvalidate(g_tap);
        CFRelease(g_tap);
        g_tap = NULL;
        return 0;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), g_tap_source, kCFRunLoopCommonModes);
    CGEventTapEnable(g_tap, true);
    return CGEventTapIsEnabled(g_tap) ? 1 : 0;
}

static bool waddly_pop_one(_Atomic uint32_t *counter) {
    uint32_t value = atomic_load(counter);
    while (value > 0) {
        if (atomic_compare_exchange_weak(counter, &value, value - 1)) return true;
    }
    return false;
}

uint32_t waddly_gui_poll_event(void) {
    if (atomic_exchange(&g_quit_events, 0) > 0) return 4;
    if (atomic_exchange(&g_pause_events, 0) > 0) return 3;
    if (waddly_pop_one(&g_enter_keys)) return 2;
    if (waddly_pop_one(&g_other_keys)) return 1;
    return 0;
}

void waddly_gui_pump(double timeout_sec) {
    if (!g_app) return;
    @autoreleasepool {
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:(timeout_sec > 0.0 ? timeout_sec : 0.0)];
        NSEvent *event = [g_app nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [g_app sendEvent:event];
    }
}

void waddly_gui_shutdown(void) {
    if (g_tap_source) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), g_tap_source, kCFRunLoopCommonModes);
        CFRunLoopSourceInvalidate(g_tap_source);
        CFRelease(g_tap_source);
        g_tap_source = NULL;
    }
    if (g_tap) {
        CGEventTapEnable(g_tap, false);
        CFMachPortInvalidate(g_tap);
        CFRelease(g_tap);
        g_tap = NULL;
    }
    for (uint32_t i = 0; i < 9; i++) {
        if (g_frames[i]) {
            CGImageRelease(g_frames[i]);
            g_frames[i] = NULL;
        }
    }
    if (g_color_space) {
        CGColorSpaceRelease(g_color_space);
        g_color_space = NULL;
    }
    @autoreleasepool {
        if (g_status_item) {
            [[NSStatusBar systemStatusBar] removeStatusItem:g_status_item];
            g_status_item = nil;
        }
        if (g_panel) {
            [g_panel orderOut:nil];
            g_panel.contentView = nil;
            g_panel = nil;
        }
        g_view = nil;
        g_pause_item = nil;
        g_status_label = nil;
        g_menu_target = nil;
    }
    g_app = nil;
    g_paused = NO;
    atomic_store(&g_other_keys, 0);
    atomic_store(&g_enter_keys, 0);
    atomic_store(&g_pause_events, 0);
    atomic_store(&g_quit_events, 0);
}
