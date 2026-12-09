/// The external display's brightness scale: a software-dimmed range below the display's own
/// minimum, then the display's hardware range.
///
/// Levels run from 0 to `top`. The lowest `dimSteps` levels keep the hardware at 0 and dim the
/// picture through the gamma table, from `floor` at level 0 up to full signal. The levels above
/// map one to one onto the hardware's brightness levels. Many displays stay much brighter at
/// hardware 0 than a MacBook at its lowest setting, and the dimmed range closes that gap.
struct BrightnessScale: Equatable {
    /// The part of the scale below the display's own minimum.
    static let dimFraction = 0.2
    /// The gamma factor at level 0. It scales the signal, so the light falls to roughly
    /// a tenth of the display's own minimum, and the picture stays readable.
    static let floor = 0.35

    let maxHardware: Int

    init(maxHardware: Int) {
        self.maxHardware = max(maxHardware, 1)
    }

    var dimSteps: Int {
        max(Int((Double(maxHardware) * Self.dimFraction / (1 - Self.dimFraction)).rounded()), 1)
    }

    var top: Int { maxHardware + dimSteps }

    func hardware(at level: Int) -> Int {
        min(max(level - dimSteps, 0), maxHardware)
    }

    func gamma(at level: Int) -> Double {
        guard level < dimSteps else { return 1 }
        return Self.floor + (1 - Self.floor) * Double(max(level, 0)) / Double(dimSteps)
    }

    /// The level that a hardware level and a gamma factor show. Above hardware 0 the gamma
    /// factor plays no part, since the scale dims only at hardware 0.
    func level(hardware: Int, gamma: Double) -> Int {
        if hardware > 0 { return min(hardware, maxHardware) + dimSteps }
        let fraction = (min(max(gamma, Self.floor), 1) - Self.floor) / (1 - Self.floor)
        return Int((fraction * Double(dimSteps)).rounded())
    }

    func level(fraction: Double) -> Int {
        Int((min(max(fraction, 0), 1) * Double(top)).rounded())
    }

    func fraction(at level: Int) -> Double {
        Double(level) / Double(top)
    }

    /// Converts a fraction of the hardware range, as curves stored before the dimmed range,
    /// into a fraction of this scale that shows the same hardware level.
    static func fraction(fromHardwareFraction value: Double) -> Double {
        dimFraction + (1 - dimFraction) * min(max(value, 0), 1)
    }
}
