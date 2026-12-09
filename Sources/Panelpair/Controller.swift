import AppKit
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
    /// Brightness shown in the menu, as a fraction of the display's maximum.
    private(set) var brightness: Double = 0
    private(set) var currentInput: Int?
    private(set) var status: String?

    /// True when this Mac's input was guessed and another Mac on the same display claims it.
    /// DDC reports the active input from every input, so a Mac that starts while the display
    /// shows the other Mac guesses the other Mac's input. Until the user picks under Settings,
    /// this Mac neither advertises nor syncs.
    private(set) var needsInputChoice = false

    /// A line for the menu about a problem the user can act on.
    var notice: String? {
        status ?? (needsInputChoice ? String(localized: "Choose this Mac's input under Settings.") : nil)
    }

    /// The other Mac connected to the same display, found on the local network.
    /// Nil while no such Mac runs Panelpair, and then the menu shows only this Mac.
    private(set) var peer: Peer?

    var follow: Bool {
        didSet {
            defaults.set(follow, forKey: Keys.follow)
            lastSynced = nil
            if isRunning { updateAppNap() }
        }
    }

    var thisInput: InputSource {
        didSet {
            defaults.set(thisInput.rawValue, forKey: Keys.thisInput)
            advertise()
        }
    }

    /// Whether this Mac looks for, and announces itself to, other Macs on the local network.
    /// Off by default: announcing shares this Mac's name with every device on the network,
    /// including public Wi-Fi, so the user turns it on.
    var discoveryEnabled: Bool {
        didSet {
            defaults.set(discoveryEnabled, forKey: Keys.discovery)
            if isRunning { updateDiscovery() }
        }
    }

    /// This Mac's name from System Settings > General > About.
    let thisName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? String(localized: "This Mac")

    /// Which Mac the display shows, or nil when it shows an input neither Mac uses.
    var shownSide: Side? {
        if currentInput == thisInput.rawValue { return .thisMac }
        if let peer, currentInput == peer.input { return .otherMac }
        return nil
    }

    var hasLearnedCurve: Bool { !curve.isEmpty }

    private var curve: BrightnessCurve {
        didSet { defaults.set(curve.storage, forKey: Keys.curve) }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// True while `thisInput` is a first-run guess rather than the user's choice.
    @ObservationIgnored private var inputGuessed: Bool {
        get { defaults.bool(forKey: Keys.thisInputGuessed) }
        set { defaults.set(newValue, forKey: Keys.thisInputGuessed) }
    }
    @ObservationIgnored private var display: DDCDisplay?
    @ObservationIgnored private var displayIdentity: String?
    @ObservationIgnored private var discovery: PeerDiscovery?
    @ObservationIgnored private var peers: [Peer] = []
    @ObservationIgnored private var maxLevel = 100
    @ObservationIgnored private var deviceLevel: Int?
    @ObservationIgnored private var targetLevel: Int?
    @ObservationIgnored private var smoothTarget = false
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var lastSynced: Int?
    @ObservationIgnored private var nextInputCheck = Date.distantPast
    @ObservationIgnored private var nextDiscovery = Date.distantPast
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var napActivity: NSObjectProtocol?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private enum Keys {
        static let follow = "follow"
        static let thisInput = "thisInput"
        static let thisInputGuessed = "thisInputGuessed"
        static let curve = "curve"
        static let instanceID = "instanceID"
        static let discovery = "discovery"
    }

    init(autostart: Bool = true) {
        follow = defaults.bool(forKey: Keys.follow)
        thisInput = InputSource(rawValue: defaults.integer(forKey: Keys.thisInput)) ?? .usbC
        discoveryEnabled = defaults.bool(forKey: Keys.discovery)
        curve = BrightnessCurve(storage: defaults.dictionary(forKey: Keys.curve) as? [String: Double] ?? [:])
        if autostart {
            isRunning = true
            updateAppNap()
            observeSystemEvents()
            updateDiscovery()
            Task {
                await refresh()
                await runSyncLoop()
            }
        }
    }

    // MARK: - System integration

    /// While following, ask macOS not to nap the app. App Nap throttles the sync loop's timer:
    /// measured, the display followed after about 1.8 s instead of 0.3 s once the app had idled.
    /// The activity still allows idle system sleep and display sleep.
    private func updateAppNap() {
        if follow, napActivity == nil {
            napActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Following the built-in display's brightness"
            )
        } else if !follow, let activity = napActivity {
            ProcessInfo.processInfo.endActivity(activity)
            napActivity = nil
        }
    }

    /// Finds the display again after the Mac or its screens wake, and after displays are
    /// connected, disconnected or reconfigured. The old AV service handle may be stale by then.
    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        let reconnect: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.reconnect() }
        }
        observers = [
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: reconnect),
            workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: reconnect),
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: reconnect
            ),
        ]
    }

    /// Drops the display handle and refreshes after a short pause, since a waking monitor
    /// ignores DDC for a moment. Clearing `lastSynced` makes sync write the current level again.
    private func reconnect() {
        display = nil
        nextDiscovery = .distantPast
        nextInputCheck = .distantPast
        lastSynced = nil
        Task {
            try? await Task.sleep(for: .seconds(2))
            await refresh()
        }
    }

    // MARK: - Other Mac

    /// Starts or stops discovery to match `discoveryEnabled`. Stopping forgets every peer,
    /// so the menu goes back to showing only this Mac.
    private func updateDiscovery() {
        if discoveryEnabled, discovery == nil {
            let id = defaults.string(forKey: Keys.instanceID) ?? UUID().uuidString
            defaults.set(id, forKey: Keys.instanceID)
            let discovery = PeerDiscovery(instanceID: id)
            discovery.onChange = { [weak self] peers in
                self?.peers = peers
                self?.updatePeer()
            }
            self.discovery = discovery
            advertise()
        } else if !discoveryEnabled, let discovery {
            discovery.stop()
            self.discovery = nil
            peers = []
            updatePeer()
        }
    }

    /// Advertises this Mac while it is connected to a display it can identify
    /// and knows its own input.
    private func advertise() {
        guard isRunning else { return }
        if let displayIdentity, !needsInputChoice {
            discovery?.advertise(name: thisName, input: thisInput.rawValue, display: displayIdentity)
        } else {
            discovery?.stopAdvertising()
        }
    }

    /// Picks the first Mac that reports the same display, and yields a guessed input it claims.
    private func updatePeer() {
        let match = peers.first { $0.display == displayIdentity }
        if match != peer { peer = match }
        let conflict = inputGuessed && match?.input == thisInput.rawValue
        if conflict != needsInputChoice {
            needsInputChoice = conflict
            lastSynced = nil
            advertise()
        }
    }

    /// Sets this Mac's input from the menu. A choice by the user is never yielded.
    func chooseThisInput(_ source: InputSource) {
        inputGuessed = false
        thisInput = source
        updatePeer()
        advertise()
    }

    /// Re-reads brightness and input from the display. Called at launch and whenever the menu opens.
    func refresh() async {
        // A drag that never ended, for example when the menu closed mid-drag, must not block sync.
        isDragging = false
        guard let display = await connectedDisplay() else { return }
        guard let luminance = await display.read(.luminance) else { return fail() }
        maxLevel = max(luminance.max, 1)
        deviceLevel = luminance.current
        if targetLevel == nil, !isDragging {
            brightness = Double(luminance.current) / Double(maxLevel)
        }
        // A failed read has already set the error line through `fail()`, so keep it.
        guard await readInput(display) else { return }
        // On first run, guess that the display shows this Mac. `updatePeer` takes the guess back
        // if another Mac on the same display already claims that input.
        if defaults.object(forKey: Keys.thisInput) == nil,
           let current = currentInput, let source = InputSource(rawValue: current) {
            inputGuessed = true
            thisInput = source
            updatePeer()
        }
        status = nil
    }

    // MARK: - Manual brightness

    /// Called while the brightness slider is dragged. `value` is a fraction of the maximum.
    func dragBrightness(to value: Double) {
        isDragging = true
        brightness = min(max(value, 0), 1)
        request(Int((brightness * Double(maxLevel)).rounded()), smooth: false)
    }

    /// Called when a drag ends. While following, the chosen level teaches the curve.
    /// The menu also calls it when it closes, in case the slider never reported the end.
    func endBrightnessDrag() {
        guard isDragging else { return }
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
        guard let input = side == .thisMac ? thisInput.rawValue : peer?.input else { return }
        lastSynced = nil
        Task {
            guard let display = await connectedDisplay() else { return }
            if await display.write(.input, input) {
                currentInput = input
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
    ///
    /// Smooth targets come from sync, and every sync step first reads the input, so a step never
    /// lands after the other Mac takes the display and a failed read never leads to a write.
    /// The read also paces the steps. Slider drags skip it: they are the user's own choice.
    private func drive() async {
        while targetLevel != nil {
            guard let display = await connectedDisplay() else {
                targetLevel = nil
                return
            }
            if smoothTarget {
                guard await readInput(display) else {
                    targetLevel = nil
                    return
                }
                // Forget the sync level, so sync rewrites it when the display shows this Mac again.
                guard currentInput == thisInput.rawValue else {
                    targetLevel = nil
                    lastSynced = nil
                    return
                }
            }
            // The read awaited, so a newer target may have replaced the old one.
            guard let target = targetLevel else { return }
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
        guard follow, !isDragging, !needsInputChoice, let level = BuiltInDisplay.brightness() else { return }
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
        // `drive` confirms the input before each step it writes.
        lastSynced = target
        request(target, smooth: true)
    }

    private func readInput(_ display: DDCDisplay) async -> Bool {
        guard let input = await display.read(.input) else {
            fail()
            return false
        }
        currentInput = input.current
        return true
    }

    // MARK: - Connection

    /// Returns the display, searching for it if needed. The sync loop passes `backingOff`,
    /// so with no display attached it searches every 5 s instead of on every tick.
    /// A search that finds no display stops the advertisement, since this Mac then shares no display.
    private func connectedDisplay(backingOff: Bool = false) async -> DDCDisplay? {
        if display == nil, !backingOff || Date.now >= nextDiscovery {
            display = await DDCDisplay.findExternal()
            if display == nil {
                nextDiscovery = Date.now.addingTimeInterval(5)
            }
            displayIdentity = display?.identity
            advertise()
            updatePeer()
        }
        displayName = display?.name
        return display
    }

    /// Drops the connection so the next call finds the display again, for example after a reconnect.
    /// Forgetting the last sync value makes the next tick retry the write. The advertisement stays,
    /// because a failed DDC call does not mean the display is gone.
    private func fail() {
        display = nil
        lastSynced = nil
        status = String(localized: "The display isn't responding. Check that DDC/CI is on.")
    }
}
