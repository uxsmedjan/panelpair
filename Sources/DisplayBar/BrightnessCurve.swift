import Foundation

/// Maps the built-in panel's brightness (0...1) to the external display's brightness (0...1).
///
/// The default is a power curve: the built-in slider is perceptual, while the external display's
/// scale is closer to linear light. The exponent is an estimate, not a measurement.
/// Each manual adjustment while following stores a point: the wanted external brightness at that
/// built-in level. Between points the curve runs straight from point to point. Beyond the outermost
/// points it scales the default curve by that point's ratio, which keeps level 0 at 0 and never
/// flattens the low range to black, as an additive offset would.
struct BrightnessCurve: Equatable {
    static let exponent = 1.6

    private(set) var points: [Double: Double] = [:]

    init() {}

    init(storage: [String: Double]) {
        for (key, value) in storage {
            if let level = Double(key) { points[level] = value }
        }
    }

    var storage: [String: Double] {
        Dictionary(uniqueKeysWithValues: points.map { (String($0.key), $0.value) })
    }

    var isEmpty: Bool { points.isEmpty }

    func value(at level: Double) -> Double {
        let level = level.clamped01
        let sorted = points.sorted { $0.key < $1.key }
        guard let first = sorted.first, let last = sorted.last else { return Self.base(level) }
        if level <= first.key { return (Self.base(level) * Self.ratio(first)).clamped01 }
        if level >= last.key { return (Self.base(level) * Self.ratio(last)).clamped01 }
        let upper = sorted.firstIndex { $0.key >= level }!
        let lower = sorted[upper - 1]
        let fraction = (level - lower.key) / (sorted[upper].key - lower.key)
        return lower.value + fraction * (sorted[upper].value - lower.value)
    }

    /// Records that `value` is the wanted external brightness at built-in `level`.
    /// A new point replaces any point closer than 0.05.
    mutating func learn(level: Double, value: Double) {
        let level = level.clamped01
        points = points.filter { abs($0.key - level) >= 0.05 }
        points[level] = value.clamped01
    }

    private static func base(_ level: Double) -> Double {
        pow(level, exponent)
    }

    /// Scale from the default curve to a point. Near level 0 the default curve is almost flat,
    /// so the divisor has a floor and the ratio is clamped to keep it finite.
    private static func ratio(_ point: (key: Double, value: Double)) -> Double {
        min(max(point.value / max(base(point.key), 0.02), 0.1), 10)
    }
}

private extension Double {
    var clamped01: Double { min(max(self, 0), 1) }
}
