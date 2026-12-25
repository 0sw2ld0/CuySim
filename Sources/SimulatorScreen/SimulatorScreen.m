#import "SimulatorScreen.h"
#import <AppKit/NSAccessibility.h>
#import <dlfcn.h>
#import <mach/mach.h>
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

static NSUInteger Orientation(id screen) {
    id properties = Call(screen, @"screenProperties");
    SEL selector = NSSelectorFromString(@"uiOrientation");
    if (![properties respondsToSelector:selector]) return 0;
    return ((uint32_t (*)(id, SEL))objc_msgSend)(properties, selector);
}

IOSurfaceRef CuyCopySimulatorSurface(NSString *udid, NSString *developerDir, NSString *deviceSet, NSUInteger *orientation) {
    @try {
        // La pantalla principal es la mayor; las demás son, por ejemplo, una salida externa.
        IOSurfaceRef best = NULL;
        id screen = nil;
        for (id port in Call(Call(FindDevice(udid, developerDir, deviceSet), @"io"), @"ioPorts")) {
            id descriptor = Call(port, @"descriptor");
            id candidate = Call(descriptor, @"framebufferSurface");
            if (!candidate || CFGetTypeID((__bridge CFTypeRef)candidate) != IOSurfaceGetTypeID()) continue;
            IOSurfaceRef surface = (__bridge IOSurfaceRef)candidate;
            if (!best || IOSurfaceGetWidth(surface) * IOSurfaceGetHeight(surface)
                       > IOSurfaceGetWidth(best) * IOSurfaceGetHeight(best)) {
                CFRetain(surface);
                if (best) CFRelease(best);
                best = surface;
                screen = descriptor;
            }
        }
        if (orientation) *orientation = Orientation(screen);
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

BOOL CuyRotateSimulator(NSString *udid, NSString *developerDir, NSString *deviceSet, uint32_t orientation) {
    SEL lookup = NSSelectorFromString(@"lookup:error:");
    mach_port_t port = MACH_PORT_NULL;
    @try {
        id device = FindDevice(udid, developerDir, deviceSet);
        if (![device respondsToSelector:lookup]) return NO;
        port = ((mach_port_t (*)(id, SEL, NSString *, NSError **))objc_msgSend)(device, lookup, @"PurpleWorkspacePort", NULL);
    } @catch (NSException *exception) {
        NSLog(@"CuySim: CoreSimulator: %@", exception.reason);
        return NO;
    }
    if (!MACH_PORT_VALID(port)) return NO;
    // Un GSEvent de tipo 50, «el dispositivo giró», igual que lo manda Simulator.app.
    struct { mach_msg_header_t header; uint32_t type; uint8_t record[44]; uint32_t size; uint32_t orientation; uint8_t rest[28]; } event = {0};
    _Static_assert(offsetof(typeof(event), type) == 0x18 && offsetof(typeof(event), size) == 0x48, "GSEvent");
    event.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    event.header.msgh_size = 108;
    event.header.msgh_remote_port = port;
    event.header.msgh_id = 0x7B;
    event.type = 50 | 0x20000;
    event.size = sizeof(event.orientation);
    event.orientation = orientation;
    kern_return_t sent = mach_msg(&event.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, event.header.msgh_size, 0, MACH_PORT_NULL, 1000, MACH_PORT_NULL);
    mach_port_deallocate(mach_task_self(), port);
    return sent == KERN_SUCCESS;
}

BOOL CuySimulateMemoryWarning(NSString *udid, NSString *developerDir, NSString *deviceSet) {
    SEL selector = NSSelectorFromString(@"simulateMemoryWarning");
    @try {
        id device = FindDevice(udid, developerDir, deviceSet);
        if (![device respondsToSelector:selector]) return NO;
        ((void (*)(id, SEL))objc_msgSend)(device, selector);
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"CuySim: CoreSimulator: %@", exception.reason);
        return NO;
    }
}

/// Lleva las preguntas del traductor de macOS al simulador. Hay uno para todos: cada lectura se distingue por su token.
@interface CuyAccessibilityBridge : NSObject
@property (class, readonly) CuyAccessibilityBridge *shared;
@end

@implementation CuyAccessibilityBridge {
    NSMutableDictionary<NSString *, id> *_devices;
}

+ (CuyAccessibilityBridge *)shared {
    static CuyAccessibilityBridge *bridge;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        bridge = [CuyAccessibilityBridge new];
        bridge->_devices = [NSMutableDictionary new];
    });
    return bridge;
}

- (void)setDevice:(id)device forToken:(NSString *)token { @synchronized (self) { _devices[token] = device; } }

- (id)accessibilityTranslationDelegateBridgeCallbackWithToken:(NSString *)token {
    id device;
    @synchronized (self) { device = _devices[token]; }
    SEL send = NSSelectorFromString(@"sendAccessibilityRequestAsync:completionQueue:completionHandler:");
    return [^id(id request) {
        __block id answer = nil;
        if ([device respondsToSelector:send]) {
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            ((void (*)(id, SEL, id, dispatch_queue_t, void (^)(id)))objc_msgSend)(
                device, send, request, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(id response) {
                    @synchronized (done) { answer = response; }
                    dispatch_semaphore_signal(done);
                });
            // Una app bloqueada no contesta: se sigue sin su respuesta.
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC));
            @synchronized (done) { if (answer) return answer; }
        }
        return Call(NSClassFromString(@"AXPTranslatorResponse"), @"emptyResponse");
    } copy];
}

