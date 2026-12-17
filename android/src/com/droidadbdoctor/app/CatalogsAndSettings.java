package com.droidadbdoctor.app;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import java.util.Calendar;
import java.util.HashMap;
import java.util.Map;

/**
 * Settings persistence, per-brand ADB guides, and ? help catalog.
 */
public final class CatalogsAndSettings {

    public static final String THEME_AMOLED = "amoled";
    public static final String THEME_DARK = "dark";
    public static final String THEME_LIGHT = "light";
    public static final String THEME_SYSTEM = "system";

    public static final String SAFETY_READONLY = "readonly";
    public static final String SAFETY_GUIDED = "guided";
    public static final String SAFETY_QUICKFIX = "quickfix";

    private static final String PREF = "dad_prefs";

    private CatalogsAndSettings() {}

    public static SharedPreferences prefs(Context ctx) { return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE); }

    public static String getTheme(Context ctx) { return prefs(ctx).getString("theme", THEME_AMOLED); }
    public static void setTheme(Context ctx, String t) { prefs(ctx).edit().putString("theme", t).apply(); }

    public static String getSafetyMode(Context ctx) { return prefs(ctx).getString("safety", SAFETY_READONLY); }
    public static void setSafetyMode(Context ctx, String s) { prefs(ctx).edit().putString("safety", s).apply(); }

    public static int getTimeoutMs(Context ctx) { return prefs(ctx).getInt("timeout_ms", 12000); }
    public static void setTimeoutMs(Context ctx, int ms) { prefs(ctx).edit().putInt("timeout_ms", ms).apply(); }

    public static int getMaxLogLines(Context ctx) { return prefs(ctx).getInt("max_logs", 2500); }
    public static void setMaxLogLines(Context ctx, int lines) { prefs(ctx).edit().putInt("max_logs", lines).apply(); }

    public static String getLastHost(Context ctx) { return prefs(ctx).getString("last_host", "192.0.2.10:5555"); }
    public static void setLastHost(Context ctx, String h) { prefs(ctx).edit().putString("last_host", h).apply(); }

    public static boolean isNotifEnabled(Context ctx) { return prefs(ctx).getBoolean("notif_on", false); }
    public static int getNotifHour(Context ctx) { return prefs(ctx).getInt("notif_hour", 10); }
    public static int getNotifMinute(Context ctx) { return prefs(ctx).getInt("notif_min", 0); }

    public static void updateNotificationSchedule(Context ctx, boolean enabled, int hour, int minute) {
        prefs(ctx).edit().putBoolean("notif_on", enabled).putInt("notif_hour", hour).putInt("notif_min", minute).apply();
        AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        PendingIntent pi = PendingIntent.getBroadcast(ctx, 1001, new Intent(ctx, ReminderReceiver.class),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        am.cancel(pi);
        if (!enabled) return;

        Calendar cal = Calendar.getInstance();
        cal.set(Calendar.HOUR_OF_DAY, hour); cal.set(Calendar.MINUTE, minute); cal.set(Calendar.SECOND, 0);
        if (cal.getTimeInMillis() <= System.currentTimeMillis()) cal.add(Calendar.DAY_OF_YEAR, 1);
        am.setInexactRepeating(AlarmManager.RTC_WAKEUP, cal.getTimeInMillis(), AlarmManager.INTERVAL_DAY, pi);
    }

    public static final String[] BRAND_NAMES = {
            "Vivo / iQOO", "Samsung Galaxy", "OnePlus / Oppo / Realme", "Xiaomi / Redmi / POCO", "Pixel / Motorola"
    };

    public static String getBrandGuideText(int idx) {
        switch (idx) {
            case 0: return "Vivo / iQOO:\n1. Settings -> About phone -> Software information -> tap 'Build number' 7 times.\n2. Settings -> System -> Developer options -> ON.\n3. Turn ON 'USB debugging' & 'Wireless debugging'.\n4. Enable 'USB debugging (Security settings)' or 'Disable permission monitoring' if needed.";
            case 1: return "Samsung Galaxy:\n1. Settings -> About phone -> Software information -> tap 'Build number' 7 times.\n2. Scroll to bottom of Settings -> Developer options.\n3. Turn ON 'USB debugging' & 'Wireless debugging'.";
            case 2: return "OnePlus / Oppo / Realme:\n1. Settings -> About device -> Version -> tap 'Version number' 7 times.\n2. Settings -> System & update / Additional settings -> Developer options.\n3. Turn ON 'USB debugging', 'Wireless debugging', and 'Disable permission monitoring' if needed.";
            case 3: return "Xiaomi / Redmi / POCO:\n1. Settings -> About phone -> tap 'OS version' / 'MIUI version' 7 times.\n2. Settings -> Additional settings -> Developer options.\n3. Enable 'USB debugging', 'Wireless debugging', AND 'USB debugging (Security settings)'.";
            default: return "Google Pixel / Motorola:\n1. Settings -> About phone -> tap 'Build number' 7 times.\n2. Settings -> System -> Developer options.\n3. Enable 'USB debugging' & 'Wireless debugging'.";
        }
    }

    public static final class HelpEntry {
        public final String title, body;
        public final boolean danger;
        public HelpEntry(String title, String body, boolean danger) { this.title = title; this.body = body; this.danger = danger; }
    }

    private static final Map<String, HelpEntry> HELP = new HashMap<>();
    static {
        HELP.put("app_header", new HelpEntry("DroidAdbDoctor (Android)",
                "Open-source AOSP multi-user, ManagedProvisioning, and ADB diagnostic utility connecting over USB-C OTG cable, Wi-Fi TCP (:5555), or Local Check.", false));
        HELP.put("conn_mode", new HelpEntry("3 Connection Modes",
                "• USB-C OTG: Direct cable connection between two phones (no Wi-Fi or Mac needed).\n"
                + "• Wi-Fi TCP (IP:Port): Connects to :5555 or an already-trusted port.\n"
                + "• Android 11+ 6-digit pairing uses native SPAKE2 TLS, so use macOS DroidAdbDoctor or plug USB-C OTG once to enable :5555.\n"
                + "• This Phone (Local): Runs read-only checks directly on this phone.", false));
        HELP.put("usb_tcpip", new HelpEntry("Switch USB Phone to Wi-Fi :5555",
                "Sends 'tcpip:5555' over USB-C OTG so you can unplug and connect wirelessly. Remember to turn Developer Options OFF afterward for security.", false));
        HELP.put("safety_mode", new HelpEntry("Safety Modes",
                "• Read-Only Audit (Default): Blocks device edits and copies Terminal commands.\n• Guided Auto-Fix: Steps through each issue with confirmation.\n• Quick-Fix: Enables direct repair buttons (destructive actions still ask Red confirmation).", false));
        HELP.put("brand_guide", new HelpEntry("Per-Brand ADB Guide",
                "Exact Settings menu steps to unlock Developer options and USB/Wireless Debugging across major Android OEMs.", false));
        HELP.put("users_stuck", new HelpEntry("Stuck DISABLED Profile",
                "Android restricts managed profiles via mMaxAllowed=1. A half-created profile stuck with FLAG_DISABLED blocks new provisioning with 'result: 11'.", false));
        HELP.put("oem_clones", new HelpEntry("OEM Dual-App / Clone Users",
                "Secondary clone slots (User 999, User 95, XSpace) can consume user slots near max-users.", false));
        HELP.put("device_policy", new HelpEntry("DevicePolicyManager Status",
                "Checks whether a Device Owner or Profile Owner is registered.", false));
        HELP.put("mdm_packages", new HelpEntry("Provisioning & DPC Packages",
                "Checks ManagedProvisioning, Google CloudDPC, AOSP Test DPC, and Play Services on User 0.", false));
        HELP.put("compliance_settings", new HelpEntry("Setup, ADB, DNS & VPN",
                "Verifies setup completion flags, Developer Options/ADB status (turn OFF afterward), Private DNS, and active VPN tunnels.", false));
        HELP.put("remove_user", new HelpEntry("Remove Profile User (RED DANGER)",
                "WARNING: Runs 'pm remove-user <ID>'. Safe ONLY for unused DISABLED profiles. Removing an active profile erases all apps and files inside it. User 0 is blocked.", true));
        HELP.put("reset_dpc", new HelpEntry("Clear DPC App Cache (RED DANGER)",
                "WARNING: Runs 'pm clear' on the selected DPC app on User 0, resetting its local state.", true));
        HELP.put("logs_export", new HelpEntry("Redacted Logs & Share",
                "Filters provisioning log entries and masks email addresses and tokens before copying or sharing.", false));
        HELP.put("settings", new HelpEntry("Theme, Reminders & Performance",
                "Supports AMOLED True Black (#000000), custom scheduled audit reminders, and ADB timeout / log line limits.", false));
        HELP.put("about", new HelpEntry("About DroidAdbDoctor",
                "MIT open-source project by Amol Vasant Bharambe (@amolvbharambe) for authorized devices only.", false));
    }

    public static HelpEntry help(String key) {
        HelpEntry e = HELP.get(key);
        return e != null ? e : new HelpEntry("Help", "Plain-English guidance for this control.", false);
    }
}
