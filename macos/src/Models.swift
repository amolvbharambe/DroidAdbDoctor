import Foundation

enum AppThemeMode: String, CaseIterable, Identifiable {
    case amoledDark = "AMOLED Black"
    case dark = "Dark"
    case light = "Light"
    case system = "System"

    var id: String { rawValue }
}

enum SafetyMode: String, CaseIterable, Identifiable {
    case readOnlyAudit = "Read-Only Audit"
    case guidedWizard = "Guided Auto-Fix"
    case adminQuickFix = "Quick-Fix"

    var id: String { rawValue }

    var shortSummary: String {
        switch self {
        case .readOnlyAudit:
            return "Scans only; blocks changes and copies Terminal commands."
        case .guidedWizard:
            return "Walks step-by-step through issues and confirms before each fix."
        case .adminQuickFix:
            return "Enables direct repair buttons (destructive actions still require Red confirmation)."
        }
    }
}

enum NotificationScheduleMode: String, CaseIterable, Identifiable {
    case off = "Off"
    case daily = "Daily"
    case weekly = "Weekly"

    var id: String { rawValue }
}

enum MainTab: String, CaseIterable, Identifiable {
    case connect = "Connect & Brand Setup"
    case diagnostics = "Diagnostics & Repair"
    case logs = "Logs & Redacted Export"
    case settings = "Settings, Tips & About"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .connect: return "cable.connector"
        case .diagnostics: return "stethoscope"
        case .logs: return "doc.text.magnifyingglass"
        case .settings: return "gearshape"
        }
    }
}

enum PhoneBrand: String, CaseIterable, Identifiable {
    case vivo = "Vivo / iQOO"
    case samsung = "Samsung Galaxy"
    case oneplus = "OnePlus / Oppo / Realme"
    case xiaomi = "Xiaomi / Redmi / POCO"
    case pixel = "Pixel / Motorola / Stock"

    var id: String { rawValue }

    var osLabel: String {
        switch self {
        case .vivo: return "FuntouchOS / OriginOS"
        case .samsung: return "One UI"
        case .oneplus: return "OxygenOS / ColorOS / realme UI"
        case .xiaomi: return "HyperOS / MIUI"
        case .pixel: return "Stock Android"
        }
    }

    var steps: [String] {
        switch self {
        case .vivo:
            return [
                "Open Settings -> About phone -> Software information.",
                "Tap 'Build number' 7 times and enter the screen PIN/pattern.",
                "Open Settings -> System -> Developer options and switch it ON.",
                "Turn ON 'USB debugging' and 'Wireless debugging' (tap the text 'Wireless debugging' to see Pair code & IP:Port).",
                "Vivo extra: Enable 'USB debugging (Security settings)' or 'Disable permission monitoring' if shell fixes report permission errors."
            ]
        case .samsung:
            return [
                "Open Settings -> About phone -> Software information.",
                "Tap 'Build number' 7 times and enter the screen PIN/pattern.",
                "Return to Settings, scroll to the bottom, and open Developer options.",
                "Turn ON 'USB debugging' and 'Wireless debugging'."
            ]
        case .oneplus:
            return [
                "Open Settings -> About device -> Version.",
                "Tap 'Version number' (or 'Build number') 7 times and enter PIN.",
                "Open Settings -> System & update (or Additional settings) -> Developer options.",
                "Turn ON 'USB debugging' and 'Wireless debugging'.",
                "Scroll to the bottom and toggle 'Disable permission monitoring' if ADB shell commands need it."
            ]
        case .xiaomi:
            return [
                "Open Settings -> About phone.",
                "Tap 'OS version' (or 'MIUI version') 7 times.",
                "Open Settings -> Additional settings -> Developer options.",
                "Turn ON 'USB debugging', 'Wireless debugging', AND 'USB debugging (Security settings)'."
            ]
        case .pixel:
            return [
                "Open Settings -> About phone.",
                "Tap 'Build number' 7 times and enter the screen PIN/pattern.",
                "Open Settings -> System -> Developer options.",
                "Turn ON 'USB debugging' and 'Wireless debugging'."
            ]
        }
    }
}

struct AdbDeviceItem: Identifiable, Hashable {
    let serial: String
    let state: String
    let detail: String
    let isWifi: Bool

    var id: String { serial }
    var isAuthorized: Bool { state == "device" }
}

