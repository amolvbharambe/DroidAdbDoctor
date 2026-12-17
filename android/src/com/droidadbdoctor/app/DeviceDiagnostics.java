package com.droidadbdoctor.app;

import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Build;
import android.os.Environment;
import android.os.StatFs;
import android.os.UserHandle;
import android.os.UserManager;
import android.provider.Settings;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Shared diagnostic runner, parser, redactor, and error-translator for Remote ADB (USB/TCP) and Local Check.
 */
public final class DeviceDiagnostics {

    public enum Severity { OK, WARN, FAIL }
    public enum ActionType { NONE, REMOVE_USER, CLEAR_DPC, RESTORE_PKG }

    public static final class RepairAction {
        public final ActionType type;
        public final int userId;
        public final boolean isDisabledFlag;
        public final boolean isManagedProfile;
        public final String packageName;
        public final String title;
        public final boolean destructive;

        public RepairAction(ActionType type, int userId, boolean isDisabledFlag, boolean isManagedProfile,
                            String packageName, String title, boolean destructive) {
            this.type = type;
            this.userId = userId;
            this.isDisabledFlag = isDisabledFlag;
            this.isManagedProfile = isManagedProfile;
            this.packageName = packageName != null ? packageName : "";
            this.title = title != null ? title : "";
            this.destructive = destructive;
        }

        public String terminalCommand() {
            switch (type) {
                case REMOVE_USER: return "adb shell pm remove-user " + userId;
                case CLEAR_DPC: return "adb shell pm clear " + packageName;
                case RESTORE_PKG: return "adb shell pm enable --user 0 " + packageName;
                default: return "";
            }
        }
    }

    public static final class UserRow {
        public final int userId;
        public final String name;
        public final String userType;
        public final String flagLabels;
        public final String state;
        public final String createdAgo;
        public final boolean isManagedProfile;
        public final boolean isDisabled;
        public final boolean isCloneOrXSpace;

        public UserRow(int userId, String name, String userType, String flagLabels, String state,
                       String createdAgo, boolean isManagedProfile, boolean isDisabled, boolean isCloneOrXSpace) {
            this.userId = userId; this.name = name; this.userType = userType; this.flagLabels = flagLabels;
            this.state = state; this.createdAgo = createdAgo;
            this.isManagedProfile = isManagedProfile; this.isDisabled = isDisabled; this.isCloneOrXSpace = isCloneOrXSpace;
        }
    }

    public static final class Finding {
        public final Severity severity;
        public final String category;
        public final String title;
        public final String plainEnglish;
        public final String technicalDetail;
        public final String terminalCommand;
        public final RepairAction repairAction;
        public final String helpTopicKey;

        public Finding(Severity severity, String category, String title, String plainEnglish,
                       String technicalDetail, String terminalCommand, RepairAction repairAction, String helpTopicKey) {
            this.severity = severity; this.category = category; this.title = title; this.plainEnglish = plainEnglish;
            this.technicalDetail = technicalDetail != null ? technicalDetail : "";
            this.terminalCommand = terminalCommand; this.repairAction = repairAction; this.helpTopicKey = helpTopicKey;
        }
    }

    public static final class Report {
        public final boolean isLocalMode;
        public final String targetLabel;
        public final String deviceSummary;
        public final String maxUsersLine;
        public final List<UserRow> users;
        public final List<Finding> findings;
        public final List<String> logs;
        public final String redactedExportText;

        public Report(boolean isLocalMode, String targetLabel, String deviceSummary, String maxUsersLine,
                      List<UserRow> users, List<Finding> findings, List<String> logs, String redactedExportText) {
            this.isLocalMode = isLocalMode; this.targetLabel = targetLabel; this.deviceSummary = deviceSummary;
            this.maxUsersLine = maxUsersLine; this.users = users; this.findings = findings;
            this.logs = logs; this.redactedExportText = redactedExportText;
        }

        public int count(Severity s) {
            int c = 0; for (Finding f : findings) if (f.severity == s) c++; return c;
        }
    }

    private DeviceDiagnostics() {}

