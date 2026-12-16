import OSLog

enum AppLogger {
    private static let logger = Logger(subsystem: Branding.bundleIdentifier, category: "translation")

    static func log(_ message: String) {
        logger.debug("\(message, privacy: .private)")
    }
}
