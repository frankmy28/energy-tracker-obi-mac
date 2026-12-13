import AppKit
import UniformTypeIdentifiers

@MainActor
enum CSVExportController {
    /// Shows a save panel and writes all readings as CSV. Returns a message for the user, or nil if cancelled.
    static func export(_ readings: [any ReadingRecord]) -> String? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "obi-readings-\(Date().formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try CSVExporter.csv(for: readings).write(to: url, atomically: true, encoding: .utf8)
            Log.ui.info("Exported \(readings.count, privacy: .public) readings")
            return String(localized: "Saved \(readings.count) readings to \(url.lastPathComponent).")
        } catch {
            Log.ui.error("CSV export failed: \(error.localizedDescription, privacy: .public)")
            return String(localized: "Export failed: \(error.localizedDescription)")
        }
    }
}
