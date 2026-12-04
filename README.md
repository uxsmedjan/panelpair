# DisplayBar

A minimal macOS menu bar app for one external monitor over DDC/CI. It does two things:

- Switches the monitor's input between this Mac and another Mac.
- Sets the monitor's brightness, or makes it follow the built-in display.

It has no dependencies. DDC uses Apple's private `IOAVService` I2C functions on Apple Silicon, the same technique as [m1ddc](https://github.com/waydabber/m1ddc). The built-in brightness comes from the private `DisplayServices` framework. A future macOS release can break either.

## Requirements

- Apple Silicon Mac with macOS 14 or later, and Xcode or the Swift toolchain.
- DDC/CI turned on in the monitor's own menu.

## Build and run

```sh
./build.sh
open build/DisplayBar.app
```

`./build.sh --install` also replaces `/Applications/DisplayBar.app` and restarts it. Use that path for a Login Item, since every build deletes `build/`.

`build/DisplayBar.app/Contents/MacOS/DisplayBar --probe` prints the display name, display identity, brightness, contrast, input and built-in brightness without starting the UI.

## Icons

The menu bar glyph, a display whose left half is filled, is drawn in code (`Glyph.swift`) as a template image, so macOS tints it for light and dark menu bars and the selected state. The app icon is an Icon Composer document, `Resources/AppIcon.icon`, with the same motif as an SVG layer on the system blue gradient. `build.sh` compiles it with `actool` into `Assets.car`, from which macOS 26 and later pick the light, dark, tinted or clear rendition to match the system's icon style, plus `AppIcon.icns` for older systems. Preview a rendition with Icon Composer's `ictool`:

```sh
"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" Resources/AppIcon.icon \
    --export-image --output-file dark.png --platform macOS --rendition Dark --width 256 --height 256 --scale 2
```

The app has no Dock icon, since `LSUIElement` marks it as a menu bar app.

## Inputs

The app writes MCCS VCP `0x60`: DisplayPort `15`, USB-C `16`, HDMI 1 `17`, HDMI 2 `18`. Under **Inställningar** in the menu, choose this Mac's input. On first launch the app takes the current input as this Mac's input.

## The other Mac

A monitor cannot report what is connected to its other inputs, so the Macs find each other on the local network instead. Each Mac running DisplayBar advertises a Bonjour service, `_displaybar._tcp`, while it is connected to a monitor. Its TXT record carries the Mac's name, its input and a display identity: the first 8 bytes of a SHA-256 hash of the monitor's manufacturer and serial number, so the serial number never leaves the Mac. No connection is ever opened.

The menu shows the other Mac only while a Mac with the same display identity is found. Its name and input come from that Mac. macOS asks once for permission to use the local network; without it, the menu shows only this Mac.

DDC reports the active input on every input, so a Mac that starts for the first time while the monitor shows the other Mac guesses the other Mac's input. When another Mac on the same display already claims a guessed input, this Mac stops advertising and syncing, and the menu asks you to pick its input under **Inställningar**. An input you pick is never overridden.

## Brightness sync

With **Följ MacBooken** checked in the menu, the app reads the built-in brightness four times a second and maps it through a curve. The default curve is `level^1.6`, an estimate of how the built-in slider relates to the monitor's scale. Dragging the brightness slider while following stores a point at the current built-in level, so the curve learns your preference. Between points the curve runs straight; beyond them it scales the default curve. **Återställ ljusstyrkekurvan** under **Inställningar** clears the points.

Large changes ease out over a few DDC writes, each covering half the remaining distance. Sync only writes while the monitor shows this Mac, so two Macs running the app do not fight over the monitor.

While following, the app opts out of App Nap, which otherwise slows the sync loop to about 1.8 s. After the Mac or its screens wake, or when displays change, the app finds the monitor again and rewrites the current level.
