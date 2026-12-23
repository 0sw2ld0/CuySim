#import "SimulatorScreen.h"
#import <dlfcn.h>
#import <objc/message.h>

static id Call(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static id CallWithError(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL, NSError **))objc_msgSend)(target, selector, NULL);
}

IOSurfaceRef CuyCopySimulatorSurface(NSString *udid, NSString *developerDir, NSString *deviceSet) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW);
    });
    @try {
        Class contextClass = NSClassFromString(@"SimServiceContext");
        SEL shared = NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:");
        if (![contextClass respondsToSelector:shared]) return NULL;
        id context = ((id (*)(id, SEL, NSString *, NSError **))objc_msgSend)(contextClass, shared, developerDir, NULL);
        id set = nil;
        SEL custom = NSSelectorFromString(@"deviceSetWithPath:error:");
        if (!deviceSet) set = CallWithError(context, @"defaultDeviceSetWithError:");
        else if ([context respondsToSelector:custom]) {
            set = ((id (*)(id, SEL, NSString *, NSError **))objc_msgSend)(context, custom, deviceSet, NULL);
        }
        id devices = Call(set, @"availableDevices");
        if (![devices isKindOfClass:NSArray.class]) return NULL;

        for (id device in devices) {
            if (![[Call(device, @"UDID") UUIDString] isEqualToString:udid]) continue;
            // La pantalla principal es la mayor; las demás son, por ejemplo, una salida externa.
            IOSurfaceRef best = NULL;
            for (id port in Call(Call(device, @"io"), @"ioPorts")) {
                id candidate = Call(Call(port, @"descriptor"), @"framebufferSurface");
                if (!candidate || CFGetTypeID((__bridge CFTypeRef)candidate) != IOSurfaceGetTypeID()) continue;
                IOSurfaceRef surface = (__bridge IOSurfaceRef)candidate;
                if (!best || IOSurfaceGetWidth(surface) * IOSurfaceGetHeight(surface)
                           > IOSurfaceGetWidth(best) * IOSurfaceGetHeight(best)) {
                    CFRetain(surface);
                    if (best) CFRelease(best);
                    best = surface;
                }
            }
            return best;
        }
    } @catch (NSException *exception) {
        NSLog(@"CuySim: CoreSimulator: %@", exception.reason);
    }
    return NULL;
}
