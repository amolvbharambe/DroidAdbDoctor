import Foundation

struct AdbCmdOutput {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    var combined: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum AdbDiagnosticError: LocalizedError {
    case adbNotFound
    case deviceNotReady(serial: String, state: String, detail: String)
    case shellFailed(serial: String, exitCode: Int32, detail: String)
    case incompleteOutput(serial: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .adbNotFound:
            return "adb binary was not found on this Mac. Install with: brew install --cask android-platform-tools"
        case .deviceNotReady(let serial, let state, let detail):
            let s = state.lowercased()
            if s.contains("unauthorized") || detail.lowercased().contains("unauthorized") {
                return "Device '\(serial)' is UNAUTHORIZED. Unlock the phone screen, tap 'Allow USB debugging' (check 'Always allow'), click Refresh Devices, then Run Check."
            }
            if s.contains("offline") || detail.lowercased().contains("offline") {
                return "Device '\(serial)' is OFFLINE. Unplug/replug the cable or toggle USB/Wireless Debugging off and on, then click Refresh Devices."
            }
            let extra = detail.isEmpty ? (state.isEmpty ? "not connected" : state) : detail
            return "Device '\(serial)' is not ready (\(extra)). Click Refresh Devices and confirm it shows state 'device'."
        case .shellFailed(let serial, let code, let detail):
            let snippet = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if code == 124 {
                return "ADB diagnostic script timed out on '\(serial)'. Check USB cable/Wi-Fi signal or raise ADB Timeout in Settings. Detail: \(snippet)"
            }
            return "ADB command failed on '\(serial)' (exit \(code)): \(snippet.isEmpty ? "no output returned" : snippet)"
        case .incompleteOutput(let serial, let detail):
            return "ADB returned incomplete diagnostic data for '\(serial)'. No fake report generated. Detail: \(detail)"
        }
    }
}

final class AdbRunner: @unchecked Sendable {
    static let shared = AdbRunner()
    private init() {}

    func locateAdb() -> String? {
        let candidates = [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "\(NSHomeDirectory())/Library/Android/sdk/platform-tools/adb"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        let res = runProcessSync(executable: "/usr/bin/which", arguments: ["adb"], timeoutSeconds: 3)
        let path = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!path.isEmpty && FileManager.default.isExecutableFile(atPath: path)) ? path : nil
    }

