# CuySim

**English** · [Español](README.es.md)

A free, open-source Mac companion for the iOS Simulator: framed screenshots, design comparison, measuring, simulated location and your app’s saved data. In English and Spanish, with no account and no external dependencies.

![CuySim showing a simulator, with the Capture tab open](docs/images/en-capture.webp)

> **Version 0.1.3, early release.** Checked with macOS 26.5 and Xcode 26.5. It has not been tested with Xcode 27 and Device Hub yet.

## Install

1. Download `CuySim-0.1.3.dmg` from [Releases](https://github.com/0sw2ld0/CuySim/releases).
2. Open it and drag CuySim to Applications.
3. Have Xcode installed, with at least one iOS simulator.

The app is signed and notarized by Apple, and runs on Apple silicon and Intel Macs. It needs macOS 14 or later. To check your download, compare its fingerprint with the one on the release page:

```bash
shasum -a 256 ~/Downloads/CuySim-0.1.3.dmg
```

You can also [build it yourself](#build).

## What it does

| Compare with the design | Measure |
|---|---|
| ![Two versions of a screen overlaid](docs/images/en-compare.webp) | ![Rulers, measurements and color picker](docs/images/en-measure.webp) |
| **Location** | **App** |
| ![Map with a chosen point](docs/images/en-location.webp) | ![Notifications, links and permissions](docs/images/en-app.webp) |

**Capture**
- Screenshots with or without a frame, on a transparent, white, black or gradient background.
- Screen video in MP4, without a frame. It can show where you tap, in CuySim or in the Simulator window, with the phone in portrait and without asking for permissions.
- Trim the video and save it as MP4 or GIF. The original is never touched.
- Clean status bar (9:41) or your own: time, battery, network, Wi-Fi, signal and carrier. One button brings the normal one back.
- Light or dark appearance.
- Everything is saved in `~/Pictures/CuySim`. You can copy the latest capture or drag it into another app.

![Demo recorded and turned into a GIF with CuySim](docs/images/demo-en.gif)

**Compare**
- Load a design, or pin the current screen to see what changes.
- Three views: overlay, split and difference, with the percentage of the screen that differs.
- It can ignore the status bar.

**Measure**
- Rulers and grid in points, the same ones you use in SwiftUI and UIKit.
- Drag over the screen to measure any area.
- Color picker with a magnifier. Copy the color as hex, SwiftUI or UIKit.

**Location**
- Pick a point on the map or type coordinates, zoom with + and −, and move with the joystick.
- Make a route by clicking or import a GPX, and follow it on foot, by bike or by car.

**App**
- Open and close your app, show its folder in Finder, or uninstall it.
- Reopen it in another language or time zone, with double-length text or right to left, without changing the simulator’s settings.
- Send push notifications, with a title and message or your own JSON.
- Open your app’s links; the latest ones are remembered.
- Allow, deny or reset permissions. Apple doesn’t allow changing camera or notifications this way.
- Change text size, contrast and other accessibility settings: reduce motion or transparency, bold text, button shapes, differentiate without color and on/off labels. Your open app gets the change right away.
- Slow animations, about 10 times, to see every step.
- Add photos, videos and contacts.
- View, search, change, add and delete what your app keeps in `UserDefaults`, including its shared groups. Every value keeps its type.
- Erase the keychain. This affects **every** app on the simulator and can’t be undone, so it asks first.

![Saved Data window with the keys of a test app](docs/images/en-data.webp)

**Use the iPhone from CuySim**
- Click to tap, drag to swipe and type with your keyboard, without going to the Simulator.
- ⌘V pastes your Mac’s text into the iPhone.
- When you type, the iPhone’s keyboard switches to your Mac’s keyboard language, so symbols match your keys. It goes back to its own when you quit CuySim or turn off “Type with the Mac’s keyboard” in Capture.
- Scroll with the wheel or the trackpad. Pinch on the trackpad, or hold ⌥ and drag, to zoom: two circles show your fingers.
- Start at the edge of the screen to go home, go back, or open notifications and Control Center.
- It doesn’t work in Measure, or in Compare while a design is loaded: there, the mouse has another job.

## Build

You need macOS 14 or later and Xcode.

```bash
./build-app.sh
```

```bash
open CuySim.app
```

The app is signed for your Mac only. For a faster build, without Intel: `RAPIDO=1 ./build-app.sh`. With your own Apple certificate, `crear-descarga.sh` makes a signed and notarized DMG.

Tests:

```bash
swift test
```

## From the Terminal

The app includes the `cuysim` command, at `CuySim.app/Contents/Helpers/cuysim`. Its messages are in Spanish for now.

```text
cuysim list
cuysim screenshot home.png --frame gradient
cuysim compare design.png --max 1 --ignore-top 7 --output difference.png
cuysim tap 201 437
cuysim tap 201 437 --hold 1
cuysim swipe up
cuysim swipe 350 400 50 400 --seconds 0.5
cuysim pinch 2
cuysim type "Hello, world"
cuysim press return
cuysim location set "-12.0464,-77.0428"
cuysim location route route.gpx --speed 1.4
cuysim location clear
cuysim apps
cuysim push com.example.myapp notification.json
cuysim open myapp://profile/42
cuysim permission grant photos com.example.myapp
cuysim text-size accessibility-large
cuysim accessibility reduce-motion on
cuysim slow-animations on
cuysim launch com.example.myapp --language ja --timezone Asia/Tokyo
cuysim folder com.example.myapp
cuysim uninstall com.example.myapp --yes
cuysim defaults list com.example.myapp
cuysim defaults set com.example.myapp visits integer 3
cuysim defaults delete com.example.myapp visits
cuysim status-bar set --time 14:05 --network 5g --battery 20
cuysim status-bar clear
cuysim video trim demo.mp4 --start 1 --end 6 --output short.mp4
cuysim video gif demo.mp4 --start 1 --end 6 --output demo.gif
cuysim keychain reset --yes
cuysim live
```

`cuysim help` lists every option. `defaults` accepts `--group <group>` for shared data. `keychain reset` erases the whole simulator’s keychain; without `--yes` it only warns you.

`tap`, `swipe`, `pinch`, `type` and `press` use the simulator without opening any window, so an agent or a script can drive your app and check the result with `screenshot` or `compare`. Coordinates are in points from the top left, as in a screenshot without a frame; use `--unit pixels` or `--unit percent` for others. `type` writes in the field that has the cursor by pasting, so any character works, but it replaces the simulator’s clipboard.

`live` measures how smooth the live view is and says which path it uses. `compare` exits with code 2 if the difference is over `--max`, so it works in automated tests. Choose the simulator with `--device <UDID>`; by default it uses the first one that is on.

## How it works

Screenshots, videos, settings and location go through `simctl`, Apple’s own tool. The live view reads the screen straight from CoreSimulator, because launching `simctl` for every image was choppy. CoreSimulator is undocumented and may change with any Xcode; if it fails, CuySim goes back to `simctl`: slower, but it works.

CuySim shows the screen in its own window instead of attaching to the Simulator’s, so it doesn’t ask for Accessibility or Screen Recording permissions. The frame is our own drawing.

| Path | Contents |
|---|---|
| `Sources/CuySimCore` | Simulator, frames, comparison and routes |
| `Sources/SimulatorScreen` | Direct screen reading, touches and keyboard (CoreSimulator, SimulatorKit) |
| `Sources/CuySimApp` | SwiftUI interface |
| `Sources/cuysim-cli` | Terminal command |

Touches and keys are sent with SimulatorKit, which comes with Xcode and is undocumented too. If an Xcode doesn’t have it, CuySim only shows the screen.

The touches in the video come from your clicks: while recording, CuySim also watches the mouse over the Simulator window, works out the point on the screen and draws a circle on the video at the end. That takes a few seconds and makes the file bigger. Pinches, and touches made by an agent or an automated test, don’t show. With two simulators open, don’t touch the one you’re not recording: CuySim can’t tell them apart. Device Hub, from Xcode 27, is not supported.

Saved data is read and written with `defaults` inside the simulator, not by editing the file: iOS keeps a copy in memory and would overwrite the change. A running app reads the new value right away, but iOS doesn’t notify it, so a screen that is already drawn may not change until you reopen the app.

To try CuySim without touching your simulators, use another device set: `CUYSIM_DEVICE_SET=<folder>`. It works for the app and the command.

## License

[MIT](LICENSE). CuySim is not affiliated with Apple or RocketSim.
