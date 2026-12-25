# CuySim

[English](README.md) · **Español**

App de Mac, gratuita y de código abierto, para acompañar al simulador de iOS: capturas y videos con marco, comparación con el diseño, medidas, revisión de accesibilidad, ubicación simulada y los datos guardados de tu app. En español e inglés, sin cuenta y sin dependencias externas.

![CuySim mostrando un simulador, con la pestaña Captura abierta](docs/images/es-captura.webp)

> **Versión 0.2.0, de prueba.** Comprobada con macOS 26.5 y Xcode 26.5. Con Xcode 27 y Device Hub todavía no se ha probado.

## Instalar

1. Descarga `CuySim-0.2.0.dmg` desde [Releases](https://github.com/0sw2ld0/CuySim/releases).
2. Ábrelo y arrastra CuySim a Aplicaciones.
3. Ten instalado Xcode, con al menos un simulador de iOS.

La app está firmada y notarizada por Apple, y funciona en Mac con chip de Apple o Intel. Pide macOS 14 o posterior. Para comprobar la descarga, compara su huella con la que aparece en la página de la versión:

```bash
shasum -a 256 ~/Downloads/CuySim-0.2.0.dmg
```

También puedes [compilarla tú](#compilar).

## Qué hace

| Comparar con el diseño | Medir |
|---|---|
| ![Dos versiones de una pantalla superpuestas](docs/images/es-comparar.webp) | ![Reglas, medidas y selector de color](docs/images/es-medir.webp) |
| **Ubicación** | **App** |
| ![Mapa con una ruta](docs/images/es-ubicacion.webp) | ![Notificaciones, enlaces y permisos](docs/images/es-app.webp) |


**Captura**
- Imagen con o sin marco, y fondo transparente, blanco, negro o degradado.
- Video de la pantalla en MP4, con el marco y el fondo o sin ellos. Puede mostrar dónde tocas, sin pedir permisos: en CuySim, o en la ventana del Simulador con el teléfono en vertical. No graba el sonido.
- Medidas de App Store para iPhone y iPad, en capturas y videos. Los videos llevan también las 30 imágenes por segundo y la pista de sonido que pide App Store Connect, en silencio.
- Recorta el video y guárdalo en MP4 o en GIF. El original no se toca.
- Barra de estado limpia (9:41) o a tu medida: hora, batería, red, Wi-Fi, cobertura y operador. Un botón la devuelve a la normalidad.
- Apariencia clara u oscura.
- Todo se guarda en `~/Pictures/CuySim`. La última captura se puede copiar o arrastrar a otra app.

![Demostración grabada y convertida en GIF con CuySim](docs/images/demo-es.gif)

**Comparar**
- Carga un diseño o fija la pantalla actual para ver qué cambia.
- Tres vistas: superponer, dividir y diferencia, con el porcentaje de pantalla distinta.
- Puede ignorar la barra de estado.

**Medir**
- Reglas y cuadrícula en puntos, los mismos que usas en SwiftUI y UIKit.
- Arrastra sobre la pantalla para medir cualquier zona.
- Selector de color con lupa. Copia el color en hexadecimal, SwiftUI o UIKit.

**Revisar**
- Encuentra lo que complica tu app a algunas personas: controles que VoiceOver no puede nombrar, nombres que parecen de archivo, zonas de toque de menos de 28 puntos y poco contraste. Haz clic en un problema para verlo en la pantalla.
- Numera cada elemento en el orden de VoiceOver.
- Enseña tu app como la ve alguien con daltonismo: protanopia, deuteranopia, tritanopia o acromatopsia. Las capturas y los videos salen igual.
- Cambia el tamaño del texto, el contraste y otros ajustes de accesibilidad: reducir movimiento o transparencia, negrita, formas de los botones, diferenciar sin color, etiquetas en los interruptores e invertir colores. La app abierta los nota al momento.
- Revisa lo que se ve con reglas sencillas, y el contraste es aproximado. No sustituye a probar tu app con VoiceOver.

![Pestaña Revisar con tres problemas señalados en la pantalla](docs/images/es-revisar.webp)

**Ubicación**
- Elige un punto en el mapa o escribe unas coordenadas, haz zoom con + y −, y muévete con el joystick.
- Crea una ruta con clics o importa un GPX, y recórrela a pie, en bici o en auto.

**App**
- Abre y cierra tu app, mira su carpeta en Finder o desinstálala.
- Reábrela en otro idioma o zona horaria, con textos el doble de largos o de derecha a izquierda, sin cambiar los ajustes del simulador.
- Envía notificaciones push, con título y mensaje o con tu propio JSON.
- Abre enlaces de tu app y recuerda los últimos.
- Permite, deniega o restablece permisos. Apple no deja cambiar así la cámara ni las notificaciones.
- Animaciones lentas, unas 10 veces, para ver cada paso.
- Añade fotos, videos y contactos.
- Mira, busca, cambia, añade y elimina los datos que tu app guarda en `UserDefaults`, también los de sus grupos compartidos. Cada valor conserva su tipo.
- Borra el llavero. Afecta a **todas** las apps del simulador y no se puede deshacer, así que pide confirmación.

![Ventana Datos guardados con las claves de una app de prueba](docs/images/es-datos.webp)

**Usar el iPhone desde CuySim**
- Haz clic para tocar, arrastra para deslizar y escribe con tu teclado, sin ir al Simulador.
- ⌘V pega en el iPhone el texto de tu Mac.
- Al escribir, el teclado del iPhone pasa al idioma del teclado de tu Mac, para que los símbolos salgan como en tus teclas. Vuelve al suyo cuando cierras CuySim o apagas «Escribir con el teclado del Mac», en Captura.
- Desplázate con la rueda o el trackpad. Para acercar o alejar, pellizca en el trackpad o arrastra con ⌥: dos círculos muestran los dedos.
- Empieza en el borde de la pantalla para ir al inicio, volver atrás o abrir las notificaciones y el Centro de control.
- Gira el teléfono, agítalo, avísale de poca memoria, bloquéalo o apágalo, desde la barra de herramientas, el menú Teléfono o la barra de menús.
- En Ajustes puedes dar a las acciones más usadas un atajo que funciona desde cualquier app. Si no quieres el icono en la barra de menús, quítalo ahí.
- Los toques no funcionan en Medir, ni en Comparar con un diseño cargado: ahí el ratón hace otra cosa.

## Compilar

Necesitas macOS 14 o posterior y Xcode.

```bash
./build-app.sh
```

```bash
open CuySim.app
```

La app se firma solo para tu Mac. Para una compilación más rápida, sin Intel: `RAPIDO=1 ./build-app.sh`. Con tu propio certificado de Apple, `crear-descarga.sh` prepara un DMG firmado y notarizado.

Pruebas:

```bash
swift test
```

## Desde la Terminal

La app incluye la orden `cuysim`, en `CuySim.app/Contents/Helpers/cuysim`:

```text
cuysim list
cuysim screenshot inicio.png --frame gradient
cuysim screenshot tienda.png --frame gradient --size iphone
cuysim record demo.mp4 --seconds 20 --frame gradient --vision deuteranopia
cuysim compare diseño.png --max 1 --ignore-top 7 --output diferencia.png
cuysim elements
cuysim elements --role button --json
cuysim audit
cuysim tap --label "Entrar"
cuysim wait "Hola" --timeout 10
cuysim tap 201 437
cuysim tap 201 437 --hold 1
cuysim swipe up
cuysim swipe 350 400 50 400 --seconds 0.5
cuysim pinch 2
cuysim type "Hola, ñandú"
cuysim press return
cuysim rotate left
cuysim shake
cuysim memory-warning
cuysim shutdown --others
cuysim location set "-12.0464,-77.0428"
cuysim location route ruta.gpx --speed 1.4
cuysim location clear
cuysim apps
cuysim push com.ejemplo.miapp aviso.json
cuysim open miapp://perfil/42
cuysim permission grant photos com.ejemplo.miapp
cuysim text-size accessibility-large
cuysim accessibility reduce-motion on
cuysim slow-animations on
cuysim launch com.ejemplo.miapp --language ja --timezone Asia/Tokyo
cuysim folder com.ejemplo.miapp
cuysim uninstall com.ejemplo.miapp --yes
cuysim defaults list com.ejemplo.miapp
cuysim defaults set com.ejemplo.miapp visitas integer 3
cuysim defaults delete com.ejemplo.miapp visitas
cuysim status-bar set --time 14:05 --network 5g --battery 20
cuysim status-bar clear
cuysim video trim demo.mp4 --start 1 --end 6 --output corto.mp4
cuysim video gif demo.mp4 --start 1 --end 6 --output demo.gif
cuysim keychain reset --yes
cuysim live
```

`cuysim help` enseña todas las opciones. `defaults` acepta `--group <grupo>` para los datos compartidos. `keychain reset` borra el llavero de todo el simulador; sin `--yes` solo avisa.

`tap`, `swipe`, `pinch`, `type` y `press` usan el simulador sin abrir ninguna ventana: así un agente o un script puede manejar tu app y comprobar el resultado con `elements`, `screenshot` o `compare`. `elements` enumera como texto lo que hay en la pantalla, con el centro de cada elemento; `tap --label` y `tap --id` tocan uno por su nombre y, si coinciden varios, dicen cuáles en vez de adivinar. También se leen los avisos del sistema, como los de permisos. Las coordenadas van en puntos desde arriba a la izquierda, como en una captura sin marco; con `--unit pixels` o `--unit percent` usas otras. `type` escribe en el campo que tenga el cursor pegando el texto: vale cualquier carácter, pero reemplaza el portapapeles del simulador.

`live` mide la fluidez de la vista en vivo y dice qué vía usa. `compare` termina con código 2 si la diferencia supera `--max`, y `audit` si encuentra algún problema, así que sirven para pruebas automáticas. Con `--device <UDID>` eliges el simulador; por defecto se usa el primero encendido.

## Cómo funciona

Las capturas, los videos, los ajustes y la ubicación pasan por `simctl`, la herramienta de Apple. La vista en vivo lee la pantalla directamente de CoreSimulator, porque lanzar `simctl` en cada imagen iba a tirones. CoreSimulator no está documentado y puede cambiar con cada Xcode; si falla, CuySim vuelve a `simctl`: más lento, pero funciona.

CuySim enseña la pantalla en su propia ventana en lugar de acoplarse a la del Simulador, por lo que no pide permisos de Accesibilidad ni de Grabación de pantalla. El marco es un dibujo propio.

| Archivo | Contenido |
|---|---|
| `Sources/CuySimCore` | Simulador, marcos, comparación y rutas |
| `Sources/SimulatorScreen` | Lectura directa de la pantalla, toques, teclado y accesibilidad (CoreSimulator, SimulatorKit) |
| `Sources/CuySimApp` | Interfaz SwiftUI |
| `Sources/cuysim-cli` | Orden de Terminal |

Los toques y las teclas se envían con SimulatorKit, que viene con Xcode y tampoco está documentado. Si un Xcode no lo trae, CuySim solo muestra la pantalla.

Los elementos de la pantalla se leen con AccessibilityPlatformTranslation, la parte de macOS que traduce la accesibilidad de iOS para el Mac. Tampoco está documentada, y no necesita el permiso de Accesibilidad. El daltonismo usa las matrices de Machado, Oliveira y Fernandes (2009), en su grado máximo.

Al invertir los colores, iOS avisa a tu app, pero el simulador no invierte su pantalla, porque en un iPhone real lo hace la propia pantalla. CuySim la invierte en su vista, y así ves lo que verían tus usuarios.

El simulador entrega siempre la pantalla en vertical. CuySim lee cómo está girado y endereza la imagen, los toques y el video. Un video conserva la posición que tenía el teléfono al empezar a grabar.

Los toques del video salen de tus clics: mientras grabas, CuySim también observa el ratón sobre la ventana del Simulador, calcula el punto de la pantalla y dibuja un círculo en el video al terminar. Ese paso tarda unos segundos y el archivo pesa más. No se ven los pellizcos, ni los toques que haga un agente o una prueba automática. Con dos simuladores abiertos, deja sin tocar el que no grabas: CuySim no los distingue. Device Hub, de Xcode 27, no está contemplado.

Los datos guardados se leen y se escriben con `defaults` dentro del simulador, no tocando el archivo: iOS guarda una copia en memoria y pisaría el cambio. La app abierta lee el valor nuevo al momento, pero iOS no la avisa, así que una pantalla ya dibujada puede no cambiar hasta que la reabras.

Para probar CuySim sin tocar tus simuladores, usa otro grupo: `CUYSIM_DEVICE_SET=<carpeta>`. Vale para la app y para la orden.

## Licencia

[MIT](LICENSE). CuySim no tiene relación con Apple ni con RocketSim.
