import AppKit
import SwiftUI

/// The menu bar extra. The HIG asks for a menu, not a popover, when a menu bar extra is clicked,
/// so this is a native menu like the system's Sound and Display menus: a brightness slider,
/// a follow toggle, the Macs as a checked group, and settings below. The other Mac appears
/// only while it is found on the local network with the same display.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let controller: Controller
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    private let headerItem = NSMenuItem.sectionHeader(title: "")
    private let sliderItem = NSMenuItem()
    private let followItem = NSMenuItem(title: "Följ MacBookens ljusstyrka", action: nil, keyEquivalent: "")
    private let showSeparator = NSMenuItem.separator()
    private let showHeader = NSMenuItem.sectionHeader(title: "Visa")
    private let thisMacItem = NSMenuItem()
    private let otherMacItem = NSMenuItem()
    private let inputsItem = NSMenuItem(title: "Ingång", action: nil, keyEquivalent: "")
    private let inputsMenu = NSMenu()
    private let thisInputHeader = NSMenuItem.sectionHeader(title: "")
    private var thisInputItems: [NSMenuItem] = []
    private let resetCurveItem = NSMenuItem(title: "Återställ ljusstyrkekurvan", action: nil, keyEquivalent: "")
    private let statusLineItem = NSMenuItem()

    init(controller: Controller) {
        self.controller = controller
        super.init()
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "display", accessibilityDescription: "DisplayBar")
            button.toolTip = "DisplayBar"
        }
        buildMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        update()
    }

    /// Ends a slider drag whose end the slider never reported, so sync cannot stay paused.
    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        controller.endBrightnessDrag()
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        // Show cached state at once, then the display's current values once DDC answers.
        Task {
            await controller.refresh()
            update()
        }
    }

    // MARK: - Building

    private func buildMenu() {
        menu.autoenablesItems = false
        inputsMenu.autoenablesItems = false

        let row = NSHostingView(rootView: BrightnessRow(controller: controller))
        row.frame = NSRect(origin: .zero, size: row.fittingSize)
        sliderItem.view = row

        followItem.target = self
        followItem.action = #selector(toggleFollow)

        // Connected devices may carry icons, the same for every item in the group.
        for (item, action) in [(thisMacItem, #selector(showThisMac)), (otherMacItem, #selector(showOtherMac))] {
            item.image = NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: nil)
            item.target = self
            item.action = action
        }

        thisInputItems = InputSource.allCases.map { source in
            let item = NSMenuItem(title: source.label, action: #selector(chooseThisInput), keyEquivalent: "")
            item.tag = source.rawValue
            item.target = self
            return item
        }
        inputsMenu.items = [thisInputHeader] + thisInputItems
        inputsItem.submenu = inputsMenu

        resetCurveItem.target = self
        resetCurveItem.action = #selector(resetCurve)
        statusLineItem.isEnabled = false
        statusLineItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Varning")

        let quitItem = NSMenuItem(title: "Avsluta DisplayBar", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self

        menu.items = [
            headerItem, sliderItem, followItem,
            showSeparator, showHeader, thisMacItem, otherMacItem,
            .separator(), inputsItem, resetCurveItem, statusLineItem,
            .separator(), quitItem,
        ]
    }

    /// Copies the controller's state into the menu. Safe while the menu is open.
    private func update() {
        let hasDisplay = controller.displayName != nil
        headerItem.title = controller.displayName ?? "Ingen extern skärm hittades"
        for item in [sliderItem, followItem, showSeparator, showHeader, thisMacItem, otherMacItem] {
            item.isHidden = !hasDisplay
        }
        followItem.state = controller.follow ? .on : .off

        let peer = controller.peer
        thisMacItem.title = controller.thisName
        thisMacItem.toolTip = controller.thisInput.label
        thisMacItem.state = controller.shownSide == .thisMac ? .on : .off
        // A guessed input that another Mac claims would switch to that Mac instead.
        thisMacItem.isEnabled = !controller.needsInputChoice
        otherMacItem.isHidden = !hasDisplay || peer == nil
        otherMacItem.title = peer?.name ?? ""
        otherMacItem.toolTip = peer.flatMap { InputSource(rawValue: $0.input)?.label }
        otherMacItem.state = controller.shownSide == .otherMac ? .on : .off

        thisInputHeader.title = controller.thisName
        for item in thisInputItems { item.state = item.tag == controller.thisInput.rawValue ? .on : .off }

        resetCurveItem.isEnabled = controller.hasLearnedCurve
        statusLineItem.title = controller.notice ?? ""
        statusLineItem.isHidden = controller.notice == nil
    }

    // MARK: - Actions

    @objc private func toggleFollow() {
        controller.follow.toggle()
    }

    @objc private func showThisMac() {
        controller.show(.thisMac)
    }

    @objc private func showOtherMac() {
        controller.show(.otherMac)
    }

    @objc private func chooseThisInput(_ item: NSMenuItem) {
        if let source = InputSource(rawValue: item.tag) { controller.chooseThisInput(source) }
    }

    @objc private func resetCurve() {
        controller.resetCurve()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

/// The brightness row inside the menu: the standard system slider with sun icons,
/// so it takes on the system's Liquid Glass appearance while dragged.
struct BrightnessRow: View {
    var controller: Controller

    var body: some View {
        Slider(
            value: Binding(get: { controller.brightness }, set: { controller.dragBrightness(to: $0) }),
            in: 0...1
        ) {
            Text("Ljusstyrka")
        } minimumValueLabel: {
            Image(systemName: "sun.min")
        } maximumValueLabel: {
            Image(systemName: "sun.max")
        } onEditingChanged: { editing in
            if !editing { controller.endBrightnessDrag() }
        }
        .labelsHidden()
        .help("Ljusstyrka \(Int((controller.brightness * 100).rounded())) %")
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(width: 260)
    }
}
