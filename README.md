# CuySim

App de Mac, gratuita y de código abierto, para acompañar al simulador de iOS: capturas con marco, comparación con el diseño y ubicación simulada. En español e inglés, sin cuenta y sin dependencias externas.

> **Versión 0.1.0, de prueba.** Comprobada con macOS 26.5 y Xcode 26.5. Con Xcode 27 y Device Hub todavía no se ha probado.

## Qué hace

**Captura**
- Imagen con o sin marco, y fondo transparente, blanco, negro o degradado.
- Video de la pantalla en MP4, sin marco. Puede mostrar dónde tocas en la ventana del Simulador, con el teléfono en vertical y sin pedir permisos.
- Barra de estado limpia (9:41) y apariencia clara u oscura.
- Todo se guarda en `~/Pictures/CuySim`. La última captura se puede copiar o arrastrar a otra app.

**Comparar**
- Carga un diseño o fija la pantalla actual para ver qué cambia.
- Tres vistas: superponer, dividir y diferencia, con el porcentaje de pantalla distinta.
- Puede ignorar la barra de estado.

**Medir**
- Reglas y cuadrícula en puntos, los mismos que usas en SwiftUI y UIKit.
- Arrastra sobre la pantalla para medir cualquier zona.
- Selector de color con lupa. Copia el color en hexadecimal, SwiftUI o UIKit.

**Ubicación**
- Elige un punto en el mapa o escribe unas coordenadas, y muévete con el joystick.
- Crea una ruta con clics o importa un GPX, y recórrela a pie, en bici o en auto.

**App**
- Abre y cierra tu app.
- Envía notificaciones push, con título y mensaje o con tu propio JSON.
- Abre enlaces de tu app y recuerda los últimos.
- Permite, deniega o restablece permisos. Apple no deja cambiar así la cámara ni las notificaciones.
- Cambia el tamaño del texto y el contraste, y añade fotos, videos y contactos.

CuySim muestra la pantalla del simulador, pero no la controla: para tocar tu app sigues usando el Simulador.

## Compilar

Necesitas macOS 14 o posterior y Xcode.

```bash
./build-app.sh
```

```bash
open CuySim.app
```

La app se firma solo para tu Mac. Para una compilación más rápida, sin Intel: `RAPIDO=1 ./build-app.sh`.

Pruebas:

```bash
swift test
```

## Desde la Terminal

La app incluye la orden `cuysim`, en `CuySim.app/Contents/Helpers/cuysim`:

```text
cuysim list
cuysim screenshot inicio.png --frame gradient
cuysim compare diseño.png --max 1 --ignore-top 7 --output diferencia.png
cuysim location set "-12.0464,-77.0428"
cuysim location route ruta.gpx --speed 1.4
cuysim location clear
cuysim apps
cuysim push com.ejemplo.miapp aviso.json
cuysim open miapp://perfil/42
cuysim permission grant photos com.ejemplo.miapp
cuysim text-size accessibility-large
cuysim live
```

`live` mide la fluidez de la vista en vivo y dice qué vía usa. `compare` termina con código 2 si la diferencia supera `--max`, así que sirve para pruebas automáticas. Con `--device <UDID>` eliges el simulador; por defecto se usa el primero encendido.

## Cómo funciona

Las capturas, los videos, los ajustes y la ubicación pasan por `simctl`, la herramienta de Apple. La vista en vivo lee la pantalla directamente de CoreSimulator, porque lanzar `simctl` en cada imagen iba a tirones. CoreSimulator no está documentado y puede cambiar con cada Xcode; si falla, CuySim vuelve a `simctl`: más lento, pero funciona.

CuySim enseña la pantalla en su propia ventana en lugar de acoplarse a la del Simulador, por lo que no pide permisos de Accesibilidad ni de Grabación de pantalla. El marco es un dibujo propio.

| Archivo | Contenido |
|---|---|
| `Sources/CuySimCore` | Simulador, marcos, comparación y rutas |
| `Sources/SimulatorScreen` | Lectura directa de la pantalla (CoreSimulator) |
| `Sources/CuySimApp` | Interfaz SwiftUI |
| `Sources/cuysim-cli` | Orden de Terminal |

Los toques salen de tus clics: mientras grabas, CuySim observa el ratón sobre la ventana del Simulador, calcula el punto de la pantalla y dibuja un círculo en el video al terminar. Ese paso tarda unos segundos y el archivo pesa más. No se ven los toques que haga un agente o una prueba automática. Con dos simuladores abiertos, deja sin tocar el que no grabas: CuySim no los distingue. Device Hub, de Xcode 27, no está contemplado.

## Licencia

[MIT](LICENSE). CuySim no tiene relación con Apple ni con RocketSim.
