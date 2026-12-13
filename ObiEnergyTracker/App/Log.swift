import Foundation
import os

/// Central loggers. Never log passwords, tokens or full request headers.
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "local.personal.ObiEnergyTracker"

    static let auth = Logger(subsystem: subsystem, category: "auth")
    static let api = Logger(subsystem: subsystem, category: "api")
    static let polling = Logger(subsystem: subsystem, category: "polling")
    static let store = Logger(subsystem: subsystem, category: "store")
    static let ui = Logger(subsystem: subsystem, category: "ui")
}
