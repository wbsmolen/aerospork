// usage: vdisp <x> <y> [serialHex]: a virtual 1920x1080 display with a fixed vendor, product and serial (so a stable
// UUID), placed at x,y. Prints "display <id> uuid <uuid> at <x>,<y> ..." once placed, and lives until SIGTERM or SIGINT.
// Another serial gives another UUID, named "Other Panel". script/e2e/lib.sh builds it into .debug/e2e/.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ColorSync/ColorSync.h>
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsHigh, maxPixelsWide, serialNum, productID, vendorID;
@property(nonatomic) CGSize sizeInMillimeters;
@property(copy, nonatomic) void (^terminationHandler)(id, id);
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(retain, nonatomic) NSArray *modes;
@property(nonatomic) unsigned int hiDPI;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@property(readonly, nonatomic) unsigned int displayID;
@end
static void stop(int s) { exit(0); }
int main(int argc, char **argv) { @autoreleasepool {
    int x = argc > 1 ? atoi(argv[1]) : 3000, y = argc > 2 ? atoi(argv[2]) : 0;
    signal(SIGTERM, stop); signal(SIGINT, stop);
    CGVirtualDisplayDescriptor *d = [CGVirtualDisplayDescriptor new];
    d.queue = dispatch_get_main_queue(); d.name = @"Probe Panel";
    d.maxPixelsWide = 1920; d.maxPixelsHigh = 1080; d.sizeInMillimeters = CGSizeMake(600, 340);
    d.vendorID = 0x1234; d.productID = 0x5678; d.serialNum = argc > 3 ? (unsigned)strtoul(argv[3], 0, 16) : 0x9ABC; if (argc > 3) d.name = @"Other Panel";
    d.terminationHandler = ^(id a, id b) { exit(0); };
    CGVirtualDisplay *v = [[CGVirtualDisplay alloc] initWithDescriptor:d];
    CGVirtualDisplaySettings *s = [CGVirtualDisplaySettings new];
    s.hiDPI = 0; s.modes = @[[[CGVirtualDisplayMode alloc] initWithWidth:1920 height:1080 refreshRate:60]];
    if (![v applySettings:s]) { fprintf(stderr, "applySettings failed\n"); return 1; }
    CGDirectDisplayID id_ = v.displayID;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CGDisplayConfigRef c; CGBeginDisplayConfiguration(&c);
        CGConfigureDisplayOrigin(c, id_, x, y);
        CGError e = CGCompleteDisplayConfiguration(c, kCGConfigureForSession);
        CFUUIDRef u = CGDisplayCreateUUIDFromDisplayID(id_);
        CFStringRef us = u ? CFUUIDCreateString(NULL, u) : CFSTR("?");
        CGRect b = CGDisplayBounds(id_);
        printf("display %u uuid %s at %.0f,%.0f (config err %d)\n", id_, [(__bridge NSString *)us UTF8String], b.origin.x, b.origin.y, e);
        fflush(stdout);
    });
    dispatch_main();
} }
