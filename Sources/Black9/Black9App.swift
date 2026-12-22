import AppKit
import SwiftUI

@main
struct Black9App: App {
    @StateObject private var store = ChatStore()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Black9") {
            ContentView(store: store)
                .preferredColorScheme(store.settings.theme.colorScheme)
                .frame(minWidth: 820, minHeight: 560)
                .onAppear {
                    store.applyAppAppearance()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.terminateManagedProcesses()
                }
        }
        .defaultSize(width: 1080, height: 740)
    }
}
