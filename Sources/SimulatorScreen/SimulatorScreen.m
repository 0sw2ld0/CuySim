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

/// Puede lanzar excepciones: llámala dentro de un @try.
static id FindDevice(NSString *udid, NSString *developerDir, NSString *deviceSet) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW);
    });
    Class contextClass = NSClassFromString(@"SimServiceContext");
    SEL shared = NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:");
    if (![contextClass respondsToSelector:shared]) return nil;
    id context = ((id (*)(id, SEL, NSString *, NSError **))objc_msgSend)(contextClass, shared, developerDir, NULL);
    id set = nil;
    SEL custom = NSSelectorFromString(@"deviceSetWithPath:error:");
    if (!deviceSet) set = CallWithError(context, @"defaultDeviceSetWithError:");
    else if ([context respondsToSelector:custom]) {
        set = ((id (*)(id, SEL, NSString *, NSError **))objc_msgSend)(context, custom, deviceSet, NULL);
    }
    id devices = Call(set, @"availableDevices");
    if (![devices isKindOfClass:NSArray.class]) return nil;
    for (id device in devices) {
        if ([[Call(device, @"UDID") UUIDString] isEqualToString:udid]) return device;
    }
    return nil;
}

IOSurfaceRef CuyCopySimulatorSurface(NSString *udid, NSString *developerDir, NSString *deviceSet) {
    @try {
        // La pantalla principal es la mayor; las demás son, por ejemplo, una salida externa.
        IOSurfaceRef best = NULL;
        for (id port in Call(Call(FindDevice(udid, developerDir, deviceSet), @"io"), @"ioPorts")) {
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
    } @catch (NSException *exception) {
        NSLog(@"CuySim: CoreSimulator: %@", exception.reason);
    }
    return NULL;
}

BOOL CuySetSimulatorKeyboard(NSString *udid, NSString *developerDir, NSString *deviceSet, NSString *keyboard) {
    SEL selector = NSSelectorFromString(@"setKeyboardLanguage:error:");
    @try {
        id device = FindDevice(udid, developerDir, deviceSet);
        return [device respondsToSelector:selector]
            && ((BOOL (*)(id, SEL, NSString *, NSError **))objc_msgSend)(device, selector, keyboard, NULL);
    } @catch (NSException *exception) {
        NSLog(@"CuySim: CoreSimulator: %@", exception.reason);
        return NO;
    }
}

// Funciones de SimulatorKit que preparan cada mensaje. El que recibe el mensaje lo libera.
typedef struct Message Message;
typedef Message *(*TouchMessage)(const CGPoint *first, const CGPoint *second, uint32_t target,
                                 NSUInteger eventType, NSUInteger edge, CGSize screen);
typedef Message *(*KeyMessage)(uint32_t usage, uint32_t operation);
typedef Message *(*KeyEventMessage)(id event);
typedef Message *(*ButtonMessage)(uint32_t button, uint32_t operation, uint32_t target);

@implementation CuySimulatorInput {
    id _client;
    TouchMessage _touch;
    KeyMessage _key;
    KeyEventMessage _keyEvent;
    ButtonMessage _button;
}

- (nullable instancetype)initWithUDID:(NSString *)udid developerDir:(NSString *)developerDir deviceSet:(NSString *)deviceSet {
    if (!(self = [super init])) return nil;
    NSString *path = [developerDir stringByAppendingPathComponent:
                      @"Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit"];
    @try {
        id device = FindDevice(udid, developerDir, deviceSet);
        void *kit = device ? dlopen(path.fileSystemRepresentation, RTLD_NOW) : NULL;
        if (!kit) return nil;
        _touch = (TouchMessage)dlsym(kit, "IndigoHIDMessageForMouseNSEvent");
        _key = (KeyMessage)dlsym(kit, "IndigoHIDMessageForKeyboardArbitrary");
        _keyEvent = (KeyEventMessage)dlsym(kit, "IndigoHIDMessageForKeyboardNSEvent");
        _button = (ButtonMessage)dlsym(kit, "IndigoHIDMessageForButton");
        id client = [NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient") alloc];
        SEL start = NSSelectorFromString(@"initWithDevice:error:");
        if (!_touch || !_key || !_keyEvent || ![client respondsToSelector:start]
            || ![client respondsToSelector:NSSelectorFromString(@"sendWithMessage:freeWhenDone:completionQueue:completion:")]) return nil;
        _client = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(client, start, device, NULL);
    } @catch (NSException *exception) {
        NSLog(@"CuySim: SimulatorKit: %@", exception.reason);
        return nil;
    }
    return _client ? self : nil;
}

- (void)send:(Message *)message {
    // SimulatorKit devuelve NULL si dos movimientos llegan demasiado seguidos: se pierde ese paso, no el gesto.
    if (!message) return;
    @try {
        ((void (*)(id, SEL, Message *, BOOL, id, id))objc_msgSend)(
            _client, NSSelectorFromString(@"sendWithMessage:freeWhenDone:completionQueue:completion:"), message, YES, nil, nil);
    } @catch (NSException *exception) {
        NSLog(@"CuySim: SimulatorKit: %@", exception.reason);
    }
}

- (void)touch:(CuyTouchPhase)phase at:(CGPoint)point edge:(CuyScreenEdge)edge {
    // 0x32 es la pantalla táctil. La fase usa los números de NSEventType del ratón.
    [self send:_touch(&point, NULL, 0x32, phase, edge, CGSizeMake(1, 1))];
}

- (void)pinch:(CuyTouchPhase)phase first:(CGPoint)first second:(CGPoint)second {
    [self send:_touch(&first, &second, 0x32, phase, CuyScreenEdgeNone, CGSizeMake(1, 1))];
}

- (void)keyEvent:(id)event { [self send:_keyEvent(event)]; }

- (BOOL)button:(CuyButton)button down:(BOOL)down {
    if (!_button) return NO;
    // 0x33 son los botones físicos.
    [self send:_button(button, down ? 1 : 2, 0x33)];
    return YES;
}

- (void)key:(uint32_t)usage down:(BOOL)down { [self send:_key(usage, down ? 1 : 2)]; }

@end
