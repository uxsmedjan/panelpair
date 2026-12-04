import Foundation
import Observation
import SystemConfiguration

enum InputSource: Int, CaseIterable, Identifiable {
    case displayPort = 15
    case usbC = 16
    case hdmi1 = 17
    case hdmi2 = 18

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .displayPort: "DisplayPort"
        case .usbC: "USB-C"
        case .hdmi1: "HDMI 1"
        case .hdmi2: "HDMI 2"
        }
    }
}

enum Side: Hashable {
    case thisMac
    case otherMac
}

@MainActor
@Observable
final class Controller {
    private(set) var displayName: String?
    /// Brightness shown in the panel, as a fraction of the display's maximum.
    private(set) var brightness: Double = 0
    private(set) var currentInput: Int?
    private(set) var status: String?

    var follow: Bool {
        didSet {
            defaults.set(follow, forKey: Keys.follow)
            lastSynced = nil
        }
    }

    var thisInput: InputSource {
        didSet { defaults.set(thisInput.rawValue, forKey: Keys.thisInput) }
    }

    var otherInput: InputSource {
        didSet { defaults.set(otherInput.rawValue, forKey: Keys.otherInput) }
    }

    /// This Mac's name from System Settings > General > About.
    let thisName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Den här Macen"

    /// The other Mac's name, set by the user, since this Mac cannot see the other one.
    var otherName: String {
        didSet { defaults.set(otherName, forKey: Keys.otherName) }
    }

    /// Sets the other Mac's name. An empty name restores the default.
    func renameOther(to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        otherName = trimmed.isEmpty ? Self.defaultOtherName : trimmed
    }

    private static let defaultOtherName = "Andra Macen"

    var shownSide: Side {
        currentInput != thisInput.rawValue && currentInput == otherInput.rawValue ? .otherMac : .thisMac
    }

    var hasLearnedCurve: Bool { !curve.isEmpty }

