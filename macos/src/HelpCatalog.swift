import Foundation

enum SafetyTier {
    case safeInfo
    case caution
    case destructive
}

struct HelpInfoContent {
    let title: String
    let summary: String
    var details: [String] = []
    var safetyNote: String? = nil
    var dangerAlert: String? = nil
    var tier: SafetyTier = .safeInfo
}

enum HelpCatalog {
    static let map: [String: HelpInfoContent] = [
        "app_header": HelpInfoContent(
            title: "DroidAdbDoctor (macOS)",
            summary: "Open-source AOSP multi-user, ManagedProvisioning, and ADB diagnostic utility for Android phones.",
            details: [
                "Inspects users, DevicePolicyManager state, OEM clone slots, provisioning packages, DNS/VPN/ADB settings, and filtered Logcat.",
                "Defaults to Read-Only Audit Mode so nothing is modified unless you explicitly switch modes and confirm."
            ]
        ),
        "safety_mode": HelpInfoContent(
            title: "Safety Mode Switcher",
            summary: "Controls whether repairs can run from the UI or only generate copy-paste Terminal commands.",
            details: [
                "Read-Only Audit (Default): Blocks changes and copies exact Terminal commands.",
                "Guided Auto-Fix: Steps through each issue one by one with confirmation.",
                "Quick-Fix: Enables repair buttons directly on finding cards."
            ],
            safetyNote: "Removing any user or clearing app data always requires an extra confirmation dialog.",
            tier: .caution
        ),
        "devices_panel": HelpInfoContent(
            title: "Connected & mDNS Devices",
            summary: "Shows USB-attached phones, TCP Wi-Fi devices, and Android 11+ mDNS Wireless Debugging targets.",
            details: [
                "If a device says 'unauthorized', unlock the phone screen and tap 'Allow USB debugging'."
            ]
        ),
        "wireless_pair": HelpInfoContent(
            title: "Wireless Debugging 6-Digit Pairing",
            summary: "Pairs Android 11+ phones over Wi-Fi without needing a USB cable.",
            details: [
                "On the phone: Developer options -> Wireless debugging -> Pair device with pairing code.",
                "After pairing succeeds, enter the MAIN Wireless debugging IP:Port in Connect below."
            ]
        ),
        "wireless_connect": HelpInfoContent(
            title: "Connect ADB over Wi-Fi (IP:Port)",
            summary: "Connects to an already-paired Wireless Debugging port or TCP :5555.",
            details: [
                "Use the port shown on the main Wireless debugging page (different from the pairing popup port)."
            ]
        ),
        "usb_tcpip": HelpInfoContent(
            title: "Switch USB Phone to Wi-Fi (:5555)",
            summary: "Switches a USB-plugged phone to TCP port 5555 until reboot so you can unplug the cable.",
            details: [
                "Remember to turn Developer Options / ADB OFF when finished so port 5555 is closed."
            ],
            tier: .caution
        ),
        "brand_guide": HelpInfoContent(
            title: "Per-Brand Developer & ADB Guide",
            summary: "Step-by-step Settings paths to unlock Developer options and debugging across major Android brands.",
            details: [
                "Covers Vivo, Samsung, OnePlus/Oppo/Realme, Xiaomi/Redmi/POCO, and Pixel/Motorola."
            ]
        ),
        "run_check": HelpInfoContent(
            title: "Run AOSP Diagnostic Check",
            summary: "Runs a 100% read-only audit of Users, DevicePolicyManager, OEM Clones, Packages, Settings, and Logcat.",
            details: [
                "Safe to run on any authorized Android device without altering data."
            ]
        ),
        "users_stuck": HelpInfoContent(
            title: "Users & Stuck DISABLED Profiles",
            summary: "Checks 'pm list users' and 'dumpsys user' for incomplete managed/secondary profiles.",
            details: [
                "Android restricts managed profiles via mMaxAllowed=1. A half-created profile stuck with FLAG_DISABLED blocks new provisioning with 'result: 11'."
            ]
        ),
        "oem_clones": HelpInfoContent(
            title: "OEM Dual-App / Clone / XSpace Check",
            summary: "Detects secondary app-clone user slots (User 999, User 95, XSpace) that may approach max-user limits.",
            details: [
                "Do not delete an active OEM clone user if apps inside it are still used."
            ],
            tier: .caution
        ),
        "device_policy": HelpInfoContent(
            title: "DevicePolicyManager Status",
            summary: "Inspects 'dumpsys device_policy' for active Device Owner or Profile Owner registrations.",
            details: [
                "An active Device Owner prevents adding a separate managed profile."
            ]
        ),
        "mdm_packages": HelpInfoContent(
            title: "Provisioning & DPC Packages",
            summary: "Verifies 'com.android.managedprovisioning', Google CloudDPC, Test DPC, and Play Services on User 0.",
            details: [
                "If ManagedProvisioning was disabled, profile creation fails immediately."
            ]
        ),
        "compliance_settings": HelpInfoContent(
            title: "Setup Flags, ADB, DNS & VPN",
            summary: "Checks 'device_provisioned', 'user_setup_complete', ADB flags, custom Private DNS, and VPN tunnels.",
            details: [
                "Turn Developer options and ADB OFF after diagnostics are complete for device security."
            ]
        ),
        "remove_user": HelpInfoContent(
            title: "Remove Stuck Profile User",
            summary: "Runs 'pm remove-user <ID>' to clear an incomplete DISABLED profile user.",
            details: [
                "User 0 (primary owner) is permanently blocked from removal."
            ],
            dangerAlert: "DESTRUCTIVE ACTION: Removing any active user or clone permanently deletes all apps and data inside that user.",
            tier: .destructive
        ),
        "reset_dpc": HelpInfoContent(
            title: "Clear DPC App Cache (pm clear)",
            summary: "Clears cached state on a DPC app (e.g. CloudDPC or Test DPC) on User 0.",
            details: [
                "Resets local app data for that package only."
            ],
            dangerAlert: "Clearing app data resets local configuration inside that DPC package.",
            tier: .destructive
        ),
        "restore_pkg": HelpInfoContent(
            title: "Re-Enable Disabled System Package",
            summary: "Runs 'pm enable --user 0 <package>' to restore a disabled provisioning package.",
            details: [
                "Non-destructive; restores system component availability."
            ],
            tier: .caution
        ),
        "logs_export": HelpInfoContent(
            title: "Filtered Logcat & Redacted Export",
            summary: "Filters provisioning log entries and masks email addresses and token-like fields before export.",
            details: [
                "Always review exported text before sharing externally."
            ]
        ),
        "settings_theme": HelpInfoContent(
            title: "Theme & AMOLED True Black",
            summary: "Switches between AMOLED True Black (#000000), Dark, Light, and System appearance.",
            details: [
                "AMOLED Black uses pure #000000 backgrounds with subtle card borders."
            ]
        ),
        "settings_notifications": HelpInfoContent(
            title: "Scheduled Audit Reminders",
            summary: "Schedules a local macOS notification at your chosen custom time (Daily or Weekly).",
            details: [
                "Uses macOS Notification Center with an AppleScript fallback."
            ]
        ),
        "settings_performance": HelpInfoContent(
            title: "ADB Performance & Limits",
            summary: "Adjusts ADB command timeout and maximum Logcat lines scanned.",
            details: [
                "Increase timeout on slower Wi-Fi networks."
            ]
        ),
        "about_section": HelpInfoContent(
            title: "About DroidAdbDoctor",
            summary: "Shows live bundle version, changelog, MIT license summary, and developer attribution.",
            details: [
                "Open-source project by Amol Vasant Bharambe (@amolvbharambe) — use only on authorized devices."
            ]
        )
    ]

    static func info(for key: String) -> HelpInfoContent {
        map[key] ?? HelpInfoContent(title: "Help", summary: "Plain-English guidance for this control.")
    }
}
