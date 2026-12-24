#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#include "vdisplay_bridge.h"

// Private CoreGraphics classes (macOS 11+). Declared only so we can send them messages;
// the classes are looked up at run time, so nothing breaks at link time if Apple renames them.
@class CGVirtualDisplay;

@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int vendorID;
@property(copy, nonatomic) void (^terminationHandler)(id, id);
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(CGFloat)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(retain, nonatomic) NSArray *modes;
@property(nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static NSMutableDictionary<NSNumber *, id> *gDisplays;

int vd_supported(void) {
    return NSClassFromString(@"CGVirtualDisplay") && NSClassFromString(@"CGVirtualDisplayDescriptor") &&
           NSClassFromString(@"CGVirtualDisplayMode") && NSClassFromString(@"CGVirtualDisplaySettings");
}

static CGVirtualDisplaySettings *MakeSettings(int w, int h, double hz, int hidpi) {
    CGVirtualDisplaySettings *s = [[NSClassFromString(@"CGVirtualDisplaySettings") alloc] init];
    s.hiDPI = hidpi ? 1 : 0;
    NSMutableArray *modes = [NSMutableArray array];
    [modes addObject:[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:hz]];
    s.modes = modes;
    return s;
}

uint32_t vd_create(const char *name, int w, int h, double hz, int hidpi, uint32_t serial) {
    if (!vd_supported() || w < 320 || h < 240) return 0;
    __block uint32_t result = 0;
    void (^work)(void) = ^{
        CGVirtualDisplayDescriptor *d = [[NSClassFromString(@"CGVirtualDisplayDescriptor") alloc] init];
        d.queue = dispatch_get_main_queue();
        d.name = [NSString stringWithUTF8String:(name && *name) ? name : "NDI Capture Display"];
        d.maxPixelsWide = (unsigned)(hidpi ? w * 2 : w);
        d.maxPixelsHigh = (unsigned)(hidpi ? h * 2 : h);
        // Physical size: about a 24–27" panel for 1080p, so macOS picks a sane default scale.
        d.sizeInMillimeters = CGSizeMake(w * 0.311, h * 0.311);
        d.vendorID = 0x4E44;      // "ND"
        d.productID = 0x4943;     // "IC"
        d.serialNum = serial ? serial : 1;
        d.terminationHandler = ^(id a, id b) { (void)a; (void)b; };
        CGVirtualDisplay *disp = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
        if (!disp) return;
        if (![disp applySettings:MakeSettings(w, h, hz, hidpi)]) return;
        if (!gDisplays) gDisplays = [NSMutableDictionary dictionary];
        result = disp.displayID;
        if (result) gDisplays[@(result)] = disp;   // keep it alive
    };
    if ([NSThread isMainThread]) work();
    else dispatch_sync(dispatch_get_main_queue(), work);
    return result;
}

int vd_apply(uint32_t displayID, int w, int h, double hz, int hidpi) {
    CGVirtualDisplay *disp = gDisplays[@(displayID)];
    if (!disp) return 0;
    return [disp applySettings:MakeSettings(w, h, hz, hidpi)] ? 1 : 0;
}

int vd_place(uint32_t displayID, int pos) {
    // pos: 0 right, 1 left, 2 top, 3 bottom, 4 top-left, 5 top-right, 6 bottom-left, 7 bottom-right —
    // outside everything else that's connected, lined up with the main display.
    CGDirectDisplayID ids[32];
    uint32_t n = 0;
    if (CGGetActiveDisplayList(32, ids, &n) != kCGErrorSuccess) return 0;
    CGRect me = CGDisplayBounds(displayID);
    CGRect main = CGDisplayBounds(CGMainDisplayID());
    double minX = main.origin.x, maxX = CGRectGetMaxX(main), minY = main.origin.y, maxY = CGRectGetMaxY(main);
    for (uint32_t i = 0; i < n; i++) {
        if (ids[i] == displayID) continue;
        CGRect r = CGDisplayBounds(ids[i]);
        minX = MIN(minX, r.origin.x);
        maxX = MAX(maxX, CGRectGetMaxX(r));
        minY = MIN(minY, r.origin.y);
        maxY = MAX(maxY, CGRectGetMaxY(r));
    }
    double w = me.size.width, h = me.size.height;
    double x = main.origin.x, y = main.origin.y;
    switch (pos) {
    case 1: x = minX - w; break;
    case 2: x = main.origin.x + (main.size.width - w) / 2; y = minY - h; break;
    case 3: x = main.origin.x + (main.size.width - w) / 2; y = maxY; break;
    case 4: x = minX - w; y = minY - h; break;
    case 5: x = maxX; y = minY - h; break;
    case 6: x = minX - w; y = maxY; break;
    case 7: x = maxX; y = maxY; break;
    default: x = maxX; break;
    }
    CGDisplayConfigRef cfg;
    if (CGBeginDisplayConfiguration(&cfg) != kCGErrorSuccess) return 0;
    CGConfigureDisplayOrigin(cfg, displayID, (int32_t)x, (int32_t)y);
    return CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession) == kCGErrorSuccess;
}

void vd_destroy(uint32_t displayID) {
    void (^work)(void) = ^{ [gDisplays removeObjectForKey:@(displayID)]; };   // releasing it removes the display
    if ([NSThread isMainThread]) work();
    else dispatch_sync(dispatch_get_main_queue(), work);
}