- (CGRect)accessibilityTranslationConvertPlatformFrameToSystem:(CGRect)rect withToken:(NSString *)token { return rect; }
- (id)accessibilityTranslationRootParentWithToken:(NSString *)token { return nil; }

@end

static void ReadElement(id element, NSUInteger depth, NSString *token, NSDate *limit, NSMutableArray *found) {
    // Un árbol enorme o que se contiene a sí mismo no debe colgar la lectura.
    if (depth > 60 || found.count >= 3000 || limit.timeIntervalSinceNow < 0) return;
    SEL setToken = NSSelectorFromString(@"setBridgeDelegateToken:");
    id translation = Call(element, @"translation");
    if ([translation respondsToSelector:setToken]) ((void (*)(id, SEL, id))objc_msgSend)(translation, setToken, token);

    NSMutableDictionary *entry = [NSMutableDictionary new];
    entry[@"depth"] = @(depth);
    if ([element respondsToSelector:@selector(accessibilityFrame)]) entry[@"frame"] = [NSValue valueWithRect:[element accessibilityFrame]];
    for (NSArray<NSString *> *pair in @[@[@"role", @"accessibilityRole"], @[@"subrole", @"accessibilitySubrole"],
                                        @[@"label", @"accessibilityLabel"], @[@"value", @"accessibilityValue"],
                                        @[@"identifier", @"accessibilityIdentifier"], @[@"hint", @"accessibilityHelp"]]) {
        id value = Call(element, pair[1]);
        if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
        if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
        if ([value isKindOfClass:NSString.class]) entry[pair[0]] = value;
    }
    for (NSArray<NSString *> *pair in @[@[@"enabled", @"isAccessibilityEnabled"], @[@"selected", @"isAccessibilitySelected"]]) {
        SEL selector = NSSelectorFromString(pair[1]);
        if ([element respondsToSelector:selector]) entry[pair[0]] = @(((BOOL (*)(id, SEL))objc_msgSend)(element, selector));
    }
    [found addObject:entry];
    id children = Call(element, @"accessibilityChildren");
    if (![children isKindOfClass:NSArray.class]) return;
    for (id child in children) ReadElement(child, depth + 1, token, limit, found);
}

NSArray<NSDictionary<NSString *, id> *> *CuyReadSimulatorElements(NSString *udid, NSString *developerDir, NSString *deviceSet) {
    static dispatch_once_t once;
    static id translator;
    // El traductor es uno para todo el proceso y no admite dos lecturas a la vez.
    static NSObject *turn;
    dispatch_once(&once, ^{
        turn = [NSObject new];
        dlopen("/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation", RTLD_NOW);
        translator = Call(NSClassFromString(@"AXPTranslator"), @"sharedInstance");
        SEL delegate = NSSelectorFromString(@"setBridgeTokenDelegate:"), tokens = NSSelectorFromString(@"setSupportsDelegateTokens:");
        SEL enable = NSSelectorFromString(@"setAccessibilityEnabled:");
        for (NSString *name in @[@"setBridgeTokenDelegate:", @"setSupportsDelegateTokens:", @"setAccessibilityEnabled:",
                                 @"frontmostApplicationWithDisplayId:bridgeDelegateToken:", @"macPlatformElementFromTranslation:"]) {
            if (![translator respondsToSelector:NSSelectorFromString(name)]) { translator = nil; return; }
        }
        ((void (*)(id, SEL, id))objc_msgSend)(translator, delegate, CuyAccessibilityBridge.shared);
        ((void (*)(id, SEL, BOOL))objc_msgSend)(translator, tokens, YES);
        ((void (*)(id, SEL, BOOL))objc_msgSend)(translator, enable, YES);
    });
    if (!translator) return nil;
    @synchronized (turn) {
        NSString *token = NSUUID.UUID.UUIDString;
        @try {
            id device = FindDevice(udid, developerDir, deviceSet);
            if (![device respondsToSelector:NSSelectorFromString(@"sendAccessibilityRequestAsync:completionQueue:completionHandler:")]) return nil;
            [CuyAccessibilityBridge.shared setDevice:device forToken:token];
            id app = ((id (*)(id, SEL, uint32_t, id))objc_msgSend)(
                translator, NSSelectorFromString(@"frontmostApplicationWithDisplayId:bridgeDelegateToken:"), 0, token);
            if (!app) return nil;
            ((void (*)(id, SEL, id))objc_msgSend)(app, NSSelectorFromString(@"setBridgeDelegateToken:"), token);
            id root = ((id (*)(id, SEL, id))objc_msgSend)(translator, NSSelectorFromString(@"macPlatformElementFromTranslation:"), app);
            if (!root) return nil;
            NSMutableArray *found = [NSMutableArray new];
            ReadElement(root, 0, token, [NSDate dateWithTimeIntervalSinceNow:15], found);
            return found;
        } @catch (NSException *exception) {
            NSLog(@"CuySim: accesibilidad: %@", exception.reason);
            return nil;
        } @finally {
            [CuyAccessibilityBridge.shared setDevice:nil forToken:token];
        }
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