enum FindingSeverity: String {
    case ok = "OK"
    case warn = "WARN"
    case fail = "FAIL"
}

enum RepairAction: Identifiable, Equatable {
    case removeUser(userId: Int, isDisabledFlag: Bool, isManagedProfile: Bool)
    case clearDpcCache(packageName: String)
    case restorePackage(packageName: String)

    var id: String {
        switch self {
        case .removeUser(let uid, _, _): return "remove_\(uid)"
        case .clearDpcCache(let pkg): return "reset_\(pkg)"
        case .restorePackage(let pkg): return "restore_\(pkg)"
        }
    }

    var title: String {
        switch self {
        case .removeUser(let uid, _, _): return "Remove Stuck User \(uid)"
        case .clearDpcCache(let pkg): return "Clear \(pkg)"
        case .restorePackage(let pkg): return "Re-Enable \(pkg)"
        }
    }

    var isDestructive: Bool {
        switch self {
        case .removeUser, .clearDpcCache: return true
        case .restorePackage: return false
        }
    }

    func terminalCommand(serial: String) -> String {
        let sFlag = serial.isEmpty ? "" : "-s \(serial) "
        switch self {
        case .removeUser(let uid, _, _):
            return "adb \(sFlag)shell pm remove-user \(uid)"
        case .clearDpcCache(let pkg):
            return "adb \(sFlag)shell pm clear \(pkg)"
        case .restorePackage(let pkg):
            return "adb \(sFlag)shell pm enable --user 0 \(pkg)"
        }
    }
}

struct DiagnosticFinding: Identifiable {
    let id = UUID()
    let severity: FindingSeverity
    let category: String
    let title: String
    let plainEnglish: String
    let technicalDetail: String
    let suggestedTerminalCommand: String?
    let repairAction: RepairAction?
    let helpTopicKey: String
}

struct UserProfileInfo: Identifiable {
    let userId: Int
    let name: String
    let flagsHex: String
    let flagLabels: String
    let userType: String
    let state: String
    let createdAgo: String
    let isManagedProfile: Bool
    let isDisabled: Bool
    let isCloneOrXSpace: Bool

    var id: Int { userId }
}

struct DiagnosticReport {
    let timestamp: Date
    let serial: String
    let manufacturer: String
    let brand: String
    let model: String
    let androidVersion: String
    let sdkLevel: String
    let buildDisplay: String
    let maxSwitchableUsers: String
    let users: [UserProfileInfo]
    let findings: [DiagnosticFinding]
    let filteredLogs: [String]
    let rawRedactedText: String

    var failCount: Int { findings.filter { $0.severity == .fail }.count }
    var warnCount: Int { findings.filter { $0.severity == .warn }.count }
    var okCount: Int { findings.filter { $0.severity == .ok }.count }
}

struct VersionHistoryItem: Identifiable {
    let id = UUID()
    let version: String
    let build: String
    let date: String
    let notes: String
}

enum AppMetadata {
    static var versionName: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var versionBadge: String {
        "v\(versionName) (Build \(buildNumber))"
    }

    static let developerName = "Amol Vasant Bharambe"
    static let githubRepoURL = "https://github.com/amolvbharambe/DroidAdbDoctor"
    static let versionHistory: [VersionHistoryItem] = [
        VersionHistoryItem(
            version: "1.0.2",
            build: "3",
            date: "2026-12-17",
            notes: "Filtered adbd shell command-echo lines from logcat diagnostics so the tool never flags its own 'logcat -d -t ... ServiceSpecificException' command string as a provisioning failure."
        ),
        VersionHistoryItem(
            version: "1.0.1",
            build: "2",
            date: "2026-12-17",
            notes: "Fixed Run Check showing empty 'Unknown' reports & false Missing Package failures on ADB errors/timeouts: added get-state preflight check, key=value prop parsing, POSIX shell compatibility (replaced grep -m1), 30s timeout floor, partial-output capture, real red error cards, and scrollable sidebar so Safety Mode never clips."
        ),
        VersionHistoryItem(
            version: "1.0.0",
            build: "1",
            date: "2026-12-17",
            notes: "Initial open-source release: USB/mDNS/Wireless ADB pairing & connect, per-brand ADB enable guides, AOSP multi-user & ManagedProvisioning diagnostics, Read-Only Audit & Guided Auto-Fix modes, redacted logcat export, AMOLED True Black theme, custom scheduled reminders, and ? help."
        )
    ]
}
