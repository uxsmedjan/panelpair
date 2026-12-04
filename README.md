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

`build/DisplayBar.app/Contents/MacOS/DisplayBar --probe` prints the display name, brightness, contrast, input and built-in brightness without starting the UI.

## Inputs

The app writes MCCS VCP `0x60`: DisplayPort `15`, USB-C `16`, HDMI 1 `17`, HDMI 2 `18`. In the gear menu, choose which input each Mac uses. On first launch the app takes the current input as this Mac's input.

## Brightness sync

With the link button on, the app reads the built-in brightness four times a second and maps it through a curve. The default curve is `level^1.6`, an estimate of how the built-in slider relates to the monitor's scale. Dragging the brightness pill while following stores a point at the current built-in level, so the curve learns your preference. Between points the curve runs straight; beyond them it scales the default curve. **Återställ ljusstyrkekurvan** in the gear menu clears the points.

Large changes ease out over a few DDC writes, each covering half the remaining distance. Sync only writes while the monitor shows this Mac, so two Macs running the app do not fight over the monitor.
