#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>

NS_ASSUME_NONNULL_BEGIN

/// Memoria donde el simulador dibuja su pantalla, o NULL si no se puede obtener.
///
/// Usa CoreSimulator, que Apple no documenta y puede cambiar con cada Xcode. Por eso se comprueba
/// cada paso y cualquier fallo devuelve NULL: quien llama debe tener otra forma de ver la pantalla.
IOSurfaceRef _Nullable CuyCopySimulatorSurface(NSString *udid, NSString *developerDir, NSString *_Nullable deviceSet) CF_RETURNS_RETAINED;

/// Cambia el teclado del simulador, como «Use the Same Keyboard Language as macOS» en el Simulador.
/// Vale un idioma, como «es», o una variante, como «es_419». NO si está apagado o este Xcode no lo permite.
BOOL CuySetSimulatorKeyboard(NSString *udid, NSString *developerDir, NSString *_Nullable deviceSet, NSString *keyboard);

typedef NS_ENUM(NSUInteger, CuyTouchPhase) { CuyTouchPhaseDown = 1, CuyTouchPhaseUp = 2, CuyTouchPhaseMove = 6 };

/// Borde físico donde empieza un gesto del sistema, como volver al inicio.
typedef NS_ENUM(NSUInteger, CuyScreenEdge) {
    CuyScreenEdgeNone = 0, CuyScreenEdgeTop = 1, CuyScreenEdgeLeft = 2, CuyScreenEdgeBottom = 3, CuyScreenEdgeRight = 4
};

typedef NS_ENUM(uint32_t, CuyButton) { CuyButtonHome = 0, CuyButtonLock = 1 };

/// Envía toques y teclas al simulador con SimulatorKit, que viene con Xcode y tampoco está documentado.
/// Si algo falta, no se crea.
@interface CuySimulatorInput : NSObject
- (nullable instancetype)initWithUDID:(NSString *)udid developerDir:(NSString *)developerDir
                            deviceSet:(NSString *_Nullable)deviceSet;
- (instancetype)init NS_UNAVAILABLE;
/// De 0 a 1, desde arriba a la izquierda.
- (void)touch:(CuyTouchPhase)phase at:(CGPoint)point edge:(CuyScreenEdge)edge;
/// Dos dedos a la vez, para pellizcar.
- (void)pinch:(CuyTouchPhase)phase first:(CGPoint)first second:(CGPoint)second;
/// Un NSEvent de tecla, pulsada o soltada.
- (void)keyEvent:(id)event;
/// NO si este Xcode no lo permite.
- (BOOL)button:(CuyButton)button down:(BOOL)down;
/// Código de la tecla según el estándar USB HID.
- (void)key:(uint32_t)usage down:(BOOL)down;
@end

NS_ASSUME_NONNULL_END
