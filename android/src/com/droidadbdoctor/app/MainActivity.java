package com.droidadbdoctor.app;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.TimePickerDialog;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.hardware.usb.UsbManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.text.InputType;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.RadioButton;
import android.widget.RadioGroup;
import android.widget.TextView;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {

    private static final int MODE_USB = 0;
    private static final int MODE_TCP = 1;
    private static final int MODE_LOCAL = 2;

    private final ExecutorService bgExec = Executors.newSingleThreadExecutor();
    private int connMode = MODE_USB;
    private UsbAdbClient.UsbAdbTarget currentUsbTarget;
    private DeviceDiagnostics.Report lastReport;
    private int wizardIndex = 0;

    private LinearLayout rootContainer, topHeaderBar, boxUsbControls, boxTcpControls, cardWizard, findingsContainer, boxAbout;
    private LinearLayout cardConnect, cardSafety, cardResults, cardLogs, cardSettings;
    private TextView tvAppTitle, tvAppVersion, tvStatusBanner, tvUsbStatus, tvResultsSummary, tvLogsPreview;
    private TextView tvAboutDev, tvAboutDetails, tvAboutGithub;
    private TextView tvTitleConnect, tvTitleSafety, tvTitleResults, tvTitleLogs, tvTitleSettings;
    private EditText etTcpHost;
    private RadioButton rbConnUsb, rbConnTcp, rbConnLocal, rbSafeReadOnly, rbSafeGuided, rbSafeQuickFix;
    private Button btnRunCheck, btnThemePicker, btnPerfSettings, btnNotifSchedule;

    private final BroadcastReceiver usbReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            String act = intent.getAction();
            if (UsbAdbClient.ACTION_USB_PERMISSION.equals(act)) {
                boolean granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false);
                if (granted) {
                    setStatus("USB permission granted! Scanning USB target...", false);
                    scanUsbTargets(false);
                } else {
                    setStatus("USB permission denied. Tap 'Scan / Auth USB' to request again.", true);
                }
            } else if (UsbManager.ACTION_USB_DEVICE_ATTACHED.equals(act) || UsbManager.ACTION_USB_DEVICE_DETACHED.equals(act)) {
                scanUsbTargets(false);
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);
        bindViews();
        loadLiveVersionHeader();
        wireEvents();
        applyTheme();
        registerUsbBroadcast();
        scanUsbTargets(false);
    }

    @Override
    protected void onResume() {
        super.onResume();
        scanUsbTargets(false);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        scanUsbTargets(true);
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        try { unregisterReceiver(usbReceiver); } catch (Throwable ignored) {}
        bgExec.shutdownNow();
    }

    private void bindViews() {
        rootContainer = findViewById(R.id.root_container);
        topHeaderBar = findViewById(R.id.top_header_bar);
        cardConnect = findViewById(R.id.card_connect);
        cardSafety = findViewById(R.id.card_safety);
        cardWizard = findViewById(R.id.card_wizard);
        cardResults = findViewById(R.id.card_results);
        cardLogs = findViewById(R.id.card_logs);
        cardSettings = findViewById(R.id.card_settings);
        boxAbout = findViewById(R.id.box_about);

        tvAppTitle = findViewById(R.id.tv_app_title);
        tvAppVersion = findViewById(R.id.tv_app_version);
        tvStatusBanner = findViewById(R.id.tv_status_banner);
        tvUsbStatus = findViewById(R.id.tv_usb_status);
        tvResultsSummary = findViewById(R.id.tv_results_summary);
        tvLogsPreview = findViewById(R.id.tv_logs_preview);
        tvAboutDev = findViewById(R.id.tv_about_dev);
        tvAboutDetails = findViewById(R.id.tv_about_details);
        tvAboutGithub = findViewById(R.id.tv_about_github);

        tvTitleConnect = findViewById(R.id.tv_title_connect);
        tvTitleSafety = findViewById(R.id.tv_title_safety);
        tvTitleResults = findViewById(R.id.tv_title_results);
        tvTitleLogs = findViewById(R.id.tv_title_logs);
        tvTitleSettings = findViewById(R.id.tv_title_settings);

        boxUsbControls = findViewById(R.id.box_usb_controls);
        boxTcpControls = findViewById(R.id.box_tcp_controls);
        etTcpHost = findViewById(R.id.et_tcp_host);
        etTcpHost.setText(CatalogsAndSettings.getLastHost(this));

        rbConnUsb = findViewById(R.id.rb_conn_usb);
        rbConnTcp = findViewById(R.id.rb_conn_tcp);
        rbConnLocal = findViewById(R.id.rb_conn_local);
        rbSafeReadOnly = findViewById(R.id.rb_safe_readonly);
        rbSafeGuided = findViewById(R.id.rb_safe_guided);
        rbSafeQuickFix = findViewById(R.id.rb_safe_quickfix);

        String savedSafety = CatalogsAndSettings.getSafetyMode(this);
        if (CatalogsAndSettings.SAFETY_GUIDED.equals(savedSafety)) rbSafeGuided.setChecked(true);
        else if (CatalogsAndSettings.SAFETY_QUICKFIX.equals(savedSafety)) rbSafeQuickFix.setChecked(true);
        else rbSafeReadOnly.setChecked(true);

        findingsContainer = findViewById(R.id.findings_list_container);
        btnRunCheck = findViewById(R.id.btn_run_check);
        btnThemePicker = findViewById(R.id.btn_theme_picker);
        btnPerfSettings = findViewById(R.id.btn_perf_settings);
        btnNotifSchedule = findViewById(R.id.btn_notif_schedule);
        refreshSettingsLabels();
    }

    private void loadLiveVersionHeader() {
        String vName = "1.0.0";
        long vCode = 1;
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            if (pi.versionName != null) vName = pi.versionName;
            vCode = Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode;
        } catch (Throwable ignored) {}
        String badge = "v" + vName + " (Build " + vCode + ")";
        tvAppVersion.setText(badge + " • Open-Source ADB & Local Tool");
        tvAboutDetails.setText("Version: " + badge
                + "\nRecent Changes: Filtered adbd command-echo lines from logcat diagnostics; USB-C OTG FunctionFS framing + 16KB buffer + ZLP fix; Wi-Fi TCP, Local Quick Check, Guided Auto-Fix, AMOLED True Black."
                + "\nVersion History: v1.0.2 (Build 3) — Logcat adbd echo filter | v1.0.1 (Build 2) — USB-C OTG fix | v1.0.0 (Build 1) — Initial Release."
                + "\nMIT Open-Source — authorized devices only.");
    }

    private void wireEvents() {
        findViewById(R.id.btn_help_header).setOnClickListener(v -> showHelp("app_header"));
        findViewById(R.id.btn_help_connect).setOnClickListener(v -> showHelp("conn_mode"));
        findViewById(R.id.btn_help_tcpip).setOnClickListener(v -> showHelp("usb_tcpip"));
        findViewById(R.id.btn_help_brand).setOnClickListener(v -> showHelp("brand_guide"));
        findViewById(R.id.btn_help_safety).setOnClickListener(v -> showHelp("safety_mode"));
        findViewById(R.id.btn_help_results).setOnClickListener(v -> showHelp("users_stuck"));
        findViewById(R.id.btn_help_logs).setOnClickListener(v -> showHelp("logs_export"));
        findViewById(R.id.btn_help_settings).setOnClickListener(v -> showHelp("settings"));
        findViewById(R.id.btn_help_about).setOnClickListener(v -> showHelp("about"));

        ((RadioGroup) findViewById(R.id.rg_conn_mode)).setOnCheckedChangeListener((g, id) -> {
            if (id == R.id.rb_conn_usb) { connMode = MODE_USB; boxUsbControls.setVisibility(View.VISIBLE); boxTcpControls.setVisibility(View.GONE); }
            else if (id == R.id.rb_conn_tcp) { connMode = MODE_TCP; boxUsbControls.setVisibility(View.GONE); boxTcpControls.setVisibility(View.VISIBLE); }
            else { connMode = MODE_LOCAL; boxUsbControls.setVisibility(View.GONE); boxTcpControls.setVisibility(View.GONE); }
        });

        ((RadioGroup) findViewById(R.id.rg_safety_mode)).setOnCheckedChangeListener((g, id) -> {
            if (id == R.id.rb_safe_guided) CatalogsAndSettings.setSafetyMode(this, CatalogsAndSettings.SAFETY_GUIDED);
            else if (id == R.id.rb_safe_quickfix) CatalogsAndSettings.setSafetyMode(this, CatalogsAndSettings.SAFETY_QUICKFIX);
            else CatalogsAndSettings.setSafetyMode(this, CatalogsAndSettings.SAFETY_READONLY);
            renderReportIfReady();
        });

        findViewById(R.id.btn_scan_usb).setOnClickListener(v -> scanUsbTargets(true));
        findViewById(R.id.btn_usb_tcpip).setOnClickListener(v -> switchUsbToTcpIp());
        findViewById(R.id.btn_brand_guide).setOnClickListener(v -> showBrandGuideDialog());
        btnRunCheck.setOnClickListener(v -> runDiagnosticCheck());
        findViewById(R.id.btn_copy_report).setOnClickListener(v -> {
            if (lastReport == null) { toast("Run a diagnostic check first."); return; }
            copyText(lastReport.redactedExportText, "Redacted report copied");
        });
        findViewById(R.id.btn_share_report).setOnClickListener(v -> shareReport());

        btnThemePicker.setOnClickListener(v -> showThemeDialog());
        btnPerfSettings.setOnClickListener(v -> showPerformanceDialog());
        btnNotifSchedule.setOnClickListener(v -> showNotificationScheduleDialog());
        findViewById(R.id.btn_test_notif).setOnClickListener(v -> testNotification());
        findViewById(R.id.btn_tips).setOnClickListener(v -> showTipsDialog());
        tvAboutGithub.setOnClickListener(v -> {
            try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("https://github.com/amolvbharambe/DroidAdbDoctor"))); }
            catch (Throwable ignored) {}
        });
    }

    private void registerUsbBroadcast() {
        IntentFilter f = new IntentFilter();
        f.addAction(UsbAdbClient.ACTION_USB_PERMISSION);
        f.addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED);
        f.addAction(UsbManager.ACTION_USB_DEVICE_DETACHED);
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(usbReceiver, f, Context.RECEIVER_EXPORTED);
        else registerReceiver(usbReceiver, f);
    }

    private void scanUsbTargets(boolean requestAuthIfMissing) {
        List<UsbAdbClient.UsbAdbTarget> list = UsbAdbClient.findAdbTargets(this);
        if (list.isEmpty()) {
            currentUsbTarget = null;
            tvUsbStatus.setText(UsbAdbClient.describeUsbBus(this));
            return;
        }
        currentUsbTarget = list.get(0);
        boolean perm = UsbAdbClient.hasPermission(this, currentUsbTarget.device);
        if (!perm && requestAuthIfMissing) {
            UsbAdbClient.requestPermission(this, currentUsbTarget.device);
            tvUsbStatus.setText("USB-C OTG: Requesting Android USB permission for " + currentUsbTarget.displayLabel() + "...");
            return;
        }
        tvUsbStatus.setText("USB-C OTG Ready: " + currentUsbTarget.displayLabel()
                + " [epOut=" + currentUsbTarget.epOut.getMaxPacketSize()
                + ", epIn=" + currentUsbTarget.epIn.getMaxPacketSize() + "]"
                + (perm ? " (USB Permission OK)" : " (Tap 'Scan / Auth USB' to grant permission)"));
    }

    private void switchUsbToTcpIp() {
        if (currentUsbTarget == null) { scanUsbTargets(true); if (currentUsbTarget == null) { setStatus("Connect target phone via USB-C OTG first.", true); return; } }
        setStatus("Sending tcpip:5555 over USB-C OTG...", false);
        bgExec.execute(() -> {
            AdbProtocol.ExecResult res = UsbAdbClient.exec(this, currentUsbTarget, "tcpip:5555", true, CatalogsAndSettings.getTimeoutMs(this));
            runOnUiThread(() -> setStatus(res.ok ? "Target switched to Wi-Fi TCP :5555! Unplug and use Wi-Fi TCP." : ("USB tcpip:5555 failed: " + res.message), !res.ok));
        });
    }

    private void runDiagnosticCheck() {
        final int timeoutMs = CatalogsAndSettings.getTimeoutMs(this);
        final int maxLogs = CatalogsAndSettings.getMaxLogLines(this);
        if (connMode == MODE_LOCAL) {
            setStatus("Running local readiness check on this device...", false);
            bgExec.execute(() -> {
                DeviceDiagnostics.Report rep = DeviceDiagnostics.runLocalQuickCheck(this);
                runOnUiThread(() -> onReportReady(rep));
            });
            return;
        }
        final String shellCmd = DeviceDiagnostics.buildRemoteAuditCommand(maxLogs);
        if (connMode == MODE_USB) {
            if (currentUsbTarget == null) scanUsbTargets(true);
            if (currentUsbTarget == null) { setStatus("No USB-C OTG target found.", true); return; }
            if (!UsbAdbClient.hasPermission(this, currentUsbTarget.device)) {
                UsbAdbClient.requestPermission(this, currentUsbTarget.device);
                setStatus("Approve USB permission popup on this phone, then retry.", true);
                return;
            }
            setStatus("Running AOSP audit over USB-C OTG...", false);
            final UsbAdbClient.UsbAdbTarget tgt = currentUsbTarget;
            bgExec.execute(() -> {
                AdbProtocol.ExecResult res = UsbAdbClient.exec(this, tgt, shellCmd, true, timeoutMs);
                runOnUiThread(() -> handleRemoteExecResult(tgt.displayLabel(), res));
            });
        } else {
            final String hostPort = etTcpHost.getText().toString().trim();
            if (hostPort.isEmpty()) { setStatus("Enter target IP:Port (e.g. 192.0.2.10:5555).", true); return; }
            CatalogsAndSettings.setLastHost(this, hostPort);
            setStatus("Connecting & scanning " + hostPort + " over Wi-Fi TCP...", false);
            bgExec.execute(() -> {
                AdbProtocol.ExecResult res = TcpAdbClient.exec(this, hostPort, shellCmd, true, timeoutMs);
                runOnUiThread(() -> handleRemoteExecResult(hostPort, res));
            });
        }
    }

    private void handleRemoteExecResult(String endpoint, AdbProtocol.ExecResult res) {
        if (!res.ok) { setStatus((res.needsPrompt ? "Approval needed: " : "Scan failed: ") + res.message, true); return; }
        onReportReady(DeviceDiagnostics.parseRemoteShellOutput(endpoint, res.stdoutText()));
    }

    private void onReportReady(DeviceDiagnostics.Report rep) {
        lastReport = rep; wizardIndex = 0;
        int fails = rep.count(DeviceDiagnostics.Severity.FAIL), warns = rep.count(DeviceDiagnostics.Severity.WARN);
        setStatus("Scan finished (" + rep.targetLabel + "): " + fails + " failure(s), " + warns + " warning(s).", fails > 0);
        renderReportIfReady();
    }

    private void renderReportIfReady() {
        if (lastReport == null) return;
        DeviceDiagnostics.Report rep = lastReport;
        int fails = rep.count(DeviceDiagnostics.Severity.FAIL), warns = rep.count(DeviceDiagnostics.Severity.WARN);
        tvResultsSummary.setText(rep.deviceSummary + "\n" + rep.maxUsersLine + " • Failures: " + fails + " • Warnings: " + warns);
        renderWizardCard(rep);

        findingsContainer.removeAllViews();
        boolean lightTheme = isLightEffective();
        int cardSubBg = lightTheme ? Color.parseColor("#E5E7EB") : Color.parseColor("#111827");
        int textPrimary = lightTheme ? Color.parseColor("#111827") : Color.parseColor("#F9FAFB");
        int textMuted = lightTheme ? Color.parseColor("#374151") : Color.parseColor("#9CA3AF");

        for (DeviceDiagnostics.Finding f : rep.findings) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.VERTICAL);
            row.setBackgroundColor(f.severity == DeviceDiagnostics.Severity.FAIL
                    ? (lightTheme ? Color.parseColor("#FEE2E2") : Color.parseColor("#2A0F14")) : cardSubBg);
            row.setPadding(22, 18, 22, 18);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            lp.bottomMargin = 16; row.setLayoutParams(lp);

            LinearLayout head = new LinearLayout(this); head.setOrientation(LinearLayout.HORIZONTAL);
            TextView title = new TextView(this);
            int badgeCol = f.severity == DeviceDiagnostics.Severity.FAIL ? Color.parseColor("#EF4444")
                    : (f.severity == DeviceDiagnostics.Severity.WARN ? Color.parseColor("#F59E0B") : Color.parseColor("#22C55E"));
            title.setText("[" + f.severity + "] [" + f.category + "] " + f.title);
            title.setTextColor(badgeCol); title.setTextSize(13.5f);
            title.setLayoutParams(new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
            head.addView(title);

            Button qBtn = new Button(this); qBtn.setText("?"); qBtn.setTextColor(Color.WHITE);
            qBtn.setBackgroundColor(Color.parseColor("#1E293B")); qBtn.setPadding(16, 4, 16, 4);
            qBtn.setOnClickListener(v -> showHelp(f.helpTopicKey));
            head.addView(qBtn); row.addView(head);

            TextView msg = new TextView(this); msg.setText(f.plainEnglish); msg.setTextColor(textPrimary);
            msg.setTextSize(12.5f); msg.setPadding(0, 8, 0, 4); row.addView(msg);

            if (!f.technicalDetail.isEmpty()) {
                TextView det = new TextView(this); det.setText(f.technicalDetail); det.setTextColor(textMuted);
                det.setTextSize(11f); row.addView(det);
            }

            if (f.terminalCommand != null || f.repairAction != null) {
                LinearLayout btns = new LinearLayout(this); btns.setOrientation(LinearLayout.HORIZONTAL); btns.setPadding(0, 10, 0, 0);
                if (f.terminalCommand != null) {
                    Button copyBtn = new Button(this); copyBtn.setText("Copy CLI"); copyBtn.setTextColor(Color.WHITE);
                    copyBtn.setBackgroundColor(Color.parseColor("#1F2937"));
                    copyBtn.setOnClickListener(v -> copyText(f.terminalCommand, "CLI command copied"));
                    btns.addView(copyBtn);
                }
                if (f.repairAction != null && !rep.isLocalMode) {
                    Button actBtn = new Button(this); actBtn.setText(f.repairAction.title); actBtn.setTextColor(Color.WHITE);
                    actBtn.setBackgroundColor(f.repairAction.destructive ? Color.parseColor("#B91C1C") : Color.parseColor("#1D4ED8"));
                    LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
                    blp.leftMargin = 12; actBtn.setLayoutParams(blp);
                    actBtn.setOnClickListener(v -> handleRepairRequest(f.repairAction));
                    btns.addView(actBtn);
                }
                row.addView(btns);
            }
            findingsContainer.addView(row);
        }

        if (rep.logs.isEmpty()) tvLogsPreview.setText("No matching lines found in current log buffer.");
        else {
            StringBuilder lsb = new StringBuilder();
            for (int i = 0; i < Math.min(rep.logs.size(), 60); i++) lsb.append(rep.logs.get(i)).append('\n');
            tvLogsPreview.setText(lsb.toString());
        }
    }

    private void renderWizardCard(DeviceDiagnostics.Report rep) {
        if (!CatalogsAndSettings.SAFETY_GUIDED.equals(CatalogsAndSettings.getSafetyMode(this))) { cardWizard.setVisibility(View.GONE); return; }
        List<DeviceDiagnostics.Finding> issues = new ArrayList<>();
        for (DeviceDiagnostics.Finding f : rep.findings) if (f.severity != DeviceDiagnostics.Severity.OK) issues.add(f);
        if (issues.isEmpty()) { cardWizard.setVisibility(View.GONE); return; }
        if (wizardIndex >= issues.size()) wizardIndex = issues.size() - 1;
        DeviceDiagnostics.Finding cur = issues.get(wizardIndex);

        cardWizard.removeAllViews(); cardWizard.setVisibility(View.VISIBLE);
        TextView hdr = new TextView(this);
        hdr.setText("Guided Auto-Fix Wizard (Step " + (wizardIndex + 1) + " of " + issues.size() + "): " + cur.title);
        hdr.setTextColor(Color.parseColor("#93C5FD")); hdr.setTextSize(14f); cardWizard.addView(hdr);

        TextView body = new TextView(this);
        body.setText(cur.plainEnglish); body.setTextColor(Color.WHITE); body.setTextSize(12.5f); body.setPadding(0, 8, 0, 10);
        cardWizard.addView(body);

        LinearLayout nav = new LinearLayout(this); nav.setOrientation(LinearLayout.HORIZONTAL);
        Button prev = new Button(this); prev.setText("Prev"); prev.setEnabled(wizardIndex > 0);
        prev.setOnClickListener(v -> { wizardIndex = Math.max(0, wizardIndex - 1); renderWizardCard(rep); }); nav.addView(prev);
        Button next = new Button(this); next.setText("Next"); next.setEnabled(wizardIndex < issues.size() - 1);
        next.setOnClickListener(v -> { wizardIndex = Math.min(issues.size() - 1, wizardIndex + 1); renderWizardCard(rep); }); nav.addView(next);
        if (cur.repairAction != null && !rep.isLocalMode) {
            Button fix = new Button(this); fix.setText(cur.repairAction.title); fix.setTextColor(Color.WHITE);
            fix.setBackgroundColor(cur.repairAction.destructive ? Color.parseColor("#B91C1C") : Color.parseColor("#2563EB"));
            fix.setOnClickListener(v -> handleRepairRequest(cur.repairAction)); nav.addView(fix);
        }
        cardWizard.addView(nav);
    }

    private void handleRepairRequest(DeviceDiagnostics.RepairAction action) {
        if (CatalogsAndSettings.SAFETY_READONLY.equals(CatalogsAndSettings.getSafetyMode(this))) {
            String cmd = action.terminalCommand(); copyText(cmd, "Read-Only Mode ON: copied CLI command");
            setStatus("Read-Only Audit Mode copied: " + cmd, false); return;
        }
        if (action.type == DeviceDiagnostics.ActionType.REMOVE_USER && action.userId == 0) { toast("User 0 cannot be removed."); return; }

        final boolean needsTyped = action.type == DeviceDiagnostics.ActionType.REMOVE_USER && (!action.isDisabledFlag || !action.isManagedProfile);
        final String expectedPhrase = action.isManagedProfile ? ("REMOVE PROFILE " + action.userId) : ("DELETE USER " + action.userId);

        AlertDialog.Builder b = new AlertDialog.Builder(this).setTitle(action.destructive ? "RED DANGER: " + action.title : action.title);
        StringBuilder msg = new StringBuilder();
        if (action.destructive) msg.append("WARNING: This modifies the target device.\n\n");
        msg.append("Command: ").append(action.terminalCommand()).append("\n");
        if (needsTyped) {
            msg.append("\nThis profile is NOT flagged DISABLED. Type '").append(expectedPhrase).append("' to confirm:");
            final EditText et = new EditText(this); et.setInputType(InputType.TYPE_CLASS_TEXT);
            b.setView(et); b.setMessage(msg.toString());
            b.setPositiveButton(action.title, (d, w) -> {
                if (!expectedPhrase.equals(et.getText().toString().trim())) { setStatus("Typed confirmation mismatch. Cancelled.", true); return; }
                executeRemoteRepair(action);
            });
        } else {
            b.setMessage(msg.toString());
            b.setPositiveButton(action.title, (d, w) -> executeRemoteRepair(action));
        }
        b.setNegativeButton("Cancel", null);
        b.show();
    }

    private void executeRemoteRepair(DeviceDiagnostics.RepairAction action) {
        String cmd;
        switch (action.type) {
            case REMOVE_USER: cmd = "pm remove-user " + action.userId; break;
            case CLEAR_DPC: cmd = "pm clear " + action.packageName; break;
            case RESTORE_PKG: cmd = "pm enable --user 0 " + action.packageName + "; cmd package install-existing --user 0 " + action.packageName + " 2>/dev/null || true"; break;
            default: return;
        }
        final int timeoutMs = CatalogsAndSettings.getTimeoutMs(this);
        setStatus("Running " + action.title + "...", false);
        bgExec.execute(() -> {
            AdbProtocol.ExecResult res = (connMode == MODE_USB && currentUsbTarget != null)
                    ? UsbAdbClient.exec(this, currentUsbTarget, cmd, true, timeoutMs)
                    : TcpAdbClient.exec(this, etTcpHost.getText().toString().trim(), cmd, true, timeoutMs);
            runOnUiThread(() -> {
                if (res.ok) { setStatus(action.title + " completed: " + res.stdoutText() + ". Re-scanning...", false); runDiagnosticCheck(); }
                else setStatus(action.title + " failed: " + res.message, true);
            });
        });
    }

    private void showBrandGuideDialog() {
        new AlertDialog.Builder(this).setTitle("Enable Developer Mode & ADB (Select Brand)")
                .setItems(CatalogsAndSettings.BRAND_NAMES, (d, which) -> new AlertDialog.Builder(this)
                        .setTitle(CatalogsAndSettings.BRAND_NAMES[which])
                        .setMessage(CatalogsAndSettings.getBrandGuideText(which))
                        .setPositiveButton("Close", null).show())
                .setNegativeButton("Close", null).show();
    }

    private void showThemeDialog() {
        final String[] labels = {"AMOLED True Black (#000000)", "Dark", "Light", "System Default"};
        final String[] vals = {CatalogsAndSettings.THEME_AMOLED, CatalogsAndSettings.THEME_DARK,
                CatalogsAndSettings.THEME_LIGHT, CatalogsAndSettings.THEME_SYSTEM};
        new AlertDialog.Builder(this).setTitle("Visual Theme").setItems(labels, (d, i) -> {
            CatalogsAndSettings.setTheme(this, vals[i]); applyTheme(); refreshSettingsLabels(); renderReportIfReady();
        }).show();
    }

    private void showPerformanceDialog() {
        final String[] opts = {"Fast LAN/USB (8s • 1500 logs)", "Balanced (12s • 2500 logs)", "Slow Wi-Fi (25s • 5000 logs)"};
        final int[] timeouts = {8000, 12000, 25000}; final int[] logs = {1500, 2500, 5000};
        new AlertDialog.Builder(this).setTitle("Performance Controls").setItems(opts, (d, i) -> {
            CatalogsAndSettings.setTimeoutMs(this, timeouts[i]); CatalogsAndSettings.setMaxLogLines(this, logs[i]); refreshSettingsLabels();
        }).show();
    }

    private void showNotificationScheduleDialog() {
        boolean on = CatalogsAndSettings.isNotifEnabled(this);
        int h = CatalogsAndSettings.getNotifHour(this), m = CatalogsAndSettings.getNotifMinute(this);
        new AlertDialog.Builder(this).setTitle("Scheduled Check Reminder")
                .setMessage("Current: " + (on ? String.format(Locale.US, "Daily at %02d:%02d", h, m) : "Off"))
                .setPositiveButton("Pick Custom Time (Enable Daily)", (d, w) -> {
                    requestNotifPermissionIfNeeded();
                    new TimePickerDialog(this, (view, hourOfDay, minute) -> {
                        CatalogsAndSettings.updateNotificationSchedule(this, true, hourOfDay, minute);
                        refreshSettingsLabels();
                        setStatus(String.format(Locale.US, "Daily reminder scheduled for %02d:%02d.", hourOfDay, minute), false);
                    }, h, m, true).show();
                })
                .setNeutralButton("Turn Off", (d, w) -> { CatalogsAndSettings.updateNotificationSchedule(this, false, h, m); refreshSettingsLabels(); })
                .setNegativeButton("Cancel", null).show();
    }

    private void testNotification() {
        requestNotifPermissionIfNeeded();
        ReminderReceiver.showNotification(this, "DroidAdbDoctor Test Alert", "Local scheduled notifications are active.");
        setStatus("Sent local test notification.", false);
    }

    private void requestNotifPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 501);
        }
    }

    private void showTipsDialog() {
        String tips = "• 'result: 11' usually indicates an existing DISABLED profile holding the single mMaxAllowed=1 slot.\n\n"
                + "• Keep the target screen awake during provisioning.\n\n"
                + "• On Xiaomi/HyperOS, enable 'USB debugging (Security settings)' before running repairs.\n\n"
                + "• Always turn Developer Options and Wireless Debugging OFF once diagnostics finish.";
        new AlertDialog.Builder(this).setTitle("Tips & Tricks").setMessage(tips).setPositiveButton("Close", null).show();
    }

    private void showHelp(String key) {
        CatalogsAndSettings.HelpEntry e = CatalogsAndSettings.help(key);
        new AlertDialog.Builder(this).setTitle((e.danger ? "WARNING — " : "") + e.title)
                .setMessage(e.body).setPositiveButton("Got It", null).show();
    }

    private void shareReport() {
        if (lastReport == null) { toast("Run a diagnostic check first."); return; }
        Intent i = new Intent(Intent.ACTION_SEND); i.setType("text/plain");
        i.putExtra(Intent.EXTRA_SUBJECT, "DroidAdbDoctor Redacted Report");
        i.putExtra(Intent.EXTRA_TEXT, lastReport.redactedExportText);
        startActivity(Intent.createChooser(i, "Share Redacted Report"));
    }

    private void copyText(String txt, String msg) {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("DroidAdbDoctor", txt));
        toast(msg);
    }

    private void refreshSettingsLabels() {
        String t = CatalogsAndSettings.getTheme(this);
        String tName = CatalogsAndSettings.THEME_AMOLED.equals(t) ? "AMOLED Black"
                : CatalogsAndSettings.THEME_DARK.equals(t) ? "Dark" : CatalogsAndSettings.THEME_LIGHT.equals(t) ? "Light" : "System";
        btnThemePicker.setText("Theme: " + tName);
        btnPerfSettings.setText("Perf: " + (CatalogsAndSettings.getTimeoutMs(this) / 1000) + "s / " + CatalogsAndSettings.getMaxLogLines(this) + "L");
        btnNotifSchedule.setText(String.format(Locale.US, "Reminder: %s (%02d:%02d)",
                CatalogsAndSettings.isNotifEnabled(this) ? "Daily" : "Off",
                CatalogsAndSettings.getNotifHour(this), CatalogsAndSettings.getNotifMinute(this)));
    }

    private boolean isLightEffective() {
        String t = CatalogsAndSettings.getTheme(this);
        if (CatalogsAndSettings.THEME_LIGHT.equals(t)) return true;
        if (CatalogsAndSettings.THEME_SYSTEM.equals(t)) {
            return (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) != Configuration.UI_MODE_NIGHT_YES;
        }
        return false;
    }

    private void applyTheme() {
        String t = CatalogsAndSettings.getTheme(this);
        boolean light = isLightEffective(), amoled = CatalogsAndSettings.THEME_AMOLED.equals(t);
        int bg = light ? Color.parseColor("#F3F4F6") : (amoled ? Color.BLACK : Color.parseColor("#111318"));
        int hdrBg = light ? Color.WHITE : (amoled ? Color.parseColor("#080A0F") : Color.parseColor("#181B22"));
        int cardBg = light ? Color.WHITE : (amoled ? Color.parseColor("#0B0E14") : Color.parseColor("#1B1F27"));
        int fg = light ? Color.parseColor("#111827") : Color.WHITE;
        int rbText = light ? Color.parseColor("#1F2937") : Color.parseColor("#E5E7EB");

        rootContainer.setBackgroundColor(bg); topHeaderBar.setBackgroundColor(hdrBg);
        for (LinearLayout c : new LinearLayout[]{cardConnect, cardSafety, cardResults, cardLogs, cardSettings}) c.setBackgroundColor(cardBg);
        boxAbout.setBackgroundColor(light ? Color.parseColor("#E5E7EB") : Color.parseColor("#05070A"));
        tvLogsPreview.setBackgroundColor(light ? Color.parseColor("#E5E7EB") : Color.parseColor("#05070A"));
        tvAppTitle.setTextColor(fg); tvAboutDev.setTextColor(fg);
        for (TextView tv : new TextView[]{tvTitleConnect, tvTitleSafety, tvTitleResults, tvTitleLogs, tvTitleSettings}) tv.setTextColor(fg);
        for (RadioButton rb : new RadioButton[]{rbConnUsb, rbConnTcp, rbConnLocal, rbSafeReadOnly, rbSafeGuided, rbSafeQuickFix}) rb.setTextColor(rbText);
        etTcpHost.setTextColor(fg);
    }

    private void setStatus(String msg, boolean isError) {
        tvStatusBanner.setText(msg);
        tvStatusBanner.setTextColor(isError ? Color.parseColor("#FCA5A5") : Color.parseColor("#A7F3D0"));
        tvStatusBanner.setBackgroundColor(isError ? Color.parseColor("#3B0D12") : Color.parseColor("#0D281D"));
    }

    private void toast(String msg) { Toast.makeText(this, msg, Toast.LENGTH_SHORT).show(); }
}