    public static String buildRemoteAuditCommand(int maxLogLines) {
        return "echo '@@PROPS@@';"
                + "getprop ro.product.manufacturer;"
                + "getprop ro.product.brand;"
                + "getprop ro.product.model;"
                + "getprop ro.build.version.release;"
                + "getprop ro.build.version.sdk;"
                + "echo '@@USERS_LIST@@';"
                + "pm list users 2>/dev/null;"
                + "pm get-max-users 2>/dev/null;"
                + "echo '@@DUMPSYS_USER@@';"
                + "dumpsys user 2>/dev/null;"
                + "echo '@@DUMPSYS_DPM@@';"
                + "dumpsys device_policy 2>/dev/null | head -n 160;"
                + "echo '@@PKGS_ALL@@';"
                + "pm list packages --user 0 2>/dev/null;"
                + "echo '@@PKGS_DIS@@';"
                + "pm list packages -d --user 0 2>/dev/null;"
                + "echo '@@SETTINGS@@';"
                + "echo dev_prov=$(settings get global device_provisioned 2>/dev/null);"
                + "echo user_setup=$(settings get secure user_setup_complete 2>/dev/null);"
                + "echo adb_on=$(settings get global adb_enabled 2>/dev/null);"
                + "echo adb_wifi=$(settings get global adb_wifi_enabled 2>/dev/null);"
                + "echo dev_opts=$(settings get global development_settings_enabled 2>/dev/null);"
                + "echo dns_mode=$(settings get global private_dns_mode 2>/dev/null);"
                + "echo dns_host=$(settings get global private_dns_specifier 2>/dev/null);"
                + "echo vpn=$(ip link show 2>/dev/null | grep -E 'tun[0-9]|ppp[0-9]');"
                + "echo '@@LOGCAT@@';"
                + "logcat -d -t " + maxLogLines + " 2>/dev/null | grep -iE 'Provisioning|VoltronMP|clouddpc|DevicePolicy|UserManager|ManagedProvisioning|CreateManagedProfile|RollbackWorker|ServiceSpecificException|canAddMoreUsers|User limit' | grep -vE '[VDIWEFA][/ ]+adbd' | tail -n 80";
    }

