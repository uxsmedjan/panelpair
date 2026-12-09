import CoreGraphics
import Foundation

/// Reads the built-in panel's brightness through the private DisplayServices framework.
enum BuiltInDisplay {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private static let getBrightness: GetBrightness? = {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY
        ), let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: GetBrightness.self)
    }()

    /// Brightness from 0 to 1, or nil when the lid is closed or the private API is unavailable.
    static func brightness() -> Double? {
        guard let getBrightness, let id = activeBuiltInID() else { return nil }
        var value: Float = 0
        guard getBrightness(id, &value) == 0, (0...1).contains(value) else { return nil }
        return Double(value)
    }

    private static func activeBuiltInID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}
