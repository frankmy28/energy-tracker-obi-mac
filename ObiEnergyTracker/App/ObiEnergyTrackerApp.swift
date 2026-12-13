import SwiftUI

@main
struct ObiEnergyTrackerApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel.live()
        model.start()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        Window("Energy Tracker for OBI", id: "dashboard") {
            DashboardView()
                .environment(model)
        }
        .modelContainer(model.container)

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra {
            MenuBarContent()
                .environment(model)
        } label: {
            Label(model.menuBarTitle, systemImage: "bolt.fill")
                .labelStyle(.titleAndIcon)
        }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let reading = model.latestReading
        Text("Meter: \(reading.map { Formatters.kwh($0.meterReadingKwh) } ?? "–")")
        Text("Status: \(statusText)")
        if let error = model.lastError {
            Text("⚠︎ \(error)")
        }
        Divider()
        Button("Open Dashboard") {
            openWindow(id: "dashboard")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Refresh Now") { model.refreshNow() }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Energy Tracker for OBI") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusText: String {
        switch model.device?.isOnline ?? model.latestReading?.isOnline {
        case true?: "Online"
        case false?: "Offline"
        case nil: "Unknown"
        }
    }
}