    private var curve: BrightnessCurve {
        didSet { defaults.set(curve.storage, forKey: Keys.curve) }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var display: DDCDisplay?
    @ObservationIgnored private var maxLevel = 100
    @ObservationIgnored private var deviceLevel: Int?
    @ObservationIgnored private var targetLevel: Int?
    @ObservationIgnored private var smoothTarget = false
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var lastSynced: Int?
    @ObservationIgnored private var nextInputCheck = Date.distantPast
    @ObservationIgnored private var lastInputRead = Date.distantPast
    @ObservationIgnored private var nextDiscovery = Date.distantPast

    private enum Keys {
        static let follow = "follow"
        static let thisInput = "thisInput"
        static let otherInput = "otherInput"
        static let otherName = "otherName"
        static let curve = "curve"
    }

    init(autostart: Bool = true) {
        follow = defaults.bool(forKey: Keys.follow)
        thisInput = InputSource(rawValue: defaults.integer(forKey: Keys.thisInput)) ?? .usbC
        otherInput = InputSource(rawValue: defaults.integer(forKey: Keys.otherInput)) ?? .displayPort
        otherName = defaults.string(forKey: Keys.otherName) ?? Self.defaultOtherName
        curve = BrightnessCurve(storage: defaults.dictionary(forKey: Keys.curve) as? [String: Double] ?? [:])
        if autostart {
            Task {
                await refresh()
                await runSyncLoop()
            }
        }
    }

    /// Re-reads brightness and input from the display. Called at launch and whenever the panel opens.
    func refresh() async {
        // A drag that never ended, for example when the panel closed mid-drag, must not block sync.
        isDragging = false
        guard let display = await connectedDisplay() else { return }
        guard let luminance = await display.read(.luminance) else { return fail() }
        maxLevel = max(luminance.max, 1)
        deviceLevel = luminance.current
        if targetLevel == nil, !isDragging {
            brightness = Double(luminance.current) / Double(maxLevel)
        }
        if await readInput(display),
           defaults.object(forKey: Keys.thisInput) == nil,
           let current = currentInput, let source = InputSource(rawValue: current) {
            adoptAsThisInput(source)
        }
        status = nil
    }

    // MARK: - Manual brightness

    /// Called while the brightness pill is dragged. `value` is a fraction of the maximum.
    func dragBrightness(to value: Double) {
        isDragging = true
        brightness = min(max(value, 0), 1)
        request(Int((brightness * Double(maxLevel)).rounded()), smooth: false)
    }

    /// Called when a drag ends. While following, the chosen level teaches the curve.
    func endBrightnessDrag() {
        isDragging = false
        guard follow, let level = BuiltInDisplay.brightness() else { return }
        curve.learn(level: level, value: brightness)
        lastSynced = Int((curve.value(at: level) * Double(maxLevel)).rounded())
    }

    func resetCurve() {
        curve = BrightnessCurve()
        lastSynced = nil
    }

    // MARK: - Input

    /// Switches the display's input to this Mac or the other Mac.
    func show(_ side: Side) {
        let source = side == .thisMac ? thisInput : otherInput
        lastSynced = nil
        Task {
            guard let display = await connectedDisplay() else { return }
            // Leave `lastInputRead` alone: the first sync write after a switch must confirm the input,
            // because the display ignores DDC for a moment while it re-syncs.
            if await display.write(.input, source.rawValue) {
                currentInput = source.rawValue
                status = nil
            } else {
                fail()
            }
        }
    }

    // MARK: - Brightness writes

    /// Sets a new target and starts the writer if it is idle. Later targets replace earlier ones.
    private func request(_ level: Int, smooth: Bool) {
        targetLevel = min(max(level, 0), maxLevel)
        smoothTarget = smooth
        guard writer == nil else { return }
        writer = Task {
            await drive()
            writer = nil
        }
    }

    /// Moves the display toward `targetLevel`. Smooth targets ease out in a few DDC writes:
    /// each step covers half the remaining distance, and the last four levels snap,
    /// so a jump from 100 to 33 takes five writes.
    private func drive() async {
        while let target = targetLevel {
            guard let display = await connectedDisplay() else {
                targetLevel = nil
                return
            }
            let current = deviceLevel ?? target
            let distance = abs(target - current)
            let next: Int
            if !smoothTarget || distance <= 4 {
                next = target
            } else {
                let step = (distance + 1) / 2
                next = current + (target > current ? step : -step)
            }
            guard await display.write(.luminance, next) else {
                targetLevel = nil
                fail()
                return
            }
            deviceLevel = next
            status = nil
            if !isDragging {
                brightness = Double(next) / Double(maxLevel)
            }
            if targetLevel == next {
                targetLevel = nil
            } else if smoothTarget {
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    // MARK: - Brightness sync

    private func runSyncLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            await syncTick()
        }
    }

    /// Copies the built-in panel's brightness through the curve while the display shows this Mac.
    private func syncTick() async {
        guard follow, !isDragging, let level = BuiltInDisplay.brightness() else { return }
        guard let display = await connectedDisplay(backingOff: true) else { return }

        // Notice within about 5 s when the other Mac takes or returns the display.
        if Date.now >= nextInputCheck {
            nextInputCheck = Date.now.addingTimeInterval(5)
            guard await readInput(display) else { return }
        }
        // Forget the last write while the display shows the other Mac, so sync resumes on return.
        guard currentInput == thisInput.rawValue else {
            lastSynced = nil
            return
        }

        let target = Int((curve.value(at: level) * Double(maxLevel)).rounded())
        // Skip one-step drift from auto-brightness, but always reach the ends of the range.
        if let lastSynced,
           target == lastSynced || (abs(target - lastSynced) < 2 && target > 0 && target < maxLevel) {
            return
        }
        // Confirm the input before writing unless it was read moments ago, so two Macs never fight.
        if Date.now.timeIntervalSince(lastInputRead) > 1.5 {
            guard await readInput(display), currentInput == thisInput.rawValue else { return }
        }
        lastSynced = target
        request(target, smooth: true)
    }

    private func readInput(_ display: DDCDisplay) async -> Bool {
        guard let input = await display.read(.input) else {
            fail()
            return false
        }
        currentInput = input.current
        lastInputRead = .now
        return true
    }

    // MARK: - Setup and connection

    /// On first run the display shows this Mac, so its current input is this Mac's.
    /// The other Mac's default moves off that input so the two never match.
    private func adoptAsThisInput(_ source: InputSource) {
        thisInput = source
        if otherInput == source {
            otherInput = source == .displayPort ? .usbC : .displayPort
        }
    }

    /// Returns the display, searching for it if needed. The sync loop passes `backingOff`,
    /// so with no display attached it searches every 5 s instead of on every tick.
    private func connectedDisplay(backingOff: Bool = false) async -> DDCDisplay? {
        if display == nil, !backingOff || Date.now >= nextDiscovery {
            display = await DDCDisplay.findExternal()
            if display == nil {
                nextDiscovery = Date.now.addingTimeInterval(5)
            }
        }
        displayName = display?.name
        return display
    }

    /// Drops the connection so the next call finds the display again, for example after a reconnect.
    /// Forgetting the last sync value makes the next tick retry the write.
    private func fail() {
        display = nil
        lastSynced = nil
        status = "Skärmen svarar inte. Kontrollera att DDC/CI är på."
    }
}

#if DEBUG
extension Controller {
    /// A controller in a fixed state with no DDC traffic, for offscreen render checks.
    static func preview(
        name: String?, brightness: Double, follow: Bool, input: Int, status: String? = nil,
        otherName: String = "Andra Macen"
    ) -> Controller {
        let controller = Controller(autostart: false)
        controller.displayName = name
        controller.otherName = otherName
        controller.brightness = brightness
        controller.follow = follow
        controller.thisInput = .usbC
        controller.otherInput = .displayPort
        controller.currentInput = input
        controller.status = status
        return controller
    }
}
#endif
