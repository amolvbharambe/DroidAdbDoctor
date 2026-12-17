import Foundation
import UserNotifications

final class NotificationService {
    static let shared = NotificationService()
    private let reminderId = "com.droidadbdoctor.scheduled_reminder"
    private init() {}

    private var canUseUNCenter: Bool { Bundle.main.bundleIdentifier != nil }

    func sendTestNotification(completion: @escaping (String) -> Void) {
        let title = "DroidAdbDoctor \(AppMetadata.versionBadge)"
        let body = "Scheduled AOSP & ADB diagnostic check reminder test alert."
        if canUseUNCenter {
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound]) { granted, err in
                if granted {
                    let content = UNMutableNotificationContent()
                    content.title = title; content.body = body; content.sound = .default
                    center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { addErr in
                        DispatchQueue.main.async {
                            if let addErr {
                                _ = self.sendAppleScriptFallback(title: title, body: body)
                                completion("Used AppleScript fallback (\(addErr.localizedDescription)).")
                            } else {
                                completion("Native macOS notification delivered.")
                            }
                        }
                    }
                } else {
                    let ok = self.sendAppleScriptFallback(title: title, body: body)
                    DispatchQueue.main.async {
                        completion(ok ? "Delivered via AppleScript notification fallback." : (err?.localizedDescription ?? "Enable notifications in System Settings."))
                    }
                }
            }
        } else {
            let ok = sendAppleScriptFallback(title: title, body: body)
            DispatchQueue.main.async { completion(ok ? "Delivered notification." : "Notification failed.") }
        }
    }

    func updateScheduledReminder(mode: NotificationScheduleMode, hour: Int, minute: Int) {
        guard canUseUNCenter else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [reminderId])
        guard mode != .off else { return }

        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "DroidAdbDoctor Audit Reminder"
            content.body = "Reminder to run scheduled Android multi-user & provisioning checks."
            content.sound = .default

            var comps = DateComponents(); comps.hour = hour; comps.minute = minute
            if mode == .weekly { comps.weekday = 2 }
            center.add(UNNotificationRequest(identifier: self.reminderId, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)))
        }
    }

    private func sendAppleScriptFallback(title: String, body: String) -> Bool {
        let safeTitle = title.replacingOccurrences(of: "\"", with: "'")
        let safeBody = body.replacingOccurrences(of: "\"", with: "'")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", "display notification \"\(safeBody)\" with title \"\(safeTitle)\""]
        do { try proc.run(); proc.waitUntilExit(); return proc.terminationStatus == 0 } catch { return false }
    }
}
