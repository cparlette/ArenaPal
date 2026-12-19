import SwiftUI
import AppKit
import ArenaPalCore

@MainActor
final class AppCoordinator: ObservableObject {
    let store: TrackerStore
    @Published private(set) var isNewerBuildAvailable = false

    private var hasStarted = false
    private let launchExecutableModDate: Date?
    private var updateCheckTimer: Timer?

    init() {
        if let exePath = Bundle.main.executableURL?.path,
           let attrs = try? FileManager.default.attributesOfItem(atPath: exePath),
           let modDate = attrs[.modificationDate] as? Date {
            self.launchExecutableModDate = modDate
        } else {
            self.launchExecutableModDate = nil
        }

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
        startUpdateMonitor()
        Task {
            await store.start()
        }
    }

    private func startUpdateMonitor() {
        checkForNewerBuild()
        updateCheckTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkForNewerBuild()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.checkForNewerBuild()
            }
        }
    }

    func checkForNewerBuild() {
        guard let launchDate = launchExecutableModDate,
              let exePath = Bundle.main.executableURL?.path,
              let attrs = try? FileManager.default.attributesOfItem(atPath: exePath),
              let currentModDate = attrs[.modificationDate] as? Date else {
            return
        }
        if currentModDate.timeIntervalSince(launchDate) > 1.0 {
            if !isNewerBuildAvailable {
                isNewerBuildAvailable = true
            }
        }
    }

    func relaunchApp() {
        let targetPath: String
        if Bundle.main.bundleURL.pathExtension == "app" {
            targetPath = Bundle.main.bundleURL.path
        } else if let exePath = Bundle.main.executableURL?.path {
            targetPath = exePath
        } else {
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.35 && open -n \"$1\"", "sh", targetPath]
        try? process.run()
        NSApplication.shared.terminate(nil)
    }
}

@main
struct ArenaPalApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("ArenaPal", id: "dashboard") {
            DashboardView(
                store: coordinator.store,
                isNewerBuildAvailable: coordinator.isNewerBuildAvailable,
                onRelaunchApp: { coordinator.relaunchApp() }
            )
            .onAppear {
                coordinator.startIfNeeded()
            }
        }

        MenuBarExtra("ArenaPal", systemImage: "suit.spade.fill") {
            if coordinator.isNewerBuildAvailable {
                Button("New Version Available — Relaunch") {
                    coordinator.relaunchApp()
                }
                Divider()
            }

            Button("Open Stats Dashboard") {
                openDashboardWindow()
            }

            Button("Simulate Live Match") {
                Task { await coordinator.store.simulateLiveMatch() }
            }

            Divider()

            Button("Relaunch ArenaPal") {
                coordinator.relaunchApp()
            }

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
