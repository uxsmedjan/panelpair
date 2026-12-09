import Testing
@testable import Panelpair

@Suite struct BrightnessScaleTests {
    @Test(arguments: [100, 50, 255, 1])
    func dimsOnlyAtHardwareZero(maxHardware: Int) {
        let scale = BrightnessScale(maxHardware: maxHardware)
        #expect(scale.top == maxHardware + scale.dimSteps)
        #expect(scale.hardware(at: 0) == 0 && scale.gamma(at: 0) == BrightnessScale.floor)
        #expect(scale.hardware(at: scale.top) == maxHardware && scale.gamma(at: scale.top) == 1)
        for level in 0...scale.top {
            #expect(scale.hardware(at: level) == 0 || scale.gamma(at: level) == 1, "at level \(level)")
        }
    }

    @Test(arguments: [100, 50, 255])
    func risesThroughBothRanges(maxHardware: Int) {
        let scale = BrightnessScale(maxHardware: maxHardware)
        for level in 0..<scale.top {
            let lower = (scale.hardware(at: level), scale.gamma(at: level))
            let upper = (scale.hardware(at: level + 1), scale.gamma(at: level + 1))
            #expect(upper.0 > lower.0 || upper.1 > lower.1, "at level \(level)")
        }
    }

    @Test(arguments: [100, 50, 255])
    func readsBackEveryLevel(maxHardware: Int) {
        let scale = BrightnessScale(maxHardware: maxHardware)
        for level in 0...scale.top {
            let back = scale.level(hardware: scale.hardware(at: level), gamma: scale.gamma(at: level))
            #expect(back == level)
            #expect(scale.level(fraction: scale.fraction(at: level)) == level)
        }
    }

    @Test func hardwareAboveZeroIgnoresGamma() {
        let scale = BrightnessScale(maxHardware: 100)
        #expect(scale.level(hardware: 40, gamma: 0.5) == 40 + scale.dimSteps)
    }

    @Test func dimsAFifthOfTheScale() {
        let scale = BrightnessScale(maxHardware: 100)
        #expect(scale.dimSteps == 25)
        #expect(scale.fraction(at: scale.dimSteps) == BrightnessScale.dimFraction)
    }

    /// A curve stored before the dimmed range keeps every point's hardware level.
    @Test(arguments: [0, 0.01, 0.3, 0.6966651119402985, 0.74, 1])
    func convertedCurveKeepsHardwareLevel(value: Double) {
        let scale = BrightnessScale(maxHardware: 100)
        let converted = BrightnessScale.fraction(fromHardwareFraction: value)
        #expect(scale.hardware(at: scale.level(fraction: converted)) == Int((value * 100).rounded()))
        #expect(scale.gamma(at: scale.level(fraction: converted)) == 1)
    }
}