    public static Report parseRemoteShellOutput(String endpointLabel, String rawOutput) {
        Map<String, String> sec = splitSections(rawOutput);
        String[] props = nonEmptyLines(sec.get("PROPS"));
        String mfr = props.length > 0 ? props[0] : "Unknown";
        String brand = props.length > 1 ? props[1] : "";
        String model = props.length > 2 ? props[2] : endpointLabel;
        String rel = props.length > 3 ? props[3] : "?";
        String sdk = props.length > 4 ? props[4] : "?";
        String deviceSummary = mfr + " / " + brand + " " + model + " • Android " + rel + " (SDK " + sdk + ")";

        String usersRaw = safe(sec.get("USERS_LIST"));
        String maxUsersLine = "Unknown";
        for (String line : usersRaw.split("\n")) {
            if (line.contains("Maximum")) { maxUsersLine = line.trim(); break; }
        }
        String dumpsysUser = safe(sec.get("DUMPSYS_USER"));
        String dumpsysDpm = safe(sec.get("DUMPSYS_DPM"));

        Set<String> pkgsAll = new HashSet<>();
        for (String line : safe(sec.get("PKGS_ALL")).split("\n")) {
            String t = line.replace("package:", "").trim();
            if (!t.isEmpty()) pkgsAll.add(t);
        }
        Set<String> pkgsDis = new HashSet<>();
        for (String line : safe(sec.get("PKGS_DIS")).split("\n")) {
            String t = line.replace("package:", "").trim();
            if (!t.isEmpty()) pkgsDis.add(t);
        }

        Map<String, String> settings = new HashMap<>();
        for (String line : safe(sec.get("SETTINGS")).split("\n")) {
            int eq = line.indexOf('=');
            if (eq > 0) settings.put(line.substring(0, eq).trim(), line.substring(eq + 1).trim());
        }

        List<UserRow> users = parseUsers(dumpsysUser, usersRaw);
        List<Finding> findings = new ArrayList<>();

        List<UserRow> managed = new ArrayList<>();
        for (UserRow u : users) if (u.isManagedProfile) managed.add(u);
        if (managed.isEmpty()) {
            findings.add(new Finding(Severity.OK, "Users", "No Stuck Managed Profile Occupying Slot",
                    "No existing Managed Profile occupies the limit on User 0.",
                    maxUsersLine, null, null, "users_stuck"));
        } else {
            for (UserRow u : managed) {
                if (u.isDisabled) {
                    findings.add(new Finding(Severity.FAIL, "Users",
                            "Stuck DISABLED Profile: User " + u.userId,
                            "Incomplete Managed Profile (User " + u.userId + ") has FLAG_DISABLED. It is hidden from Settings but fills mMaxAllowed=1, causing 'result: 11' failures.",
                            "Flags: " + u.flagLabels + " • Created " + u.createdAgo,
                            "adb shell pm remove-user " + u.userId,
                            new RepairAction(ActionType.REMOVE_USER, u.userId, true, true, "", "Remove Stuck User " + u.userId, true),
                            "users_stuck"));
                } else {
                    findings.add(new Finding(Severity.WARN, "Users",
                            "Active Managed Profile Exists: User " + u.userId,
                            "A Managed Profile (User " + u.userId + ") is active. Android blocks creating a second profile alongside it.",
                            "State: " + u.state + " • Flags: " + u.flagLabels,
                            "adb shell pm remove-user " + u.userId,
                            new RepairAction(ActionType.REMOVE_USER, u.userId, false, true, "", "Remove Profile " + u.userId, true),
                            "users_stuck"));
                }
            }
        }

        List<UserRow> clones = new ArrayList<>();
        for (UserRow u : users) if (u.isCloneOrXSpace) clones.add(u);
        if (!clones.isEmpty()) {
            StringBuilder sb = new StringBuilder();
            for (UserRow c : clones) {
                if (sb.length() > 0) sb.append(", ");
                sb.append("User ").append(c.userId).append(" (").append(c.name).append(")");
            }
            findings.add(new Finding(Severity.WARN, "OEM Clones", "OEM Clone / Dual-App User Detected",
                    "Found " + sb + ". OEM clone profiles can consume user slots near max-users.",
                    maxUsersLine, null, null, "oem_clones"));
        }

        boolean hasDo = dumpsysDpm.contains("Device Owner:")
                || Pattern.compile("Device Owner Type:\\s*[0-9]").matcher(dumpsysDpm).find();
        if (hasDo) {
            findings.add(new Finding(Severity.FAIL, "Device Policy", "Device Owner Active",
                    "A Device Owner is already set; Android forbids adding a secondary Managed Profile on top of a Device Owner.",
                    extractSnippet(dumpsysDpm, "Device Owner"), null, null, "device_policy"));
        } else if (dumpsysDpm.contains("Profile Owner (User")) {
            findings.add(new Finding(Severity.WARN, "Device Policy", "Existing Profile Owner Registered",
                    "DevicePolicyManager records an existing Profile Owner. Removing a stuck DISABLED user above clears this lock.",
                    extractSnippet(dumpsysDpm, "Profile Owner"), null, null, "device_policy"));
        } else {
            findings.add(new Finding(Severity.OK, "Device Policy", "Device Policy Manager Clear",
                    "No Device Owner or leftover Profile Owner is blocking setup.",
                    "Device Owner Type: -1", null, null, "device_policy"));
        }

        addPackageFindings(findings, pkgsAll, pkgsDis);

        String devProv = safeVal(settings, "dev_prov", "null");
        String userSetup = safeVal(settings, "user_setup", "null");
        if (!"1".equals(devProv) || !"1".equals(userSetup)) {
            findings.add(new Finding(Severity.FAIL, "Setup & Network", "Device Setup Flags Incomplete",
                    "device_provisioned=" + devProv + ", user_setup_complete=" + userSetup + ". ManagedProvisioning requires both to be 1.",
                    "Settings global/secure flags", null, null, "compliance_settings"));
        }
        String adbOn = safeVal(settings, "adb_on", "0");
        String adbWifi = safeVal(settings, "adb_wifi", "0");
        String devOpts = safeVal(settings, "dev_opts", "0");
        if ("1".equals(adbOn) || "1".equals(adbWifi) || "1".equals(devOpts)) {
            findings.add(new Finding(Severity.WARN, "Setup & Network", "Developer Options / ADB Currently ON",
                    "Needed right now for ADB checks. Turn Developer options OFF afterward for device security.",
                    "dev_opts=" + devOpts + ", adb=" + adbOn + ", wifi_adb=" + adbWifi, null, null, "compliance_settings"));
        }
        String dnsMode = safeVal(settings, "dns_mode", "null");
        String dnsHost = safeVal(settings, "dns_host", "null");
        if ("hostname".equals(dnsMode) && !dnsHost.isEmpty() && !"null".equals(dnsHost)) {
            findings.add(new Finding(Severity.WARN, "Setup & Network", "Custom Private DNS Active (" + dnsHost + ")",
                    "Strict Private DNS providers can block provisioning domains. Set Private DNS to Automatic if network checks stall.",
                    "private_dns_mode=hostname", null, null, "compliance_settings"));
        }
        String vpn = safeVal(settings, "vpn", "");
        if (!vpn.isEmpty()) {
            findings.add(new Finding(Severity.WARN, "Setup & Network", "Active VPN Tunnel Detected",
                    "Disconnect personal VPNs if provisioning requests time out.", vpn, null, null, "compliance_settings"));
        }

        List<String> logs = new ArrayList<>();
        List<String> errHits = new ArrayList<>();
        for (String line : safe(sec.get("LOGCAT")).split("\n")) {
            String clean = redactSensitive(line.trim());
            if (clean.isEmpty() || isSelfAdbEcho(clean)) continue;
            logs.add(clean);
            if (clean.contains("ProvisioningException") || clean.contains("DPM_PRECONDITION")
                    || clean.contains("result: 11") || clean.contains("CreateManagedProfileTask failed")
                    || clean.contains("ServiceSpecificException")) {
                errHits.add(clean);
            }
        }
        if (!errHits.isEmpty()) {
            boolean has11 = false;
            for (String e : errHits) if (e.contains("result: 11")) has11 = true;
            findings.add(new Finding(Severity.FAIL, "Logs",
                    has11 ? "Error Code 11: Cannot Add Managed Profile" : "Provisioning Exception Found",
                    has11 ? "Android rejected createManagedProfile() with result: 11 (CODE_CANNOT_ADD_MANAGED_PROFILE) because a Managed Profile slot is already occupied."
                          : "Provisioning threw an exception in device logs. Inspect the Logs section for details.",
                    errHits.get(errHits.size() - 1),
                    "adb logcat -d -t 500 | grep -iE 'Provisioning|VoltronMP|clouddpc'",
                    null, "logs_export"));
        } else {
            findings.add(new Finding(Severity.OK, "Logs", "No Recent Provisioning Exceptions in Buffer",
                    "Reproduce the issue once on the target phone and re-scan right away if needed.",
                    "Scanned logcat buffer", null, null, "logs_export"));
        }

        String export = buildExportText(endpointLabel, deviceSummary, maxUsersLine, users, findings, logs);
        return new Report(false, endpointLabel, deviceSummary, maxUsersLine, users, findings, logs, export);
    }

