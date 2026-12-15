#import "VirtualDisplay.h"

// shortcut: CoreGraphics does not publish these interfaces, recheck after macOS updates.
@interface CGVirtualDisplayDescriptor : NSObject
@property(copy) NSString *name;
@property(strong) dispatch_queue_t queue;
@property unsigned int vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width
                       height:(unsigned int)height
                  refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(copy) NSArray *modes;
@end

@interface CGVirtualDisplay : NSObject
@property(readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static const unsigned int vendor = 0xD19A;
static const unsigned int product = 0x27E;

BOOL isToggleVirtualDisplay(CGDirectDisplayID displayID) {
    return CGDisplayVendorNumber(displayID) == vendor &&
           CGDisplayModelNumber(displayID) == product;
}

NSObject *createVirtualDisplay(CGDirectDisplayID *displayID) {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    if (![descriptorClass instancesRespondToSelector:@selector(setQueue:)] ||
        ![descriptorClass instancesRespondToSelector:@selector(setMaxPixelsWide:)] ||
        ![modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)] ||
        ![settingsClass instancesRespondToSelector:@selector(setModes:)] ||
        ![displayClass instancesRespondToSelector:@selector(initWithDescriptor:)] ||
        ![displayClass instancesRespondToSelector:@selector(applySettings:)] ||
        ![displayClass instancesRespondToSelector:@selector(displayID)]) {
        return nil;
    }

    CGVirtualDisplayDescriptor *descriptor = [descriptorClass new];
    descriptor.name = @"Écran virtuel";
    descriptor.queue = dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0);
    descriptor.vendorID = vendor;
    descriptor.productID = product;
    descriptor.serialNum = 1;
    descriptor.maxPixelsWide = 1920;
    descriptor.maxPixelsHigh = 1080;
    descriptor.sizeInMillimeters = CGSizeMake(508, 286);

    CGVirtualDisplayMode *mode = [[modeClass alloc] initWithWidth:1920 height:1080 refreshRate:60.0];
    if (!mode) return nil;

    CGVirtualDisplaySettings *settings = [settingsClass new];
    settings.modes = @[mode];
    CGVirtualDisplay *display = [[displayClass alloc] initWithDescriptor:descriptor];
    if (!display || ![display applySettings:settings] || display.displayID == 0) return nil;

    *displayID = display.displayID;
    return display;
}
