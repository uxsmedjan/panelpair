import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--probe") {
            Probe.run()
        }
        DisplayBarApp.main()
    }
}

struct DisplayBarApp: App {
    @State private var controller = Controller()

    var body: some Scene {
        MenuBarExtra("DisplayBar", systemImage: "display") {
            PanelView(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}

/// `DisplayBar --probe` prints what the app sees, without starting the UI.
enum Probe {
    static func run() -> Never {
        Task {
            guard let display = await DDCDisplay.findExternal() else {
                print("no external display with an AV service")
                exit(1)
            }
            print("display: \(display.name)")
            for (label, code) in [("luminance", VCP.luminance), ("contrast", .contrast), ("input", .input)] {
                if let value = await display.read(code) {
                    print("\(label): \(value.current) / max \(value.max)")
                } else {
                    print("\(label): no valid reply")
                }
            }
            print("built-in brightness: \(BuiltInDisplay.brightness().map { String($0) } ?? "unavailable")")
            exit(0)
        }
        dispatchMain()
    }
}