    private static boolean isSelfAdbEcho(String line) {
        if (line.contains("logcat -d -t")) return true;
        return line.matches(".*(?:^|\\s)[VDIWEFA][/ ]+adbd(?:\\(\\d+\\))?\\s*:.*");
    }

    public static Report runLocalQuickCheck(Context ctx) {
        List<Finding> findings = new ArrayList<>();
        List<UserRow> users = new ArrayList<>();
        String deviceSummary = Build.MANUFACTURER + " / " + Build.BRAND + " " + Build.MODEL
                + " • Android " + Build.VERSION.RELEASE + " (SDK " + Build.VERSION.SDK_INT + ")";

        UserManager um = (UserManager) ctx.getSystemService(Context.USER_SERVICE);
        List<UserHandle> profiles = um != null ? um.getUserProfiles() : new ArrayList<>();
        int profileCount = profiles != null ? profiles.size() : 1;
        if (profileCount > 1) {
            findings.add(new Finding(Severity.WARN, "Local Profiles", "Multiple Profiles Visible (" + profileCount + ")",
                    "Another profile is attached to this user. Connect via Mac or USB-C OTG ADB to inspect exact User IDs.",
                    "UserManager.getUserProfiles().size() = " + profileCount, "adb shell pm list users", null, "users_stuck"));
        } else {
            findings.add(new Finding(Severity.OK, "Local Profiles", "Only 1 Visible Profile (Disabled Users Require ADB)",
                    "Android hides FLAG_DISABLED stuck users from standard apps. Use Mac or USB-C OTG ADB if provisioning fails.",
                    "getUserProfiles() count = " + profileCount, "adb shell pm list users", null, "users_stuck"));
        }

        DevicePolicyManager dpm = (DevicePolicyManager) ctx.getSystemService(Context.DEVICE_POLICY_SERVICE);
        List<ComponentName> admins = dpm != null ? dpm.getActiveAdmins() : null;
        if (admins != null && !admins.isEmpty()) {
            StringBuilder sb = new StringBuilder();
            for (ComponentName cn : admins) { if (sb.length() > 0) sb.append(", "); sb.append(cn.getPackageName()); }
            findings.add(new Finding(Severity.WARN, "Device Policy", "Active Device Admin(s) on This Profile",
                    "Active admins: " + sb + ".", sb.toString(), null, null, "device_policy"));
        } else {
            findings.add(new Finding(Severity.OK, "Device Policy", "No Device Admin Active on Current Profile",
                    "No active Device Admin in this user space.", "getActiveAdmins() empty", null, null, "device_policy"));
        }

        PackageManager pm = ctx.getPackageManager();
        Set<String> pkgsAll = new HashSet<>();
        Set<String> pkgsDis = new HashSet<>();
        String[] watchPkgs = {
                "com.android.managedprovisioning",
                "com.google.android.apps.work.clouddpc",
                "com.afwsamples.testdpc",
                "com.google.android.gms"
        };
        for (String pkg : watchPkgs) {
            try {
                ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
                pkgsAll.add(pkg);
                if (!ai.enabled) pkgsDis.add(pkg);
            } catch (PackageManager.NameNotFoundException ignored) {}
        }
        addPackageFindings(findings, pkgsAll, pkgsDis);

        int devProv = Settings.Global.getInt(ctx.getContentResolver(), Settings.Global.DEVICE_PROVISIONED, 1);
        int adbOn = Settings.Global.getInt(ctx.getContentResolver(), Settings.Global.ADB_ENABLED, 0);
        int devOpts = Settings.Global.getInt(ctx.getContentResolver(), Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0);
        if (devProv != 1) {
            findings.add(new Finding(Severity.FAIL, "Setup", "device_provisioned != 1",
                    "Device setup flag is incomplete.", "device_provisioned=" + devProv, null, null, "compliance_settings"));
        }
        if (adbOn == 1 || devOpts == 1) {
            findings.add(new Finding(Severity.WARN, "Security", "Developer Options / USB Debugging ON",
                    "Useful for ADB checks; turn Developer options OFF once finished.", "dev_opts=" + devOpts + ", adb=" + adbOn, null, null, "compliance_settings"));
        } else {
            findings.add(new Finding(Severity.OK, "Security", "Developer Options & USB Debugging OFF",
                    "Debugging switches are cleanly OFF.", "dev_opts=0, adb=0", null, null, "compliance_settings"));
        }

        ConnectivityManager cm = (ConnectivityManager) ctx.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm != null) {
            Network net = cm.getActiveNetwork();
            NetworkCapabilities nc = net != null ? cm.getNetworkCapabilities(net) : null;
            if (nc != null && nc.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                findings.add(new Finding(Severity.WARN, "Network", "VPN Active on This Device",
                        "Disconnect personal VPNs if provisioning network requests time out.", "TRANSPORT_VPN=true", null, null, "compliance_settings"));
            }
        }