    func runAdb(_ args: [String], timeoutSeconds: Int = 12) async -> AdbCmdOutput {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let adbPath = self.locateAdb() else {
                    cont.resume(returning: AdbCmdOutput(exitCode: 127, stdout: "", stderr: "adb not found. Install with: brew install --cask android-platform-tools"))
                    return
                }
                cont.resume(returning: self.runProcessSync(executable: adbPath, arguments: args, timeoutSeconds: timeoutSeconds))
            }
        }
    }

    private func runProcessSync(executable: String, arguments: [String], timeoutSeconds: Int) -> AdbCmdOutput {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let homeDir = NSHomeDirectory()
        if env["HOME"]?.isEmpty ?? true { env["HOME"] = homeDir }
        let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let extraBins = "/opt/homebrew/bin:/usr/local/bin:\(homeDir)/Library/Android/sdk/platform-tools"
        if !basePath.contains("/opt/homebrew/bin") {
            env["PATH"] = "\(extraBins):\(basePath)"
        }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let dataLock = NSLock()
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let handle = outPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                dataLock.lock()
                outData.append(chunk)
                dataLock.unlock()
            }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let handle = errPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                dataLock.lock()
                errData.append(chunk)
                dataLock.unlock()
            }
            group.leave()
        }

        do {
            try proc.run()
        } catch {
            return AdbCmdOutput(exitCode: 1, stdout: "", stderr: error.localizedDescription)
        }

        let effectiveTimeout = max(2, timeoutSeconds)
        let waitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in waitSem.signal() }
        if waitSem.wait(timeout: .now() + .seconds(effectiveTimeout)) == .timedOut {
            proc.terminate()
            _ = waitSem.wait(timeout: .now() + .seconds(1))
            _ = group.wait(timeout: .now() + .seconds(1))
            dataLock.lock()
            let partialOut = String(data: outData, encoding: .utf8) ?? ""
            let partialErr = String(data: errData, encoding: .utf8) ?? ""
            dataLock.unlock()
            let timeoutMsg = "Command timed out after \(effectiveTimeout)s"
            let combinedErr = partialErr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? timeoutMsg
                : "\(timeoutMsg) (\(partialErr.trimmingCharacters(in: .whitespacesAndNewlines)))"
            return AdbCmdOutput(exitCode: 124, stdout: partialOut, stderr: combinedErr)
        }

        _ = group.wait(timeout: .now() + .seconds(2))
        dataLock.lock()
        let outStr = String(data: outData, encoding: .utf8) ?? ""
        let errStr = String(data: errData, encoding: .utf8) ?? ""
        dataLock.unlock()
        return AdbCmdOutput(exitCode: proc.terminationStatus, stdout: outStr, stderr: errStr)
    }

    func listDevices(timeoutSeconds: Int) async -> (devices: [AdbDeviceItem], mdnsServices: [String], adbPath: String?) {
        let path = locateAdb()
        let devRes = await runAdb(["devices", "-l"], timeoutSeconds: timeoutSeconds)
        var list: [AdbDeviceItem] = []
        for line in devRes.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("List of devices") || trimmed.hasPrefix("*") { continue }
            let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2 else { continue }
            let serial = String(parts[0])
            let state = String(parts[1])
            let detail = parts.dropFirst(2).joined(separator: " ")
            list.append(AdbDeviceItem(serial: serial, state: state, detail: detail, isWifi: serial.contains(":")))
        }

        let mdnsRes = await runAdb(["mdns", "services"], timeoutSeconds: timeoutSeconds)
        let mdnsLines = mdnsRes.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("List of discovered") }

        return (list, mdnsLines, path)
    }

    func pair(addr: String, code: String, timeoutSeconds: Int) async -> AdbCmdOutput {
        await runAdb(["pair", addr, code], timeoutSeconds: timeoutSeconds)
    }

    func connect(addr: String, timeoutSeconds: Int) async -> AdbCmdOutput {
        await runAdb(["connect", addr], timeoutSeconds: timeoutSeconds)
    }

    func enableTcpIp(serial: String, port: Int, timeoutSeconds: Int) async -> (message: String, connectedAddr: String?) {
        let res = await runAdb(["-s", serial, "tcpip", "\(port)"], timeoutSeconds: timeoutSeconds)
        if res.exitCode != 0 {
            return (res.combined.isEmpty ? "tcpip failed" : res.combined, nil)
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let ipRes = await runAdb(["-s", serial, "shell", "ip route 2>/dev/null | awk '/src /{for(i=1;i<=NF;i++) if($i==\"src\") print $(i+1)}' | head -n 1"], timeoutSeconds: timeoutSeconds)
        let ip = ipRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ip.isEmpty {
            let target = "\(ip):\(port)"
            let conn = await runAdb(["connect", target], timeoutSeconds: timeoutSeconds)
            return ("Switched to TCP :\(port). Connect output: \(conn.combined)", target)
        }
        return ("TCP :\(port) enabled. Connect using adb connect <PHONE_IP>:\(port)", nil)
    }

    func runFullDiagnostic(serial: String, timeoutSeconds: Int, maxLogLines: Int) async throws -> DiagnosticReport {
        guard locateAdb() != nil else {
            throw AdbDiagnosticError.adbNotFound
        }

        let stateRes = await runAdb(["-s", serial, "get-state"], timeoutSeconds: 8)
        let devState = stateRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard stateRes.exitCode == 0, devState == "device" else {
            throw AdbDiagnosticError.deviceNotReady(serial: serial, state: devState, detail: stateRes.combined)
        }

        let script = """
        echo "@@PROPS@@";
        echo "mfr=$(getprop ro.product.manufacturer 2>/dev/null)";
        echo "brand=$(getprop ro.product.brand 2>/dev/null)";
        echo "model=$(getprop ro.product.model 2>/dev/null)";
        echo "rel=$(getprop ro.build.version.release 2>/dev/null)";
        echo "sdk=$(getprop ro.build.version.sdk 2>/dev/null)";
        echo "disp=$(getprop ro.build.display.id 2>/dev/null)";
        echo "@@USERS_LIST@@";
        pm list users 2>/dev/null || true;
        pm get-max-users 2>/dev/null || true;
        echo "@@DUMPSYS_USER@@";
        dumpsys user 2>/dev/null || true;
        echo "@@DUMPSYS_DPM@@";
        dumpsys device_policy 2>/dev/null | head -n 160 || true;
        echo "@@PKGS_ALL@@";
        PKGS=$(pm list packages --user 0 2>/dev/null || true);
        printf "%s\\n" "$PKGS";
        echo "@@PKGS_DIS@@";
        pm list packages -d --user 0 2>/dev/null || true;
        echo "@@PKGS_VER@@";
        for p in com.android.managedprovisioning com.google.android.apps.work.clouddpc com.afwsamples.testdpc com.google.android.gms; do
          if printf "%s\\n" "$PKGS" | grep -qx "package:$p"; then
            v=$(dumpsys package "$p" 2>/dev/null | grep 'versionName=' | head -n 1);
            [ -n "$v" ] && echo "$p|$v";
          fi;
        done;
        echo "@@SETTINGS@@";
        echo "dev_prov=$(settings get global device_provisioned 2>/dev/null)";
        echo "user_setup=$(settings get secure user_setup_complete 2>/dev/null)";
        echo "adb_on=$(settings get global adb_enabled 2>/dev/null)";
        echo "adb_wifi=$(settings get global adb_wifi_enabled 2>/dev/null)";
        echo "dev_opts=$(settings get global development_settings_enabled 2>/dev/null)";
        echo "dns_mode=$(settings get global private_dns_mode 2>/dev/null)";
        echo "dns_host=$(settings get global private_dns_specifier 2>/dev/null)";
        echo "vpn=$(ip link show 2>/dev/null | grep -E 'tun[0-9]|ppp[0-9]' || true)";
        echo "@@LOGCAT@@";
        logcat -d -t \(maxLogLines) 2>/dev/null | grep -iE 'Provisioning|VoltronMP|clouddpc|DevicePolicy|UserManager|ManagedProvisioning|CreateManagedProfile|RollbackWorker|ServiceSpecificException|canAddMoreUsers|User limit' | grep -vE '[VDIWEFA][/ ]+adbd' | tail -n 100 || true;
        echo "@@END@@"
        """

        let res = await runAdb(["-s", serial, "shell", script], timeoutSeconds: max(timeoutSeconds, 30))
        if res.exitCode != 0 {
            let errDetail = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(res.stdout.prefix(300))
                : res.combined
            throw AdbDiagnosticError.shellFailed(serial: serial, exitCode: res.exitCode, detail: errDetail)
        }

        let sections = splitSections(res.stdout)
        guard let propsRaw = sections["PROPS"],
              let usersRaw = sections["USERS_LIST"],
              res.stdout.contains("@@END@@") else {
            let preview = String(res.stdout.prefix(240)).trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = res.stderr.isEmpty ? (preview.isEmpty ? "empty stdout" : preview) : res.stderr
            throw AdbDiagnosticError.incompleteOutput(serial: serial, detail: detail)
        }

        var propsMap: [String: String] = [:]
        for line in propsRaw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                propsMap[String(parts[0])] = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let mfr = (propsMap["mfr"]?.isEmpty == false) ? propsMap["mfr"]! : "Unknown"
        let brand = propsMap["brand"] ?? ""
        let model = (propsMap["model"]?.isEmpty == false) ? propsMap["model"]! : serial
        let androidRel = (propsMap["rel"]?.isEmpty == false) ? propsMap["rel"]! : "?"
        let sdk = (propsMap["sdk"]?.isEmpty == false) ? propsMap["sdk"]! : "?"
        let displayId = propsMap["disp"] ?? ""

        if mfr == "Unknown" && brand.isEmpty && androidRel == "?" && sdk == "?" {
            throw AdbDiagnosticError.incompleteOutput(serial: serial, detail: "Device properties returned empty values.")
        }

        let maxUsersLine = usersRaw.components(separatedBy: .newlines).first { $0.contains("Maximum") } ?? "Unknown"
        let dumpsysUser = sections["DUMPSYS_USER"] ?? ""
        let dumpsysDpm = sections["DUMPSYS_DPM"] ?? ""
        let pkgsAll = Set(
            (sections["PKGS_ALL"] ?? "")
                .components(separatedBy: .newlines)
                .map { $0.replacingOccurrences(of: "package:", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let pkgsDis = Set(
            (sections["PKGS_DIS"] ?? "")
                .components(separatedBy: .newlines)
                .map { $0.replacingOccurrences(of: "package:", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )

        var pkgVersions: [String: String] = [:]
        for line in (sections["PKGS_VER"] ?? "").components(separatedBy: .newlines) {
            let parts = line.split(separator: "|", maxSplits: 1)
            if parts.count == 2 { pkgVersions[String(parts[0])] = String(parts[1]).trimmingCharacters(in: .whitespaces) }
        }

        var settingsDict: [String: String] = [:]
        for line in (sections["SETTINGS"] ?? "").components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { settingsDict[String(parts[0])] = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        let users = parseUsers(dumpsysUser: dumpsysUser, usersList: usersRaw)
        var findings: [DiagnosticFinding] = []

        let managedUsers = users.filter { $0.isManagedProfile }
        if managedUsers.isEmpty {
            findings.append(DiagnosticFinding(
                severity: .ok, category: "Users & Slots",
                title: "No Stuck Managed Profile Blocking Slot",
                plainEnglish: "No existing Managed Profile occupies the profile limit on User 0.",
                technicalDetail: maxUsersLine, suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "users_stuck"
            ))
        } else {
            for u in managedUsers {
                if u.isDisabled {
                    findings.append(DiagnosticFinding(
                        severity: .fail, category: "Users & Slots",
                        title: "Stuck DISABLED Profile: User \(u.userId)",
                        plainEnglish: "An incomplete profile (User \(u.userId)) has FLAG_DISABLED. It is hidden from Settings but fills the mMaxAllowed=1 limit, causing 'result: 11' failures.",
                        technicalDetail: "UserInfo{\(u.userId):\(u.name):\(u.flagsHex)} Flags: \(u.flagLabels) • Created \(u.createdAgo)",
                        suggestedTerminalCommand: "adb -s \(serial) shell pm remove-user \(u.userId)",
                        repairAction: .removeUser(userId: u.userId, isDisabledFlag: true, isManagedProfile: true),
                        helpTopicKey: "users_stuck"
                    ))
                } else {
                    findings.append(DiagnosticFinding(
                        severity: .warn, category: "Users & Slots",
                        title: "Active Managed Profile Exists: User \(u.userId)",
                        plainEnglish: "A Managed Profile (User \(u.userId)) is active. Android prevents creating a second managed profile alongside it.",
                        technicalDetail: "UserInfo{\(u.userId):\(u.name):\(u.flagsHex)} State: \(u.state)",
                        suggestedTerminalCommand: "adb -s \(serial) shell pm remove-user \(u.userId)",
                        repairAction: .removeUser(userId: u.userId, isDisabledFlag: false, isManagedProfile: true),
                        helpTopicKey: "users_stuck"
                    ))
                }
            }
        }

        let cloneUsers = users.filter { $0.isCloneOrXSpace }
        if !cloneUsers.isEmpty {
            let desc = cloneUsers.map { "User \($0.userId) (\($0.name))" }.joined(separator: ", ")
            findings.append(DiagnosticFinding(
                severity: .warn, category: "OEM Dual-App / Clone",
                title: "OEM Clone / Dual-App User Detected",
                plainEnglish: "Detected \(desc). Some OEM ROMs count secondary clone users toward the device max-user ceiling.",
                technicalDetail: maxUsersLine, suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "oem_clones"
            ))
        }

        let hasDeviceOwner = dumpsysDpm.contains("Device Owner:") || dumpsysDpm.range(of: "Device Owner Type: [0-9]", options: .regularExpression) != nil
        if hasDeviceOwner {
            findings.append(DiagnosticFinding(
                severity: .fail, category: "Device Policy",
                title: "Device Owner Already Configured",
                plainEnglish: "A Device Owner is already active. Android forbids adding a secondary Managed Profile on top of a Device Owner.",
                technicalDetail: extractSnippet(dumpsysDpm, matching: "Device Owner"),
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "device_policy"
            ))
        } else if dumpsysDpm.contains("Profile Owner (User") {
            findings.append(DiagnosticFinding(
                severity: .warn, category: "Device Policy",
                title: "Existing Profile Owner Registered",
                plainEnglish: "DevicePolicyManager already records a Profile Owner. Removing a stuck DISABLED user above clears this lock.",
                technicalDetail: extractSnippet(dumpsysDpm, matching: "Profile Owner"),
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "device_policy"
            ))
        } else {
            findings.append(DiagnosticFinding(
                severity: .ok, category: "Device Policy",
                title: "Device Policy Manager Clear",
                plainEnglish: "No Device Owner or leftover Profile Owner is blocking setup.",
                technicalDetail: "Device Owner Type: -1",
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "device_policy"
            ))
        }

        let criticalPkgs: [(String, String, Bool)] = [
            ("com.android.managedprovisioning", "Android ManagedProvisioning (Required)", true),
            ("com.google.android.apps.work.clouddpc", "Google Android Device Policy (CloudDPC)", false),
            ("com.afwsamples.testdpc", "AOSP Test DPC", false),
            ("com.google.android.gms", "Google Play Services", true)
        ]

        if pkgsAll.isEmpty {
            findings.append(DiagnosticFinding(
                severity: .warn, category: "Packages",
                title: "Package Manager Query Empty or Restricted",
                plainEnglish: "pm list packages --user 0 returned 0 packages. On some Oppo/OnePlus/Vivo devices, turn ON 'Disable permission monitoring' or 'USB debugging (Security settings)' in Developer options.",
                technicalDetail: "pkgsAll.count == 0",
                suggestedTerminalCommand: "adb -s \(serial) shell pm list packages --user 0 | head -n 10",
                repairAction: nil, helpTopicKey: "mdm_packages"
            ))
        } else {
            for (pkg, label, isRequired) in criticalPkgs {
                let installed = pkgsAll.contains(pkg)
                let disabled = pkgsDis.contains(pkg)
                let ver = pkgVersions[pkg] ?? ""

                if installed && disabled {
                    findings.append(DiagnosticFinding(
                        severity: .fail, category: "Packages",
                        title: "\(label) is Disabled",
                        plainEnglish: "\(pkg) is disabled on User 0. Re-enable it so provisioning can run.",
                        technicalDetail: ver.isEmpty ? pkg : "\(pkg) (\(ver))",
                        suggestedTerminalCommand: "adb -s \(serial) shell pm enable --user 0 \(pkg)",
                        repairAction: .restorePackage(packageName: pkg),
                        helpTopicKey: "mdm_packages"
                    ))
                } else if !installed && isRequired {
                    findings.append(DiagnosticFinding(
                        severity: .fail, category: "Packages",
                        title: "\(label) Missing on User 0",
                        plainEnglish: "Required system component \(pkg) is missing/uninstalled for User 0.",
                        technicalDetail: pkg,
                        suggestedTerminalCommand: "adb -s \(serial) shell cmd package install-existing --user 0 \(pkg)",
                        repairAction: .restorePackage(packageName: pkg),
                        helpTopicKey: "mdm_packages"
                    ))
                } else if installed {
                    let canClear = (pkg == "com.google.android.apps.work.clouddpc" || pkg == "com.afwsamples.testdpc")
                    findings.append(DiagnosticFinding(
                        severity: .ok, category: "Packages",
                        title: "\(label) Ready",
                        plainEnglish: "Installed and enabled on User 0.",
                        technicalDetail: ver.isEmpty ? pkg : "\(pkg) (\(ver))",
                        suggestedTerminalCommand: canClear ? "adb -s \(serial) shell pm clear \(pkg)" : nil,
                        repairAction: canClear ? .clearDpcCache(packageName: pkg) : nil,
                        helpTopicKey: canClear ? "reset_dpc" : "mdm_packages"
                    ))
                }
            }
        }

        let devProv = settingsDict["dev_prov"] ?? "null"
        let userSetup = settingsDict["user_setup"] ?? "null"
        if devProv != "1" || userSetup != "1" {
            findings.append(DiagnosticFinding(
                severity: .fail, category: "Setup & Network",
                title: "Setup Flags Incomplete",
                plainEnglish: "device_provisioned=\(devProv), user_setup_complete=\(userSetup). ManagedProvisioning requires both to equal 1.",
                technicalDetail: "Settings global/secure flags",
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "compliance_settings"
            ))
        }

        let adbOn = settingsDict["adb_on"] ?? "0"
        let adbWifi = settingsDict["adb_wifi"] ?? "0"
        let devOpts = settingsDict["dev_opts"] ?? "0"
        if adbOn == "1" || adbWifi == "1" || devOpts == "1" {
            findings.append(DiagnosticFinding(
                severity: .warn, category: "Setup & Network",
                title: "Developer Options / ADB Currently ON",
                plainEnglish: "Needed while running ADB diagnostics, but switch Developer options OFF afterward for device security.",
                technicalDetail: "dev_opts=\(devOpts), adb=\(adbOn), wifi_adb=\(adbWifi)",
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "compliance_settings"
            ))
        }

        let dnsMode = settingsDict["dns_mode"] ?? "null"
        let dnsHost = settingsDict["dns_host"] ?? "null"
        if dnsMode == "hostname" && dnsHost != "null" && !dnsHost.isEmpty {
            findings.append(DiagnosticFinding(
                severity: .warn, category: "Setup & Network",
                title: "Custom Private DNS Active (\(dnsHost))",
                plainEnglish: "Strict Private DNS providers can block provisioning domains. Set Private DNS to Automatic if network checks stall.",
                technicalDetail: "private_dns_mode=\(dnsMode)",
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "compliance_settings"
            ))
        }

        let vpnLine = settingsDict["vpn"] ?? ""
        if !vpnLine.isEmpty {
            findings.append(DiagnosticFinding(
                severity: .warn, category: "Setup & Network",
                title: "Active VPN Tunnel Detected",
                plainEnglish: "Disconnect personal VPNs if provisioning network requests time out.",
                technicalDetail: vpnLine,
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "compliance_settings"
            ))
        }

        let rawLogs = (sections["LOGCAT"] ?? "")
            .components(separatedBy: .newlines)
            .map { redactSensitive($0.trimmingCharacters(in: .newlines)) }
            .filter { !$0.isEmpty && !isSelfAdbEcho($0) }

        let logErrors = rawLogs.filter { line in
            !isSelfAdbEcho(line) && (
                line.contains("ProvisioningException") ||
                line.contains("DPM_PRECONDITION") ||
                line.contains("result: 11") ||
                line.contains("CreateManagedProfileTask failed") ||
                line.contains("ServiceSpecificException")
            )
        }
        if !logErrors.isEmpty {
            let hasCode11 = logErrors.contains { $0.contains("result: 11") }
            findings.append(DiagnosticFinding(
                severity: .fail, category: "Provisioning Logcat",
                title: hasCode11 ? "Error Code 11: Cannot Add Managed Profile" : "Provisioning Exception Found in Logs",
                plainEnglish: hasCode11
                    ? "Android rejected createManagedProfile() with result: 11 (CODE_CANNOT_ADD_MANAGED_PROFILE) because a Managed Profile slot is already occupied."
                    : "Provisioning threw an exception in recent logs. Inspect the Logs tab for details.",
                technicalDetail: logErrors.suffix(3).joined(separator: "\n"),
                suggestedTerminalCommand: "adb -s \(serial) logcat -d -t 500 | grep -iE 'Provisioning|VoltronMP|clouddpc'",
                repairAction: nil, helpTopicKey: "logs_export"
            ))
        } else {
            findings.append(DiagnosticFinding(
                severity: .ok, category: "Provisioning Logcat",
                title: "No Recent Provisioning Exceptions in Buffer",
                plainEnglish: "Reproduce the error on the target phone once and click Run Check right away if needed.",
                technicalDetail: "Scanned last \(maxLogLines) lines",
                suggestedTerminalCommand: nil, repairAction: nil, helpTopicKey: "logs_export"
            ))
        }

        let reportText = buildRedactedReportText(
            serial: serial, mfr: mfr, brand: brand, model: model,
            androidVersion: androidRel, sdk: sdk, buildDisplay: displayId,
            maxUsers: maxUsersLine, users: users, findings: findings, logs: rawLogs
        )

        return DiagnosticReport(
            timestamp: Date(), serial: serial, manufacturer: mfr, brand: brand, model: model,
            androidVersion: androidRel, sdkLevel: sdk, buildDisplay: displayId,
            maxSwitchableUsers: maxUsersLine, users: users, findings: findings,
            filteredLogs: rawLogs, rawRedactedText: reportText
        )
    }

    func executeRepair(serial: String, action: RepairAction, timeoutSeconds: Int) async -> AdbCmdOutput {
        switch action {
        case .removeUser(let uid, _, _):
            guard uid != 0 else { return AdbCmdOutput(exitCode: 1, stdout: "", stderr: "Refused: User 0 cannot be removed.") }
            return await runAdb(["-s", serial, "shell", "pm", "remove-user", "\(uid)"], timeoutSeconds: timeoutSeconds)
        case .clearDpcCache(let pkg):
            return await runAdb(["-s", serial, "shell", "pm", "clear", pkg], timeoutSeconds: timeoutSeconds)
        case .restorePackage(let pkg):
            return await runAdb(["-s", serial, "shell", "pm enable --user 0 \(pkg); cmd package install-existing --user 0 \(pkg) 2>/dev/null || true"], timeoutSeconds: timeoutSeconds)
        }
    }

    private func splitSections(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        var currentKey: String?
        var buf: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .newlines)
            if trimmed.hasPrefix("@@") && trimmed.hasSuffix("@@") && trimmed.count > 4 {
                if let k = currentKey { out[k] = buf.joined(separator: "\n") }
                currentKey = String(trimmed.dropFirst(2).dropLast(2))
                buf = []
            } else if currentKey != nil {
                buf.append(trimmed)
            }
        }
        if let k = currentKey { out[k] = buf.joined(separator: "\n") }
        return out
    }

    private func parseUsers(dumpsysUser: String, usersList: String) -> [UserProfileInfo] {
        var result: [UserProfileInfo] = []
        var currentId: Int?
        var name = "", flagsHex = "", flagLabels = "", userType = "", state = "", createdAgo = ""

        func flush() {
            guard let uid = currentId else { return }
            let isManaged = userType.contains("MANAGED") || flagLabels.contains("MANAGED_PROFILE")
            let isDisabled = flagLabels.contains("DISABLED")
            let isClone = uid == 999 || uid == 95 || uid == 150 || userType.contains("CLONE") || userType.contains("XSPACE")
            result.append(UserProfileInfo(
                userId: uid, name: name, flagsHex: flagsHex, flagLabels: flagLabels,
                userType: userType, state: state, createdAgo: createdAgo,
                isManagedProfile: isManaged, isDisabled: isDisabled, isCloneOrXSpace: isClone
            ))
            currentId = nil
        }

        for raw in dumpsysUser.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Device properties:") { flush(); break }
            if line.hasPrefix("UserInfo{") {
                flush()
                let inner = line.dropFirst("UserInfo{".count).split(separator: "}", maxSplits: 1).first ?? ""
                let parts = inner.split(separator: ":", maxSplits: 2)
                if parts.count >= 2, let uid = Int(parts[0]) {
                    currentId = uid; name = String(parts[1]); flagsHex = parts.count > 2 ? String(parts[2]) : ""
                    flagLabels = ""; userType = ""; state = ""; createdAgo = ""
                }
            } else if currentId != nil {
                if line.hasPrefix("Type:") { userType = line.replacingOccurrences(of: "Type:", with: "").trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("Flags:") { flagLabels = line.replacingOccurrences(of: "Flags:", with: "").trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("State:") { state = line.replacingOccurrences(of: "State:", with: "").trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("Created:") { createdAgo = line.replacingOccurrences(of: "Created:", with: "").trimmingCharacters(in: .whitespaces) }
            }
        }
        flush()

        if result.isEmpty {
            for line in usersList.components(separatedBy: .newlines) where line.contains("UserInfo{") {
                if let start = line.range(of: "UserInfo{")?.upperBound,
                   let end = line[start...].range(of: "}")?.lowerBound {
                    let parts = line[start..<end].split(separator: ":")
                    if parts.count >= 2, let uid = Int(parts[0]) {
                        result.append(UserProfileInfo(
                            userId: uid, name: String(parts[1]),
                            flagsHex: parts.count > 2 ? String(parts[2]) : "",
                            flagLabels: "", userType: "", state: "unknown", createdAgo: "",
                            isManagedProfile: uid >= 10 && uid < 90, isDisabled: false, isCloneOrXSpace: uid == 999 || uid == 95
                        ))
                    }
                }
            }
        }
        return result
    }

    private func isSelfAdbEcho(_ line: String) -> Bool {
        if line.contains("logcat -d -t") { return true }
        return line.range(of: "(^|\\s)[VDIWEFA][/ ]+adbd(?:\\(\\d+\\))?\\s*:", options: .regularExpression) != nil
    }

    private func extractSnippet(_ text: String, matching needle: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        guard let idx = lines.firstIndex(where: { $0.contains(needle) }) else { return "" }
        let end = min(lines.count, idx + 4)
        return lines[idx..<end].map { redactSensitive($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: " | ")
    }

    func redactSensitive(_ input: String) -> String {
        var s = input
        s = s.replacingOccurrences(of: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", with: "[REDACTED_EMAIL]", options: .regularExpression)
        s = s.replacingOccurrences(of: "RefreshToken=[^, }\\]]+", with: "RefreshToken=[REDACTED]", options: .regularExpression)
        s = s.replacingOccurrences(of: "AadUserId=[^, }\\]]+", with: "AadUserId=[REDACTED]", options: .regularExpression)
        return s
    }

    private func buildRedactedReportText(
        serial: String, mfr: String, brand: String, model: String,
        androidVersion: String, sdk: String, buildDisplay: String,
        maxUsers: String, users: [UserProfileInfo],
        findings: [DiagnosticFinding], logs: [String]
    ) -> String {
        var lines: [String] = []
        lines.append("DroidAdbDoctor \(AppMetadata.versionBadge) — Redacted Diagnostic Report")
        lines.append("Timestamp: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("Device: \(mfr) / \(brand) \(model) | Android \(androidVersion) (SDK \(sdk))")
        lines.append("Build: \(buildDisplay) | Serial: \(serial)")
        lines.append("Limits: \(maxUsers)")
        lines.append("")
        lines.append("=== USERS ===")
        for u in users { lines.append("User \(u.userId) | Type: \(u.userType) | Flags: \(u.flagLabels) | State: \(u.state)") }
        lines.append("")
        lines.append("=== DIAGNOSTIC FINDINGS ===")
        for f in findings {
            lines.append("[\(f.severity.rawValue)] [\(f.category)] \(f.title)")
            lines.append("  -> \(f.plainEnglish)")
            if !f.technicalDetail.isEmpty { lines.append("  Detail: \(f.technicalDetail)") }
            if let cmd = f.suggestedTerminalCommand { lines.append("  CLI: \(cmd)") }
        }
        lines.append("")
        lines.append("=== REDACTED LOGS ===")
        lines.append(contentsOf: logs)
        return redactSensitive(lines.joined(separator: "\n"))
    }
}
