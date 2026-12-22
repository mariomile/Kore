// A Retina screen for a Mac without one: a 1440 x 900 point virtual display at
// 2x, made the main one, kept until this process ends. The classes are
// CoreGraphics' own but not in its headers (Chromium's tests use them too).
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(strong) NSArray<CGVirtualDisplayMode *> *modes;
@property unsigned int hiDPI;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(strong) dispatch_queue_t queue;
@property(copy) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
@property(readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(void) {
  @autoreleasepool {
    CGDirectDisplayID before = CGMainDisplayID();
    CGVirtualDisplayDescriptor *descriptor = [CGVirtualDisplayDescriptor new];
    descriptor.queue = dispatch_get_main_queue();
    descriptor.name = @"Shots";
    descriptor.maxPixelsWide = 2880;
    descriptor.maxPixelsHigh = 1800;
    descriptor.sizeInMillimeters = CGSizeMake(302, 189);
    descriptor.vendorID = 0x4b52;
    descriptor.productID = 1;
    descriptor.serialNum = 1;
    CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:descriptor];
    CGVirtualDisplaySettings *settings = [CGVirtualDisplaySettings new];
    settings.hiDPI = 1;
    settings.modes = @[ [[CGVirtualDisplayMode alloc] initWithWidth:1440 height:900 refreshRate:60] ];
    BOOL applied = [display applySettings:settings];
    [NSThread sleepForTimeInterval:2];

    CGDisplayConfigRef change;
    CGBeginDisplayConfiguration(&change);
    CGConfigureDisplayOrigin(change, display.displayID, 0, 0);
    CGConfigureDisplayOrigin(change, before, 1440, 0);
    CGError placed = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
    [NSThread sleepForTimeInterval:1];
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display.displayID);
    printf("display %u applied %d placed %d main %u: %zu x %zu points, %zu x %zu pixels\n", display.displayID, applied, placed,
           CGMainDisplayID(), CGDisplayModeGetWidth(mode), CGDisplayModeGetHeight(mode), CGDisplayModeGetPixelWidth(mode),
           CGDisplayModeGetPixelHeight(mode));
    fflush(stdout);
    dispatch_main();
  }
}
