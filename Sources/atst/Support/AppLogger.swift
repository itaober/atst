import OSLog

enum AppLogger {
    private static let logger = Logger(subsystem: Branding.bundleIdentifier, category: "translation")

    static func log(_ message: String) {
        logger.debug("\(message, privacy: .private)")
    }

    /// Kept in the persistent log. Pass fixed wording only, never source text or replies.
    static func note(_ reason: String) {
        logger.notice("\(reason, privacy: .public)")
    }
}
