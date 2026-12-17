import SwiftUI

struct RootDashboardView: View {
    @ObservedObject var vm: AppViewModel
    private var theme: ThemeColors { vm.themeColors }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 225).background(theme.cardBackground)
            Divider()
            VStack(spacing: 0) {
                topStatusBar
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        switch vm.selectedTab {
                        case .connect: ConnectAndBrandView(vm: vm, theme: theme)
                        case .diagnostics: DiagnosticsView(vm: vm, theme: theme)
                        case .logs: LogsAndExportView(vm: vm, theme: theme)
                        case .settings: SettingsTipsAboutView(vm: vm, theme: theme)
                        }
                    }
                    .padding(18)
                }
                .background(theme.canvasBackground)
            }
        }
        .preferredColorScheme(theme.preferredScheme)
        .frame(minWidth: 900, minHeight: 560)
        .onAppear { vm.refreshDevices() }
        .sheet(isPresented: $vm.showDangerSheet) { DangerConfirmSheet(vm: vm, theme: theme) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "stethoscope.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DroidAdbDoctor").font(.headline)
                    Text(AppMetadata.versionBadge).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HelpPopoverButton("app_header")
            }
            .padding(12)
            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(MainTab.allCases) { tab in
                        Button { vm.selectedTab = tab } label: {
                            HStack(spacing: 9) {
                                Image(systemName: tab.systemImage).frame(width: 18)
                                Text(tab.rawValue).font(.callout.weight(vm.selectedTab == tab ? .semibold : .regular))
                                Spacer()
                            }
                            .padding(.vertical, 7).padding(.horizontal, 10)
                            .background(vm.selectedTab == tab ? Color.blue.opacity(0.18) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Safety Mode").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            HelpPopoverButton("safety_mode", iconSize: 12)
                        }
                        Picker("", selection: $vm.safetyMode) {
                            ForEach(SafetyMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                        }.labelsHidden()
                        Text(vm.safetyMode.shortSummary).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .background(theme.canvasBackground.opacity(0.6))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.elevatedBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Developed By: \(AppMetadata.developerName)").font(.caption2).foregroundStyle(.secondary)
                        Text("MIT Open-Source • Local ADB").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
                .padding(12)
            }
        }
    }

    private var topStatusBar: some View {
        HStack(spacing: 12) {
            if vm.isBusy { ProgressView().controlSize(.small) }
            else {
                Image(systemName: vm.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(vm.statusIsError ? .red : .green)
            }
            Text(vm.statusBanner).font(.callout).lineLimit(2).foregroundStyle(vm.statusIsError ? .red : .primary)
            Spacer()
            if !vm.selectedSerial.isEmpty {
                let auth = vm.isSelectedDeviceAuthorized
                Text(auth ? "Target: \(vm.selectedSerial)" : "Target: \(vm.selectedSerial) (\(vm.selectedDevice?.state ?? "not ready"))")
                    .font(.caption.monospaced())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(auth ? Color.primary : Color.orange)
                    .background((auth ? Color.blue : Color.orange).opacity(0.14)).clipShape(Capsule())
            }
            Button { vm.runDiagnostics() } label: { Label("Run Check", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isBusy || vm.selectedSerial.isEmpty)
            HelpPopoverButton("run_check")
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(theme.cardBackground)
    }
}

struct ConnectAndBrandView: View {
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    var body: some View {
        SectionCard(title: "1. Connected & Discovered Devices", icon: "iphone.radiowaves.left.and.right", helpKey: "devices_panel", theme: theme) {
            HStack {
                Text("ADB Path: \(vm.adbBinaryPath ?? "Not found")").font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Button { vm.refreshDevices() } label: { Label("Refresh Devices", systemImage: "arrow.clockwise") }.disabled(vm.isBusy)
                HelpPopoverButton("devices_panel")
            }

            if vm.devices.isEmpty {
                Text("No authorized devices found yet. Plug in USB or Pair/Connect wirelessly below.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(vm.devices) { dev in
                    HStack {
                        Image(systemName: dev.isWifi ? "wifi" : "cable.connector")
                            .foregroundStyle(dev.isAuthorized ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dev.serial).font(.callout.monospaced().weight(.semibold))
                            Text("State: \(dev.state) • \(dev.detail)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vm.selectedSerial == dev.serial ? "Selected" : "Use Target") { vm.selectedSerial = dev.serial }
                            .buttonStyle(.bordered).disabled(vm.selectedSerial == dev.serial)
                    }
                    .padding(8)
                    .background(vm.selectedSerial == dev.serial ? Color.blue.opacity(0.12) : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.elevatedBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            if !vm.mdnsServices.isEmpty {
                Divider()
                Text("mDNS Wireless Debugging Services Found:").font(.caption.weight(.semibold))
                ForEach(vm.mdnsServices, id: \.self) { svc in
                    Text(svc).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }

        HStack(alignment: .top, spacing: 14) {
            SectionCard(title: "2A. Android 11+ Wireless Pair", icon: "qrcode", helpKey: "wireless_pair", theme: theme) {
                TextField("Pairing IP:Port (e.g. 192.0.2.10:37123)", text: $vm.pairAddress).textFieldStyle(.roundedBorder)
                TextField("6-Digit Pairing Code (e.g. 482910)", text: $vm.pairCode).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Pair Device") { vm.pairWireless() }.buttonStyle(.borderedProminent).disabled(vm.isBusy)
                    HelpPopoverButton("wireless_pair")
                }
            }

            SectionCard(title: "2B. Connect Wi-Fi ADB / USB-to-Wi-Fi", icon: "wifi", helpKey: "wireless_connect", theme: theme) {
                TextField("Main IP:Port (e.g. 192.0.2.10:34745)", text: $vm.connectAddress).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Connect IP:Port") { vm.connectWireless() }.buttonStyle(.borderedProminent).disabled(vm.isBusy)
                    HelpPopoverButton("wireless_connect")
                }
                Divider()
                HStack {
                    TextField("Port", text: $vm.tcpipPort).textFieldStyle(.roundedBorder).frame(width: 75)
                    Button("Switch USB -> Wi-Fi :5555") { vm.switchUsbToWifi() }
                        .disabled(vm.isBusy || vm.selectedSerial.isEmpty)
                    HelpPopoverButton("usb_tcpip")
                }
            }
        }

        SectionCard(title: "3. Per-Brand 'How to Enable Developer & ADB' Guide", icon: "list.number", helpKey: "brand_guide", theme: theme) {
            Picker("Phone Brand", selection: $vm.selectedBrand) {
                ForEach(PhoneBrand.allCases) { brand in Text(brand.rawValue).tag(brand) }
            }.pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Text("\(vm.selectedBrand.rawValue) (\(vm.selectedBrand.osLabel))").font(.subheadline.weight(.semibold))
                ForEach(Array(vm.selectedBrand.steps.enumerated()), id: \.offset) { idx, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(idx + 1).").font(.callout.weight(.semibold)).foregroundStyle(.blue)
                        Text(step).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.padding(.top, 4)
        }
    }
}

struct DiagnosticsView: View {
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    var body: some View {
        if let err = vm.lastDiagnosticError {
            SectionCard(title: "Diagnostic Scan Error (No Fake Report Shown)", icon: "exclamationmark.octagon.fill", helpKey: "run_check", theme: theme) {
                Text(err)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                if !vm.selectedSerial.isEmpty {
                    let testCmd = "adb -s \(vm.selectedSerial) get-state && adb -s \(vm.selectedSerial) shell getprop ro.product.model"
                    HStack {
                        Text(testCmd).font(.caption.monospaced()).padding(6).background(theme.canvasBackground).clipShape(RoundedRectangle(cornerRadius: 6))
                        Button("Copy Terminal Test") { vm.copyToClipboard(testCmd) }.buttonStyle(.bordered)
                    }
                }
                HStack {
                    Button { vm.refreshDevices() } label: { Label("Refresh Devices", systemImage: "arrow.clockwise") }.disabled(vm.isBusy)
                    Button { vm.runDiagnostics() } label: { Label("Retry Run Check", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent).disabled(vm.selectedSerial.isEmpty || vm.isBusy)
                }
            }
        }
        if let report = vm.report {
            SectionCard(title: "Device & User Summary", icon: "cpu", helpKey: "users_stuck", theme: theme) {
                HStack(spacing: 18) {
                    statBadge("Model", "\(report.manufacturer) \(report.model)", .blue)
                    statBadge("Android", "\(report.androidVersion) (SDK \(report.sdkLevel))", .blue)
                    statBadge("Failures", "\(report.failCount)", report.failCount > 0 ? .red : .green)
                    statBadge("Warnings", "\(report.warnCount)", report.warnCount > 0 ? .orange : .green)
                    Spacer()
                    Button { vm.exportRedactedReport() } label: { Label("Export Redacted Report", systemImage: "square.and.arrow.up") }
                    HelpPopoverButton("logs_export")
                }

                Divider()
                Text("Users on Device (\(report.maxSwitchableUsers)):").font(.caption.weight(.semibold))
                ForEach(report.users) { u in
                    HStack {
                        Image(systemName: u.isDisabled ? "exclamationmark.triangle.fill" : (u.isManagedProfile ? "briefcase.fill" : "person.fill"))
                            .foregroundStyle(u.isDisabled ? .red : (u.isManagedProfile ? .orange : .blue))
                        Text("User \(u.userId): \(u.name)").font(.callout.weight(.semibold))
                        Text("• \(u.userType.isEmpty ? "User" : u.userType)").font(.caption).foregroundStyle(.secondary)
                        if !u.flagLabels.isEmpty {
                            Text("[\(u.flagLabels)]").font(.caption.monospaced()).foregroundStyle(u.isDisabled ? .red : .secondary)
                        }
                        Spacer()
                        if u.userId != 0 && u.isManagedProfile {
                            Button(role: .destructive) {
                                vm.requestRepair(.removeUser(userId: u.userId, isDisabledFlag: u.isDisabled, isManagedProfile: u.isManagedProfile))
                            } label: { Label(u.isDisabled ? "Remove Stuck User \(u.userId)" : "Remove Profile \(u.userId)", systemImage: "trash") }
                            .buttonStyle(.bordered)
                            HelpPopoverButton("remove_user")
                        }
                    }
                    .padding(8)
                    .background(u.isDisabled ? Color.red.opacity(0.10) : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(u.isDisabled ? Color.red.opacity(0.45) : theme.elevatedBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            if vm.safetyMode == .guidedWizard && !vm.actionableFindings.isEmpty {
                GuidedWizardCard(vm: vm, theme: theme)
            }

            SectionCard(title: "Detailed Diagnostic Findings", icon: "checklist", helpKey: "device_policy", theme: theme) {
                ForEach(report.findings) { item in FindingRowView(item: item, vm: vm, theme: theme) }
            }
        } else {
            SectionCard(title: "No Scan Results Yet", icon: "stethoscope", helpKey: "run_check", theme: theme) {
                Text("Select an authorized phone in 'Connect & Brand Setup' and click 'Run Check' at the top right.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Run Diagnostic Check Now") { vm.runDiagnostics() }
                        .buttonStyle(.borderedProminent).disabled(vm.selectedSerial.isEmpty || vm.isBusy)
                    HelpPopoverButton("run_check")
                }
            }
        }
    }

    private func statBadge(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(color.opacity(0.10)).clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct GuidedWizardCard: View {
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    var body: some View {
        let items = vm.actionableFindings
        let idx = min(vm.wizardIndex, max(0, items.count - 1))
        let current = items[idx]

        SectionCard(title: "Guided Auto-Fix Wizard (Step \(idx + 1) of \(items.count))", icon: "wand.and.stars", helpKey: "safety_mode", theme: theme) {
            Text(current.title).font(.subheadline.weight(.bold)).foregroundStyle(current.severity == .fail ? .red : .orange)
            Text(current.plainEnglish).font(.callout)
            if let cmd = current.suggestedTerminalCommand {
                HStack {
                    Text(cmd).font(.caption.monospaced()).padding(6).background(theme.canvasBackground).clipShape(RoundedRectangle(cornerRadius: 6))
                    Button("Copy CLI") { vm.copyToClipboard(cmd) }.buttonStyle(.bordered)
                }
            }
            HStack {
                Button("Previous") { vm.wizardIndex = max(0, idx - 1) }.disabled(idx == 0)
                Button("Next Issue") { vm.wizardIndex = min(items.count - 1, idx + 1) }.disabled(idx >= items.count - 1)
                Spacer()
                if let action = current.repairAction {
                    Button(action.title) { vm.requestRepair(action) }.buttonStyle(.borderedProminent).tint(action.isDestructive ? .red : .blue)
                    HelpPopoverButton(action.isDestructive ? "remove_user" : "restore_pkg")
                }
            }
        }
    }
}

struct FindingRowView: View {
    let item: DiagnosticFinding
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    private var color: Color {
        switch item.severity { case .ok: return .green; case .warn: return .orange; case .fail: return .red }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.severity.rawValue).font(.caption2.bold())
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(color.opacity(0.18)).foregroundStyle(color).clipShape(Capsule())
                Text("[\(item.category)] \(item.title)").font(.callout.weight(.semibold))
                HelpPopoverButton(item.helpTopicKey)
                Spacer()
                if let action = item.repairAction {
                    Button(action.title) { vm.requestRepair(action) }.buttonStyle(.bordered).tint(action.isDestructive ? .red : .blue)
                }
            }
            Text(item.plainEnglish).font(.callout).fixedSize(horizontal: false, vertical: true)
            if !item.technicalDetail.isEmpty {
                Text(item.technicalDetail).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let cmd = item.suggestedTerminalCommand {
                HStack {
                    Text(cmd).font(.caption.monospaced()).foregroundStyle(.blue).textSelection(.enabled)
                    Spacer()
                    Button("Copy") { vm.copyToClipboard(cmd) }.buttonStyle(.borderless)
                }
            }
        }
        .padding(10)
        .background(item.severity == .fail ? Color.red.opacity(0.06) : Color.clear)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.elevatedBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct LogsAndExportView: View {
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    var body: some View {
        SectionCard(title: "Filtered & Redacted Provisioning Logs", icon: "doc.text.magnifyingglass", helpKey: "logs_export", theme: theme) {
            HStack {
                TextField("Filter logs (e.g. result: 11, VoltronMP)", text: $vm.logFilter).textFieldStyle(.roundedBorder)
                Button("Copy Logs") { vm.copyToClipboard(vm.filteredLogLines.joined(separator: "\n")) }.disabled(vm.filteredLogLines.isEmpty)
                Button("Export Report (.txt)") { vm.exportRedactedReport() }.buttonStyle(.borderedProminent).disabled(vm.report == nil)
                HelpPopoverButton("logs_export")
            }

            if vm.filteredLogLines.isEmpty {
                Text("No matching log lines loaded yet. Run Check on a connected phone.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(vm.filteredLogLines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(8)
                }
                .frame(minHeight: 380)
                .background(theme.canvasBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.elevatedBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

struct SettingsTipsAboutView: View {
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    var body: some View {
        SectionCard(title: "Visual Options (Theme)", icon: "paintbrush", helpKey: "settings_theme", theme: theme) {
            Picker("Appearance", selection: $vm.themeMode) {
                ForEach(AppThemeMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented)
            Text("Includes AMOLED True Black (#000000) alongside Dark, Light, and macOS System themes.").font(.caption).foregroundStyle(.secondary)
        }

        SectionCard(title: "Notifications & Custom Scheduled Reminder", icon: "bell.badge", helpKey: "settings_notifications", theme: theme) {
            HStack {
                Picker("Schedule", selection: $vm.notificationMode) {
                    ForEach(NotificationScheduleMode.allCases) { m in Text(m.rawValue).tag(m) }
                }.pickerStyle(.segmented).frame(width: 260)
                DatePicker("Reminder Time", selection: $vm.reminderTime, displayedComponents: .hourAndMinute)
                    .labelsHidden().disabled(vm.notificationMode == .off)
                Spacer()
                Button("Send Test Alert") { vm.sendTestNotification() }
                HelpPopoverButton("settings_notifications")
            }
        }

        SectionCard(title: "Performance Controls", icon: "gauge.with.needle", helpKey: "settings_performance", theme: theme) {
            HStack(spacing: 24) {
                Stepper("ADB Timeout: \(vm.adbTimeoutSeconds)s", value: $vm.adbTimeoutSeconds, in: 5...60, step: 2)
                Stepper("Max Logcat Lines: \(vm.maxLogLines)", value: $vm.maxLogLines, in: 500...10000, step: 500)
            }
        }

        SectionCard(title: "Tips & Tricks (Plain English)", icon: "lightbulb", helpKey: "app_header", theme: theme) {
            let tips = [
                "If provisioning fails with 'result: 11', check Section 1 for an existing DISABLED managed profile user occupying mMaxAllowed=1.",
                "Always keep the screen awake on the target phone while provisioning runs.",
                "On Xiaomi/HyperOS, enable 'USB debugging (Security settings)' before running ADB cleanup commands.",
                "Remember to turn Developer Options and Wireless Debugging OFF once diagnostics finish."
            ]
            ForEach(tips, id: \.self) { t in
                HStack(alignment: .top, spacing: 8) { Text("•").foregroundStyle(.blue); Text(t).font(.callout) }
            }
        }

        SectionCard(title: "About & Version History", icon: "info.circle", helpKey: "about_section", theme: theme) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Developed By: \(AppMetadata.developerName)").font(.headline)
                Text("Live Version: \(AppMetadata.versionBadge)").font(.callout.weight(.semibold))
                Text("Open-source MIT utility for authorized devices only. Not affiliated with Google or OEM brands.")
                    .font(.caption).foregroundStyle(.secondary)
                if let url = URL(string: AppMetadata.githubRepoURL) {
                    Link("GitHub Repository: \(AppMetadata.githubRepoURL)", destination: url).font(.callout)
                }
                Divider()
                Text("Version History").font(.subheadline.weight(.semibold))
                ForEach(AppMetadata.versionHistory) { h in
                    Text("v\(h.version) (Build \(h.build)) • \(h.date): \(h.notes)")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct DangerConfirmSheet: View {
    @ObservedObject var vm: AppViewModel
    let theme: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let action = vm.pendingRepair {
                HStack(spacing: 10) {
                    Image(systemName: action.isDestructive ? "exclamationmark.octagon.fill" : "wrench.and.screwdriver.fill")
                        .font(.title2).foregroundStyle(action.isDestructive ? .red : .blue)
                    Text("Confirm Action: \(action.title)").font(.headline)
                }
                if action.isDestructive {
                    Text("WARNING: This modifies device state on \(vm.selectedSerial). Verify the diagnostic result first.")
                        .font(.callout.weight(.semibold)).foregroundStyle(.red)
                        .padding(10).background(Color.red.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Text("Exact command:").font(.caption.weight(.semibold))
                Text(action.terminalCommand(serial: vm.selectedSerial))
                    .font(.caption.monospaced()).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.canvasBackground).clipShape(RoundedRectangle(cornerRadius: 6))

                if vm.needsTypedPhrase(action) {
                    let expected = vm.expectedTypedPhrase(action)
                    Text("This profile does NOT have FLAG_DISABLED. Type '\(expected)' to confirm:")
                        .font(.callout.weight(.bold)).foregroundStyle(.red)
                    TextField("Type \(expected)", text: $vm.typedConfirmationText).textFieldStyle(.roundedBorder)
                }

                HStack {
                    Button("Cancel") { vm.showDangerSheet = false; vm.pendingRepair = nil }
                    Spacer()
                    Button(action.title) { vm.confirmPendingRepair() }
                        .buttonStyle(.borderedProminent).tint(action.isDestructive ? .red : .blue)
                }
            }
        }
        .padding(18).frame(width: 480).preferredColorScheme(theme.preferredScheme)
    }
}