        StatFs stat = new StatFs(Environment.getDataDirectory().getPath());
        long freeMb = stat.getAvailableBytes() / (1024L * 1024L);
        findings.add(new Finding(freeMb < 1500 ? Severity.WARN : Severity.OK, "Storage",
                "Internal Free Storage: " + freeMb + " MB",
                freeMb < 1500 ? "Low storage may prevent creating a new user container." : "Sufficient free storage available.",
                freeMb + " MB free", null, null, "compliance_settings"));

        List<String> logs = new ArrayList<>();
        logs.add("Local Check mode has no READ_LOGS permission. Connect via USB-C OTG or Wi-Fi ADB from another phone/Mac to inspect logcat and hidden DISABLED users.");
        String export = buildExportText("This Device (Local Check)", deviceSummary, "Requires ADB shell", users, findings, logs);
        return new Report(true, "This Device", deviceSummary, "Requires ADB shell", users, findings, logs, export);
    }

    private static void addPackageFindings(List<Finding> findings, Set<String> pkgsAll, Set<String> pkgsDis) {
        String[][] critical = {
                {"com.android.managedprovisioning", "Android ManagedProvisioning (Required)", "1"},
                {"com.google.android.apps.work.clouddpc", "Google Android Device Policy (CloudDPC)", "0"},
                {"com.afwsamples.testdpc", "AOSP Test DPC", "0"},
                {"com.google.android.gms", "Google Play Services", "1"}
        };
        for (String[] item : critical) {
            String pkg = item[0], label = item[1];
            boolean req = "1".equals(item[2]);
            boolean inst = pkgsAll.contains(pkg), dis = pkgsDis.contains(pkg);

            if (inst && dis) {
                findings.add(new Finding(Severity.FAIL, "Packages", label + " Disabled",
                        pkg + " is disabled on User 0. Re-enable it so provisioning can run.",
                        pkg, "adb shell pm enable --user 0 " + pkg,
                        new RepairAction(ActionType.RESTORE_PKG, 0, false, false, pkg, "Re-Enable " + pkg, false), "mdm_packages"));
            } else if (!inst && req) {
                findings.add(new Finding(Severity.FAIL, "Packages", label + " Missing",
                        "Required system package " + pkg + " was not found on User 0.",
                        pkg, "adb shell cmd package install-existing --user 0 " + pkg,
                        new RepairAction(ActionType.RESTORE_PKG, 0, false, false, pkg, "Restore " + pkg, false), "mdm_packages"));
            } else if (inst) {
                boolean canClear = "com.google.android.apps.work.clouddpc".equals(pkg) || "com.afwsamples.testdpc".equals(pkg);
                findings.add(new Finding(Severity.OK, "Packages", label + " Ready",
                        "Installed and enabled on User 0.", pkg,
                        canClear ? "adb shell pm clear " + pkg : null,
                        canClear ? new RepairAction(ActionType.CLEAR_DPC, 0, false, false, pkg, "Clear " + pkg, true) : null,
                        canClear ? "reset_dpc" : "mdm_packages"));
            }
        }
    }

    private static List<UserRow> parseUsers(String dumpsysUser, String usersRaw) {
        List<UserRow> list = new ArrayList<>();
        int curId = -1; String name = "", type = "", flags = "", state = "", created = "";
        for (String raw : dumpsysUser.split("\n")) {
            String line = raw.trim();
            if (line.startsWith("Device properties:")) break;
            if (line.startsWith("UserInfo{")) {
                if (curId >= 0) list.add(makeUserRow(curId, name, type, flags, state, created));
                curId = -1; name = ""; type = ""; flags = ""; state = ""; created = "";
                int b = line.indexOf('{'), e = line.indexOf('}');
                if (b >= 0 && e > b) {
                    String[] p = line.substring(b + 1, e).split(":");
                    if (p.length >= 2) try { curId = Integer.parseInt(p[0].trim()); name = p[1].trim(); } catch (NumberFormatException ignored) {}
                }
            } else if (curId >= 0) {
                if (line.startsWith("Type:")) type = line.substring(5).trim();
                else if (line.startsWith("Flags:")) flags = line.substring(6).trim();
                else if (line.startsWith("State:")) state = line.substring(6).trim();
                else if (line.startsWith("Created:")) created = line.substring(8).trim();
            }
        }
        if (curId >= 0) list.add(makeUserRow(curId, name, type, flags, state, created));

        if (list.isEmpty()) {
            Matcher m = Pattern.compile("UserInfo\\{(\\d+):([^:}]+):").matcher(usersRaw);
            while (m.find()) {
                try { list.add(makeUserRow(Integer.parseInt(m.group(1)), m.group(2), "", "", "unknown", "")); }
                catch (NumberFormatException ignored) {}
            }
        }
        return list;
    }

    private static UserRow makeUserRow(int uid, String name, String type, String flags, String state, String created) {
        boolean managed = type.contains("MANAGED") || flags.contains("MANAGED_PROFILE");
        boolean disabled = flags.contains("DISABLED");
        boolean clone = uid == 999 || uid == 95 || uid == 150 || type.contains("CLONE") || type.contains("XSPACE");
        return new UserRow(uid, name, type, flags, state, created, managed, disabled, clone);
    }

    private static Map<String, String> splitSections(String text) {
        Map<String, String> map = new HashMap<>();
        String key = null; StringBuilder sb = new StringBuilder();
        for (String line : safe(text).split("\n")) {
            String t = line.replace("\r", "");
            if (t.startsWith("@@") && t.endsWith("@@") && t.length() > 4) {
                if (key != null) map.put(key, sb.toString());
                key = t.substring(2, t.length() - 2); sb.setLength(0);
            } else if (key != null) sb.append(t).append('\n');
        }
        if (key != null) map.put(key, sb.toString());
        return map;
    }

    private static String[] nonEmptyLines(String text) {
        List<String> out = new ArrayList<>();
        for (String l : safe(text).split("\n")) { String t = l.trim(); if (!t.isEmpty()) out.add(t); }
        return out.toArray(new String[0]);
    }

    private static String extractSnippet(String text, String needle) {
        String[] lines = safe(text).split("\n");
        for (int i = 0; i < lines.length; i++) {
            if (lines[i].contains(needle)) {
                StringBuilder sb = new StringBuilder();
                for (int j = i; j < Math.min(lines.length, i + 4); j++) {
                    if (sb.length() > 0) sb.append(" | ");
                    sb.append(lines[j].trim());
                }
                return redactSensitive(sb.toString());
            }
        }
        return "";
    }

    public static String redactSensitive(String input) {
        if (input == null) return "";
        String s = input.replaceAll("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "[REDACTED_EMAIL]");
        s = s.replaceAll("RefreshToken=[^, }\\]]+", "RefreshToken=[REDACTED]");
        s = s.replaceAll("AadUserId=[^, }\\]]+", "AadUserId=[REDACTED]");
        return s;
    }

    private static String buildExportText(String target, String summary, String maxUsers,
                                          List<UserRow> users, List<Finding> findings, List<String> logs) {
        StringBuilder sb = new StringBuilder();
        sb.append("DroidAdbDoctor Redacted Report (").append(new SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(new Date())).append(")\n");
        sb.append("Target: ").append(target).append("\nDevice: ").append(summary).append("\nLimits: ").append(maxUsers).append("\n\n=== USERS ===\n");
        for (UserRow u : users) sb.append("User ").append(u.userId).append(" (").append(u.name).append(") | ").append(u.userType).append(" | ").append(u.flagLabels).append("\n");
        sb.append("\n=== FINDINGS ===\n");
        for (Finding f : findings) {
            sb.append("[").append(f.severity).append("] [").append(f.category).append("] ").append(f.title).append("\n  ").append(f.plainEnglish).append("\n");
            if (f.terminalCommand != null) sb.append("  CLI: ").append(f.terminalCommand).append("\n");
        }
        sb.append("\n=== REDACTED LOGS ===\n");
        for (String l : logs) sb.append(l).append('\n');
        return redactSensitive(sb.toString());
    }

    private static String safe(String s) { return s != null ? s : ""; }
    private static String safeVal(Map<String, String> m, String k, String def) { String v = m.get(k); return (v == null || v.isEmpty()) ? def : v; }
}
