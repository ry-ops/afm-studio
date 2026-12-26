import SwiftUI
import AppKit
import AFMKit

@main
struct AFMStudioApp: App {
    @ViewState private var app = AppState()

    init() {
        // Lets the app behave normally even when launched as a bare executable (swift run).
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApp.activate() }
    }

    var body: some Scene {
        WindowGroup("AFM Studio", id: "main") {
            RootView()
                .environment(app)
                // Small enough to fit a 1024 × 640 point display with the Dock showing.
                .frame(minWidth: 800, minHeight: 420)
                .keepsWindowOnScreen()
        }
        .defaultWindowPlacement { _, context in
            // Open at 1320 × 860 when there's room, otherwise fill most of the visible screen.
            let visible = context.defaultDisplay.visibleRect
            return WindowPlacement(.center, size: CGSize(width: min(1320, visible.width * 0.94), height: min(860, visible.height * 0.94)))
        }
        .windowToolbarStyle(.unified)
        .commands {
            #if !APP_STORE
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { app.updates.checkNow() }.disabled(app.updates.checking)
            }
            #endif
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { app.newChat() }.keyboardShortcut("n")
            }
            CommandMenu("Go") {
                Button("Recipes") { app.pane = .recipes }.keyboardShortcut("1")
                Button("Structured Output") { app.pane = .structured }.keyboardShortcut("2")
                Button("Batch") { app.pane = .batch }.keyboardShortcut("3")
                Button("Compare") { app.pane = .compare }.keyboardShortcut("4")
                Button("Tokens") { app.pane = .tokens }.keyboardShortcut("5")
                Button("Benchmark") { app.pane = .bench }.keyboardShortcut("6")
                Button("History") { app.pane = .history }.keyboardShortcut("7")
                Button("Model") { app.pane = .model }.keyboardShortcut("8")
                Button(CLIAPIView.title) { app.pane = .cliAPI }.keyboardShortcut("9")
            }
        }

        MenuBarExtra("AFM Studio", systemImage: "sparkles") {
            QuickAskView().environment(app)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(app)
        }
    }
}
