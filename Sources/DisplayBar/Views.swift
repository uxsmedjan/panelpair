import AppKit
import SwiftUI

/// The menu bar panel: input switch, brightness pill with follow button, and a footer.
struct PanelView: View {
    @Bindable var controller: Controller

    var body: some View {
        VStack(spacing: 10) {
            if controller.displayName != nil {
                InputSwitch(controller: controller)
                HStack(spacing: 8) {
                    PillSlider(
                        value: controller.brightness,
                        onChange: { controller.dragBrightness(to: $0) },
                        onCommit: { controller.endBrightnessDrag() }
                    )
                    FollowButton(isOn: $controller.follow)
                }
            }
            HStack(spacing: 6) {
                footerText
                Spacer(minLength: 8)
                SettingsMenu(controller: controller)
            }
        }
        .padding(12)
        .frame(width: 260)
        // The panel gives its first control focus when it opens, and the system focus ring
        // then frames the first switch segment. Keyboard control still works without it.
        .focusEffectDisabled()
        .task { await controller.refresh() }
    }

    @ViewBuilder private var footerText: some View {
        if let status = controller.status {
            Label(status, systemImage: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .lineLimit(2)
        } else {
            Text(controller.displayName ?? "Ingen extern skärm hittades")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// Two-segment switch between this Mac and the other Mac. The input names show as tooltips.
struct InputSwitch: View {
    var controller: Controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            segment(.thisMac, title: "Den här", fullTitle: "Den här Macen", input: controller.thisInput)
            segment(.otherMac, title: "Andra", fullTitle: "Andra Macen", input: controller.otherInput)
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: controller.shownSide)
    }

    private func segment(_ side: Side, title: String, fullTitle: String, input: InputSource) -> some View {
        let active = controller.shownSide == side
        return Button {
            controller.show(side)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 13))
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                    .foregroundStyle(Color.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                        .matchedGeometryEffect(id: "selection", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(fullTitle) · \(input.label)")
        .accessibilityLabel("Visa \(fullTitle.lowercased())")
        .accessibilityValue(input.label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Control Center style brightness pill. `value` is a fraction of the maximum.
struct PillSlider: View {
    var value: Double
    var onChange: (Double) -> Void
    var onCommit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.1))
                Capsule()
                    .fill(Color.white)
                    .overlay(
                        Capsule().strokeBorder(Color.black.opacity(colorScheme == .dark ? 0 : 0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                    .frame(width: max(geometry.size.height, geometry.size.width * value))
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.5))
                    .padding(.leading, 8)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        onChange(min(max(drag.location.x / geometry.size.width, 0), 1))
                    }
                    .onEnded { _ in
                        isDragging = false
                        onCommit()
                    }
            )
        }
        .frame(height: 26)
        .animation(isDragging || reduceMotion ? nil : .easeOut(duration: 0.2), value: value)
        .focusable()
        .onKeyPress(.leftArrow) { step(-0.05) }
        .onKeyPress(.rightArrow) { step(0.05) }
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { value }, set: { onChange($0); onCommit() }),
                in: 0...1
            ) { Text("Ljusstyrka") }
        }
    }

    private func step(_ delta: Double) -> KeyPress.Result {
        onChange(min(max(value + delta, 0), 1))
        onCommit()
        return .handled
    }
}

/// Round toggle for following the built-in display, filled with the accent color when on.
struct FollowButton: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Image(systemName: "link")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(isOn ? Color.accentColor : Color.primary.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isOn ? "Följer MacBookens ljusstyrka" : "Följ MacBookens ljusstyrka")
        .accessibilityLabel("Följ MacBookens ljusstyrka")
        .accessibilityValue(isOn ? "På" : "Av")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Gear menu with the input settings, curve reset and quit.
struct SettingsMenu: View {
    @Bindable var controller: Controller

    var body: some View {
        Menu {
            Picker("Den här Macen", selection: $controller.thisInput) {
                ForEach(InputSource.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Andra Macen", selection: $controller.otherInput) {
                ForEach(InputSource.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            Divider()
            Button("Återställ ljusstyrkekurvan") { controller.resetCurve() }
                .disabled(!controller.hasLearnedCurve)
            Divider()
            Button("Avsluta DisplayBar") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Inställningar")
        .accessibilityLabel("Inställningar")
    }
}
