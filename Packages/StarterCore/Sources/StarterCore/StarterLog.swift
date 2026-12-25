import Foundation
import OSLog

public enum StarterLog {
    public static let subsystem = "com.ios-starter"

    public static func logger(_ category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}