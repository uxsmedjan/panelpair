import CoreGraphics

/// Dims the external display below its own minimum by scaling its gamma table.
///
/// The gamma table belongs to this Mac's signal, so dimming never reaches the other Mac.
/// macOS restores the table when the app quits, and it resets the table after sleep and display
/// changes, so the controller calls `reapply()` after those. The dimmer scales the table that
/// macOS set rather than replacing it, which keeps the display profile's calibration.
/// It works only with exactly one external display that is not mirrored, so it never dims
/// the wrong screen.
@MainActor
final class GammaDimmer {
    /// The wanted factor, from `BrightnessScale.floor` to 1.
    private(set) var factor = 1.0

    private var baseline: Table?
    private var applied: Table?

    func set(_ factor: Double) {
        let factor = min(max(factor, BrightnessScale.floor), 1)
        guard factor != self.factor else { return }
        self.factor = factor
        apply()
    }

    /// Applies the wanted factor again, for example after macOS reset the table.
    func reapply() {
        apply()
    }

    private func apply() {
        guard let id = Self.externalDisplay(), let current = Table(display: id) else { return }
        // A table that differs from the one the dimmer set is new: macOS reset it, or the display changed.
        if baseline?.display != id || applied.map({ !$0.matches(current) }) ?? true {
            baseline = current
        }
        guard let baseline else { return }
        // Install even a change within the tolerance of `matches`, or a glide would stop short of 1.
        let wanted = baseline.scaled(by: factor)
        if wanted.install() {
            applied = wanted
        }
    }

    /// The only active external display, or nil with none, several, or a mirrored display.
    private static func externalDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
        let external = ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
        guard external.count == 1, let id = external.first, CGDisplayIsInMirrorSet(id) == 0 else { return nil }
        return id
    }

    private struct Table {
        let display: CGDirectDisplayID
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]

        init?(display: CGDirectDisplayID) {
            let capacity = CGDisplayGammaTableCapacity(display)
            guard capacity > 0 else { return nil }
            var red = [CGGammaValue](repeating: 0, count: Int(capacity))
            var green = red
            var blue = red
            var count: UInt32 = 0
            guard CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success,
                  count > 0 else { return nil }
            self.display = display
            self.red = Array(red.prefix(Int(count)))
            self.green = Array(green.prefix(Int(count)))
            self.blue = Array(blue.prefix(Int(count)))
        }

        func scaled(by factor: Double) -> Table {
            var table = self
            let factor = CGGammaValue(factor)
            table.red = red.map { $0 * factor }
            table.green = green.map { $0 * factor }
            table.blue = blue.map { $0 * factor }
            return table
        }

        /// Equal within the precision macOS keeps when it stores a table.
        func matches(_ other: Table) -> Bool {
            display == other.display && red.count == other.red.count
                && zip(red + green + blue, other.red + other.green + other.blue).allSatisfy { abs($0 - $1) < 0.002 }
        }

        func install() -> Bool {
            CGSetDisplayTransferByTable(display, UInt32(red.count), red, green, blue) == .success
        }
    }
}
