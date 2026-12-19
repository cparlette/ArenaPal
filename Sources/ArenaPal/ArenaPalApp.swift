import SwiftUI
import AppKit
import ArenaPalCore

@MainActor
final class AppCoordinator: ObservableObject {
    let store: TrackerStore
    private var hasStarted = false

    init() {
        do {
            self.store = try TrackerStore()
        } catch {
            fatalError("Failed to initialize ArenaPal database: \(error)")
        }
    }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        if let iconURL = Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
        Task {
            await store.start()
        }
    }
}

@main
struct ArenaPalApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("ArenaPal", id: "dashboard") {
            DashboardView(store: coordinator.store)
                .onAppear {
                    coordinator.startIfNeeded()
                }
        }

        MenuBarExtra("ArenaPal", systemImage: "suit.spade.fill") {
            Button("Open Stats Dashboard") {
                openDashboardWindow()
            }

            Button("Simulate Live Match") {
                Task { await coordinator.store.simulateLiveMatch() }
            }

            Divider()

            Button("Quit ArenaPal") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    private func openDashboardWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        openWindow(id: "dashboard")
    }
}
