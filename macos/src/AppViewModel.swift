import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedTab: MainTab = .connect
    @Published var themeMode: AppThemeMode = .amoledDark {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: "dad_theme") }
    }
    @Published var safetyMode: SafetyMode = .readOnlyAudit {
        didSet { UserDefaults.standard.set(safetyMode.rawValue, forKey: "dad_safety") }
    }
    @Published var selectedBrand: PhoneBrand = .vivo

    @Published var adbTimeoutSeconds: Int = 12 {
        didSet { UserDefaults.standard.set(adbTimeoutSeconds, forKey: "dad_timeout") }
    }
    @Published var maxLogLines: Int = 2500 {
        didSet { UserDefaults.standard.set(maxLogLines, forKey: "dad_loglines") }
    }
    @Published var notificationMode: NotificationScheduleMode = .off {
        didSet { saveAndScheduleNotifications() }
    }
    @Published var reminderTime: Date = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date()) ?? Date() {
        didSet { saveAndScheduleNotifications() }
    }

    @Published var adbBinaryPath: String? = AdbRunner.shared.locateAdb()
    @Published var devices: [AdbDeviceItem] = []
    @Published var mdnsServices: [String] = []
    @Published var selectedSerial: String = ""

    @Published var pairAddress: String = ""
    @Published var pairCode: String = ""
    @Published var connectAddress: String = ""
    @Published var tcpipPort: String = "5555"

    @Published var isBusy: Bool = false
    @Published var statusBanner: String = "Ready — choose a device or connect over USB / Wi-Fi."
    @Published var statusIsError: Bool = false

    @Published var report: DiagnosticReport?
    @Published var lastDiagnosticError: String?
    @Published var logFilter: String = ""
    @Published var wizardIndex: Int = 0
    @Published var pendingRepair: RepairAction?
    @Published var typedConfirmationText: String = ""
    @Published var showDangerSheet: Bool = false

    init() {
        if let rawTheme = UserDefaults.standard.string(forKey: "dad_theme"),
           let mode = AppThemeMode(rawValue: rawTheme) { themeMode = mode }
        if let rawSafety = UserDefaults.standard.string(forKey: "dad_safety"),
           let sm = SafetyMode(rawValue: rawSafety) { safetyMode = sm }
        let savedTimeout = UserDefaults.standard.integer(forKey: "dad_timeout")
        if savedTimeout >= 5 { adbTimeoutSeconds = savedTimeout }
        let savedLogs = UserDefaults.standard.integer(forKey: "dad_loglines")
        if savedLogs >= 500 { maxLogLines = savedLogs }
        if let rawNotif = UserDefaults.standard.string(forKey: "dad_notif_mode"),
           let nm = NotificationScheduleMode(rawValue: rawNotif) { notificationMode = nm }
        let h = UserDefaults.standard.object(forKey: "dad_notif_hour") as? Int ?? 10
        let m = UserDefaults.standard.object(forKey: "dad_notif_min") as? Int ?? 0
        reminderTime = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    }

    var themeColors: ThemeColors { ThemeColors(themeMode: themeMode) }
    var selectedDevice: AdbDeviceItem? { devices.first(where: { $0.serial == selectedSerial }) }
    var isSelectedDeviceAuthorized: Bool { selectedDevice?.isAuthorized ?? false }
    var actionableFindings: [DiagnosticFinding] { (report?.findings ?? []).filter { $0.severity != .ok } }
    var filteredLogLines: [String] {
        let lines = report?.filteredLogs ?? []
        let q = logFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty ? lines : lines.filter { $0.lowercased().contains(q) }
    }

    private func saveAndScheduleNotifications() {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        let h = comps.hour ?? 10
        let m = comps.minute ?? 0
        UserDefaults.standard.set(notificationMode.rawValue, forKey: "dad_notif_mode")
        UserDefaults.standard.set(h, forKey: "dad_notif_hour")
        UserDefaults.standard.set(m, forKey: "dad_notif_min")
        NotificationService.shared.updateScheduledReminder(mode: notificationMode, hour: h, minute: m)
    }

    func refreshDevices() {
        isBusy = true
        setStatus("Scanning USB, Wi-Fi, and mDNS Wireless Debugging devices...")
        Task {
            let res = await AdbRunner.shared.listDevices(timeoutSeconds: adbTimeoutSeconds)
            self.adbBinaryPath = res.adbPath
            self.devices = res.devices
            self.mdnsServices = res.mdnsServices
            if self.selectedSerial.isEmpty || !res.devices.contains(where: { $0.serial == self.selectedSerial }) {
                self.selectedSerial = res.devices.first(where: { $0.isAuthorized })?.serial ?? res.devices.first?.serial ?? ""
            }
            self.isBusy = false
            if res.adbPath == nil {
                self.setStatus("adb binary not found on this Mac. Install android-platform-tools.", isError: true)
            } else if res.devices.isEmpty {
                self.setStatus("No devices connected yet. Plug in USB or Pair/Connect wirelessly.")
            } else if let sel = self.selectedDevice, !sel.isAuthorized {
                self.setStatus("Selected device \(sel.serial) is '\(sel.state)'. Unlock the phone and tap 'Allow USB debugging', then click Refresh.", isError: true)
            } else {
                self.setStatus("Found \(res.devices.count) device(s). Selected: \(self.selectedSerial)")
            }
        }
    }

    func pairWireless() {
        let addr = pairAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addr.isEmpty, !code.isEmpty else {
            setStatus("Enter both Pairing IP:Port and the 6-digit pairing code.", isError: true)
            return
        }
        isBusy = true
        setStatus("Pairing with \(addr)...")
        Task {
            let res = await AdbRunner.shared.pair(addr: addr, code: code, timeoutSeconds: adbTimeoutSeconds)
            self.isBusy = false
            if res.exitCode == 0 {
                let hostPart = addr.split(separator: ":").first.map(String.init) ?? ""
                if self.connectAddress.isEmpty && !hostPart.isEmpty { self.connectAddress = "\(hostPart):" }
                self.setStatus("Paired! Now enter the MAIN Wireless Debugging IP:Port and click Connect.")
            } else {
                self.setStatus("Pair failed: \(res.combined)", isError: true)
            }
        }
    }

    func connectWireless() {
        let addr = connectAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addr.isEmpty else {
            setStatus("Enter the IP:Port shown on the main Wireless Debugging screen.", isError: true)
            return
        }
        isBusy = true
        setStatus("Connecting to \(addr)...")
        Task {
            let res = await AdbRunner.shared.connect(addr: addr, timeoutSeconds: adbTimeoutSeconds)
            let list = await AdbRunner.shared.listDevices(timeoutSeconds: adbTimeoutSeconds)
            self.devices = list.devices
            self.mdnsServices = list.mdnsServices
            if list.devices.contains(where: { $0.serial == addr && $0.isAuthorized }) {
                self.selectedSerial = addr
                self.setStatus("Connected and authorized: \(addr)")
            } else {
                self.setStatus(res.combined.isEmpty ? "Check phone popup or port number." : res.combined, isError: res.exitCode != 0)
            }
            self.isBusy = false
        }
    }

    func switchUsbToWifi() {
        guard !selectedSerial.isEmpty else { setStatus("Select a USB-connected device first.", isError: true); return }
        let port = Int(tcpipPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 5555
        isBusy = true
        setStatus("Switching \(selectedSerial) to Wi-Fi TCP :\(port)...")
        Task {
            let out = await AdbRunner.shared.enableTcpIp(serial: selectedSerial, port: port, timeoutSeconds: adbTimeoutSeconds)
            let list = await AdbRunner.shared.listDevices(timeoutSeconds: adbTimeoutSeconds)
            self.devices = list.devices
            if let addr = out.connectedAddr, list.devices.contains(where: { $0.serial == addr }) { self.selectedSerial = addr }
            self.isBusy = false
            self.setStatus(out.message)
        }
    }

    func runDiagnostics() {
        guard !selectedSerial.isEmpty else {
            setStatus("Connect and select an authorized phone first.", isError: true)
            return
        }
        if let dev = selectedDevice, !dev.isAuthorized {
            let msg = "Device '\(dev.serial)' is in state '\(dev.state)' instead of 'device'. Unlock the phone, tap 'Allow USB debugging', click Refresh Devices, then Run Check."
            lastDiagnosticError = msg
            selectedTab = .diagnostics
            setStatus(msg, isError: true)
            return
        }
        let targetSerial = selectedSerial
        lastDiagnosticError = nil
        isBusy = true
        setStatus("Running AOSP multi-user & provisioning diagnostics on \(targetSerial)...")
        Task {
            do {
                let r = try await AdbRunner.shared.runFullDiagnostic(
                    serial: targetSerial,
                    timeoutSeconds: adbTimeoutSeconds,
                    maxLogLines: maxLogLines
                )
                self.lastDiagnosticError = nil
                self.report = r
                self.wizardIndex = 0
                self.selectedTab = .diagnostics
                self.isBusy = false
                self.setStatus("Scan complete on \(r.brand) \(r.model): \(r.failCount) failure(s), \(r.warnCount) warning(s).")
            } catch {
                self.isBusy = false
                self.lastDiagnosticError = error.localizedDescription
                if self.report?.serial != targetSerial {
                    self.report = nil
                }
                self.selectedTab = .diagnostics
                self.setStatus(error.localizedDescription, isError: true)
            }
        }
    }

    func requestRepair(_ action: RepairAction) {
        if safetyMode == .readOnlyAudit {
            let cmd = action.terminalCommand(serial: selectedSerial)
            copyToClipboard(cmd)
            setStatus("Read-Only Audit Mode is ON: copied Terminal command instead -> \(cmd)")
            return
        }
        pendingRepair = action
        typedConfirmationText = ""
        showDangerSheet = true
    }

    func confirmPendingRepair() {
        guard let action = pendingRepair else { return }
        if needsTypedPhrase(action) && typedConfirmationText.trimmingCharacters(in: .whitespacesAndNewlines) != expectedTypedPhrase(action) {
            setStatus("Confirmation text did not match. Cancelled.", isError: true)
            return
        }
        showDangerSheet = false
        pendingRepair = nil
        isBusy = true
        setStatus("Running \(action.title) on \(selectedSerial)...")
        Task {
            let res = await AdbRunner.shared.executeRepair(serial: selectedSerial, action: action, timeoutSeconds: adbTimeoutSeconds)
            if res.exitCode == 0 {
                self.setStatus("\(action.title) succeeded: \(res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)). Re-scanning...")
                do {
                    self.report = try await AdbRunner.shared.runFullDiagnostic(serial: selectedSerial, timeoutSeconds: adbTimeoutSeconds, maxLogLines: maxLogLines)
                    self.lastDiagnosticError = nil
                } catch {
                    self.lastDiagnosticError = error.localizedDescription
                    self.setStatus("\(action.title) ran, but re-scan failed: \(error.localizedDescription)", isError: true)
                }
            } else {
                self.setStatus("\(action.title) failed: \(res.combined)", isError: true)
            }
            self.isBusy = false
        }
    }

    func needsTypedPhrase(_ action: RepairAction) -> Bool {
        if case .removeUser(_, let isDisabled, let isManaged) = action { return !isDisabled || !isManaged }
        return false
    }

    func expectedTypedPhrase(_ action: RepairAction) -> String {
        if case .removeUser(let uid, _, let isManaged) = action {
            return isManaged ? "REMOVE PROFILE \(uid)" : "DELETE USER \(uid)"
        }
        return ""
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        setStatus("Copied to clipboard.")
    }

    func exportRedactedReport() {
        guard let report else { setStatus("Run a diagnostic scan first before exporting.", isError: true); return }
        let panel = NSSavePanel()
        panel.title = "Export Redacted Diagnostic Report"
        panel.allowedContentTypes = [.plainText]
        let safeModel = report.model.replacingOccurrences(of: " ", with: "_")
        panel.nameFieldStringValue = "DroidAdbDoctor_Report_\(safeModel).txt"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try report.rawRedactedText.write(to: url, atomically: true, encoding: .utf8)
                setStatus("Saved redacted report to \(url.lastPathComponent).")
            } catch {
                setStatus("Export failed: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func sendTestNotification() {
        NotificationService.shared.sendTestNotification { [weak self] msg in self?.setStatus(msg) }
    }

    func setStatus(_ msg: String, isError: Bool = false) {
        statusBanner = msg
        statusIsError = isError
    }
}
