#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>

NS_ASSUME_NONNULL_BEGIN

/// Memoria donde el simulador dibuja su pantalla, o NULL si no se puede obtener.
///
/// Usa CoreSimulator, que Apple no documenta y puede cambiar con cada Xcode. Por eso se comprueba
/// cada paso y cualquier fallo devuelve NULL: quien llama debe tener otra forma de ver la pantalla.
IOSurfaceRef _Nullable CuyCopySimulatorSurface(NSString *udid, NSString *developerDir, NSString *_Nullable deviceSet) CF_RETURNS_RETAINED;

NS_ASSUME_NONNULL_END
