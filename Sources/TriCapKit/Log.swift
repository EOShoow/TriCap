import Foundation
import os

/// TriCap logs to the unified log only. Capture has no network path; the optional OneDrive
/// helper has separate explicit authorization. No analytics or crash reporter. Log output stays on
/// the machine and is readable with `log stream --predicate 'subsystem == "app.tricap"'`.
public enum TriCapLog {
    public static let subsystem = "app.tricap"

    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let selection = Logger(subsystem: subsystem, category: "selection")
    public static let annotation = Logger(subsystem: subsystem, category: "annotation")
    public static let export = Logger(subsystem: subsystem, category: "export")
    public static let app = Logger(subsystem: subsystem, category: "app")
}
