#!/usr/bin/env bash
# ==============================================================================
# DroidAdbDoctor CLI (dad.sh)
# Version: 1.0.2 | Build: 3
# Purpose: Open-source Mac Terminal tool for ADB pairing, connecting, and
#          diagnosing AOSP multi-user, ManagedProvisioning, OEM clone slots,
#          and device-policy readiness across Android brands.
# ==============================================================================

set -euo pipefail

APP_NAME="DroidAdbDoctor CLI"
VERSION_NAME="1.0.2"
BUILD_NUM="3"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

find_adb() {
    if command -v adb >/dev/null 2>&1; then
        command -v adb
    elif [ -x "/opt/homebrew/bin/adb" ]; then
        echo "/opt/homebrew/bin/adb"
    elif [ -x "$HOME/Library/Android/sdk/platform-tools/adb" ]; then
        echo "$HOME/Library/Android/sdk/platform-tools/adb"
    elif [ -x "/usr/local/bin/adb" ]; then
        echo "/usr/local/bin/adb"
    else
        echo ""
    fi
}

ADB_BIN="$(find_adb)"
TARGET_SERIAL="${ANDROID_SERIAL:-}"

if [ -t 1 ] && [ "${NO_COLOR:-0}" != "1" ]; then
    C_RST=$'\033[0m' C_BOLD=$'\033[1m' C_RED=$'\033[31m' C_GRN=$'\033[32m' C_YLW=$'\033[33m' C_BLU=$'\033[34m' C_CYN=$'\033[36m'
else
    C_RST="" C_BOLD="" C_RED="" C_GRN="" C_YLW="" C_BLU="" C_CYN=""
fi

ok()   { printf "%s[OK]%s   %s\n" "$C_GRN" "$C_RST" "$*"; }
warn() { printf "%s[WARN]%s %s\n" "$C_YLW" "$C_RST" "$*"; }
fail() { printf "%s[FAIL]%s %s\n" "$C_RED" "$C_RST" "$*"; }
info() { printf "%s[INFO]%s %s\n" "$C_CYN" "$C_RST" "$*"; }

print_header() {
    printf "\n%s====================================================================%s\n" "$C_BLU" "$C_RST"
    printf "%s  %s v%s (Build %s) — AOSP Multi-User & ADB Diagnostics%s\n" "$C_BOLD" "$APP_NAME" "$VERSION_NAME" "$BUILD_NUM" "$C_RST"
    printf "%s====================================================================%s\n" "$C_BLU" "$C_RST"
}

require_adb() {
    if [ -z "$ADB_BIN" ] || [ ! -x "$ADB_BIN" ]; then
        fail "adb not found. Install with: brew install --cask android-platform-tools"
        exit 1
    fi
}

adb_target() {
    require_adb
    if [ -n "$TARGET_SERIAL" ]; then
        "$ADB_BIN" -s "$TARGET_SERIAL" "$@"
    else
        "$ADB_BIN" "$@"
    fi
}

resolve_serial() {
    require_adb
    if [ -n "$TARGET_SERIAL" ]; then
        local state
        state="$("$ADB_BIN" -s "$TARGET_SERIAL" get-state 2>/dev/null || echo "offline")"
        if [ "$state" != "device" ]; then
            fail "Device '$TARGET_SERIAL' is not ready (state: $state)."
            exit 1
        fi
        return 0
    fi
    local lines
    lines="$("$ADB_BIN" devices 2>/dev/null | tr -d '\r' | awk 'NR>1 && $2=="device" {print $1}')"

    local serial_list=()
    local s
    while IFS= read -r s; do
        [ -n "$s" ] && serial_list+=("$s")
    done <<EOF
$lines
EOF

    local count="${#serial_list[@]}"
    if [ "$count" -eq 0 ]; then
        fail "No authorized Android device connected. Run '$0 devices' or '$0 connect <IP:PORT>'."
        exit 1
    elif [ "$count" -eq 1 ]; then
        TARGET_SERIAL="${serial_list[0]}"
    else
        warn "Multiple authorized devices connected ($count):"
        local i idx=1 model
        for i in "${!serial_list[@]}"; do
            s="${serial_list[$i]}"
            model="$("$ADB_BIN" -s "$s" shell getprop ro.product.model </dev/null 2>/dev/null | tr -d '\r' || true)"
            [ -z "$model" ] && model="Unknown"
            printf "  [%d] %s (%s)\n" "$idx" "$s" "$model"
            idx=$((idx + 1))
        done
        echo ""
        if [ -t 0 ]; then
            printf "Select target device [1-%d] (or press Enter to exit): " "$count"
            local pick=""
            read -r pick || true
            if printf "%s" "$pick" | grep -Eq '^[0-9]+$' && [ "$pick" -ge 1 ] && [ "$pick" -le "$count" ]; then
                TARGET_SERIAL="${serial_list[$((pick - 1))]}"
                ok "Selected target: $TARGET_SERIAL"
                return 0
            fi
        fi
        echo "Re-run with --serial <DEVICE_ID>, for example:"
        echo "  $0 --serial ${serial_list[0]} check"
        exit 1
    fi
}

cmd_devices() {
    require_adb
    print_header
    "$ADB_BIN" devices -l
    echo ""
    "$ADB_BIN" mdns services 2>/dev/null || true
}

cmd_pair() {
    require_adb
    local addr="${1:-}" code="${2:-}"
    if [ -z "$addr" ] || [ -z "$code" ]; then
        fail "Usage: $0 pair <IP:PAIR_PORT> <6_DIGIT_CODE> (e.g. 192.0.2.10:37123 482910)"
        exit 1
    fi
    "$ADB_BIN" pair "$addr" "$code"
    ok "Now check the main Wireless debugging screen for the new IP:PORT and run: $0 connect <IP:PORT>"
}

cmd_connect() {
    require_adb
    local addr="${1:-}"
    if [ -z "$addr" ]; then
        fail "Usage: $0 connect <IP:PORT> (e.g. 192.0.2.10:34745)"
        exit 1
    fi
    "$ADB_BIN" connect "$addr"
}

cmd_tcpip() {
    local port="${1:-5555}"
    resolve_serial
    "$ADB_BIN" -s "$TARGET_SERIAL" tcpip "$port"
    sleep 2
    local ip
    ip="$("$ADB_BIN" -s "$TARGET_SERIAL" shell "ip route 2>/dev/null | awk '/src /{for(i=1;i<=NF;i++) if(\$i==\"src\") print \$(i+1)}' | head -n 1" | tr -d '\r' || true)"
    if [ -n "$ip" ]; then
        "$ADB_BIN" connect "${ip}:${port}" || true
        ok "Switched to ${ip}:${port}"
    else
        ok "TCP :${port} enabled. Connect using: $0 connect <PHONE_IP>:${port}"
    fi
}

cmd_brand_guide() {
    local brand
    brand="$(printf "%s" "${1:-all}" | tr '[:upper:]' '[:lower:]')"
    case "$brand" in
        vivo|iqoo|samsung|oneplus|oppo|realme|xiaomi|redmi|poco|pixel|motorola|stock|all) ;;
        *) brand="all" ;;
    esac
    print_header
    if [ "$brand" = "vivo" ] || [ "$brand" = "iqoo" ] || [ "$brand" = "all" ]; then
        printf "%s[Vivo / iQOO]%s\n" "$C_BOLD" "$C_RST"
        echo "  1. Settings -> About phone -> Software information -> tap 'Build number' 7 times."
        echo "  2. Settings -> System -> Developer options -> turn ON 'USB debugging' & 'Wireless debugging'."
        echo "  3. Enable 'USB debugging (Security settings)' or 'Disable permission monitoring' if needed."
        echo ""
    fi
    if [ "$brand" = "samsung" ] || [ "$brand" = "all" ]; then
        printf "%s[Samsung Galaxy]%s\n" "$C_BOLD" "$C_RST"
        echo "  1. Settings -> About phone -> Software information -> tap 'Build number' 7 times."
        echo "  2. Settings -> Developer options -> turn ON 'USB debugging' & 'Wireless debugging'."
        echo ""
    fi
    if [ "$brand" = "oneplus" ] || [ "$brand" = "oppo" ] || [ "$brand" = "realme" ] || [ "$brand" = "all" ]; then
        printf "%s[OnePlus / Oppo / Realme]%s\n" "$C_BOLD" "$C_RST"
        echo "  1. Settings -> About device -> Version -> tap 'Version number' 7 times."
        echo "  2. Settings -> System & update / Additional settings -> Developer options -> USB & Wireless debugging."
        echo "  3. Enable 'Disable permission monitoring' if shell commands report permission errors."
        echo ""
    fi
    if [ "$brand" = "xiaomi" ] || [ "$brand" = "redmi" ] || [ "$brand" = "poco" ] || [ "$brand" = "all" ]; then
        printf "%s[Xiaomi / Redmi / POCO]%s\n" "$C_BOLD" "$C_RST"
        echo "  1. Settings -> About phone -> tap 'OS version' / 'MIUI version' 7 times."
        echo "  2. Additional settings -> Developer options -> USB debugging, Wireless debugging, and 'USB debugging (Security settings)'."
        echo ""
    fi
    if [ "$brand" = "pixel" ] || [ "$brand" = "motorola" ] || [ "$brand" = "stock" ] || [ "$brand" = "all" ]; then
        printf "%s[Google Pixel / Motorola / Stock Android]%s\n" "$C_BOLD" "$C_RST"
        echo "  1. Settings -> About phone -> tap 'Build number' 7 times."
        echo "  2. Settings -> System -> Developer options -> USB & Wireless debugging."
        echo ""
    fi
}

cmd_check() {
    resolve_serial
    print_header
    local mfr model rel sdk
    mfr="$(adb_target shell getprop ro.product.manufacturer | tr -d '\r')"
    model="$(adb_target shell getprop ro.product.model | tr -d '\r')"
    rel="$(adb_target shell getprop ro.build.version.release | tr -d '\r')"
    sdk="$(adb_target shell getprop ro.build.version.sdk | tr -d '\r')"
    info "Target: $mfr $model | Android $rel (SDK $sdk) | Serial: $TARGET_SERIAL"
    echo ""

    printf "%s[1/5] Android Users, Managed Profile Slots & OEM Clones%s\n" "$C_BOLD" "$C_RST"
    local users_raw max_users dump_user
    users_raw="$(adb_target shell pm list users 2>/dev/null | tr -d '\r' || true)"
    max_users="$(adb_target shell pm get-max-users 2>/dev/null | tr -d '\r' || echo "unknown")"
    dump_user="$(adb_target shell dumpsys user 2>/dev/null | tr -d '\r' || true)"
    printf "%s\n" "$users_raw" | sed 's/^/  /'
    echo "  $max_users"

    local managed_ids
    managed_ids="$(printf "%s\n" "$dump_user" | awk '
        /UserInfo\{/ {
            uid=""; is_m=0; is_d=0;
            pos=index($0, "UserInfo{");
            if (pos > 0) {
                rest=substr($0, pos + 9);
                cpos=index(rest, ":");
                if (cpos > 1) uid=substr(rest, 1, cpos - 1);
            }
        }
        /Type: android\.os\.usertype\.profile\.MANAGED/ { is_m=1 }
        /Flags:.*MANAGED_PROFILE/ { is_m=1 }
        /Flags:.*DISABLED/ { is_d=1 }
        /State:/ { if (is_m && uid ~ /^[0-9]+$/) print uid ":" (is_d ? "DISABLED" : "ACTIVE") }
    ')"
    if [ -n "$managed_ids" ]; then
        while IFS=: read -r uid ustate; do
            [ -z "$uid" ] && continue
            if [ "$ustate" = "DISABLED" ]; then
                fail "Stuck DISABLED Managed Profile User $uid detected (occupies 1-profile slot; causes result: 11)."
                echo "       Fix: $0 --serial $TARGET_SERIAL remove-stuck $uid"
            else
                ok "Active Managed Profile User $uid found."
            fi
        done <<< "$managed_ids"
    else
        ok "No existing Managed Profile occupying slot."
    fi

    local clone_ids
    clone_ids="$(printf "%s\n" "$users_raw" | grep -E "UserInfo\{(999|95|150):" || true)"
    [ -n "$clone_ids" ] && warn "OEM Dual-App / Clone user slot detected:\n$clone_ids"
    echo ""

    printf "%s[2/5] DevicePolicyManager Status%s\n" "$C_BOLD" "$C_RST"
    local dump_dpm
    dump_dpm="$(adb_target shell dumpsys device_policy 2>/dev/null | tr -d '\r' | head -n 120 || true)"
    if printf "%s\n" "$dump_dpm" | grep -qE "Device Owner:|Device Owner Type: [0-9]"; then
        warn "Device Owner active (blocks adding a separate Managed Profile)."
    else
        ok "No Device Owner blocking profile provisioning."
    fi
    if printf "%s\n" "$dump_dpm" | grep -q "Profile Owner"; then
        warn "Profile Owner registered:"
        printf "%s\n" "$dump_dpm" | awk '/Profile Owner/{f=1} f{print "  "$0; if(++n>4) exit}'
    else
        ok "No Profile Owner registered."
    fi
    echo ""

    printf "%s[3/5] Provisioning & DPC Packages (User 0)%s\n" "$C_BOLD" "$C_RST"
    local all_u0 dis_u0
    all_u0="$(adb_target shell pm list packages --user 0 2>/dev/null | tr -d '\r' || true)"
    dis_u0="$(adb_target shell pm list packages -d --user 0 2>/dev/null | tr -d '\r' || true)"
    for pkg in com.android.managedprovisioning com.google.android.apps.work.clouddpc com.afwsamples.testdpc com.google.android.gms; do
        if printf "%s\n" "$all_u0" | grep -qx "package:${pkg}"; then
            if printf "%s\n" "$dis_u0" | grep -qx "package:${pkg}"; then
                fail "$pkg is installed but DISABLED! Run: $0 restore-pkg $pkg"
            else
                ok "$pkg enabled."
            fi
        elif [ "$pkg" = "com.android.managedprovisioning" ]; then
            fail "$pkg missing for User 0! Run: $0 restore-pkg $pkg"
        fi
    done
    echo ""

    printf "%s[4/5] Setup Flags, ADB, Private DNS & VPN%s\n" "$C_BOLD" "$C_RST"
    local dp us adb_on dns_mode dns_host vpn
    dp="$(adb_target shell settings get global device_provisioned 2>/dev/null | tr -d '\r' || echo "null")"
    us="$(adb_target shell settings get secure user_setup_complete 2>/dev/null | tr -d '\r' || echo "null")"
    adb_on="$(adb_target shell settings get global adb_enabled 2>/dev/null | tr -d '\r' || echo "0")"
    dns_mode="$(adb_target shell settings get global private_dns_mode 2>/dev/null | tr -d '\r' || echo "null")"
    dns_host="$(adb_target shell settings get global private_dns_specifier 2>/dev/null | tr -d '\r' || echo "null")"
    vpn="$(adb_target shell "ip link show 2>/dev/null | grep -E 'tun[0-9]|ppp[0-9]'" | tr -d '\r' || true)"
    [ "$dp" = "1" ] && [ "$us" = "1" ] && ok "Setup flags complete." || fail "Setup flags incomplete (device_provisioned=$dp, user_setup_complete=$us)."
    [ "$adb_on" = "1" ] && warn "USB/Wireless ADB is ON (turn Developer Options OFF once finished for security)."
    [ "$dns_mode" = "hostname" ] && warn "Custom Private DNS active: $dns_host"
    [ -n "$vpn" ] && warn "Active VPN tunnel detected: $vpn"
    echo ""

    printf "%s[5/5] Recent Provisioning Logcat Hits (Redacted)%s\n" "$C_BOLD" "$C_RST"
    local hits
    hits="$(adb_target shell "logcat -d -t 2500 2>/dev/null | grep -iE 'ProvisioningException|DPM_PRECONDITION|CreateManagedProfile|VoltronMP|RollbackWorker|ServiceSpecificException|canAddMoreUsers' | grep -vE '[VDIWEFA][/ ]+adbd' | tail -n 15" | tr -d '\r' || true)"
    if [ -n "$hits" ]; then
        fail "Provisioning errors detected:"
        printf "%s\n" "$hits" | sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[REDACTED_EMAIL]/g; s/RefreshToken=[^, }]+/RefreshToken=[REDACTED]/g; s/^/  /'
    else
        ok "No recent ProvisioningException errors in buffer."
    fi
}

cmd_logs() {
    local lines="${1:-2500}"
    resolve_serial
    print_header
    adb_target shell "logcat -d -t $lines 2>/dev/null | grep -iE 'Provisioning|VoltronMP|clouddpc|DevicePolicy|UserManager|ManagedProvisioning|CreateManagedProfile|RollbackWorker' | grep -vE '[VDIWEFA][/ ]+adbd' | tail -n 80" | tr -d '\r' | sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[REDACTED_EMAIL]/g; s/RefreshToken=[^, }]+/RefreshToken=[REDACTED]/g' || true
}

cmd_remove_stuck() {
    local uid="${1:-}"
    resolve_serial
    if [ -z "$uid" ] || ! printf "%s" "$uid" | grep -Eq '^[0-9]+$' || [ "$uid" = "0" ]; then
        fail "Provide a non-zero numeric User ID: $0 remove-stuck <USER_ID>"
        exit 1
    fi
    local ublock
    ublock="$(adb_target shell dumpsys user 2>/dev/null | tr -d '\r' | awk -v id="$uid" '
        $0 ~ ("UserInfo\\{" id ":") { f=1; print; next }
        f && (/UserInfo\{/ || /Device properties:/) { exit }
        f { print; if (/Ignore errors preparing storage:/) exit }
    ')"
    [ -z "$ublock" ] && { fail "User $uid not found."; exit 1; }
    printf "%s\n" "$ublock" | grep -E "UserInfo\{|Type:|Flags:|State:"
    if ! printf "%s" "$ublock" | grep -q "MANAGED" || ! printf "%s" "$ublock" | grep -q "DISABLED"; then
        printf "%sWARNING:%s User %s is NOT a stuck DISABLED Managed Profile. Type 'CONFIRM REMOVE %s' to proceed: " "$C_RED" "$C_RST" "$uid" "$uid"
        read -r ans
        [ "$ans" = "CONFIRM REMOVE $uid" ] || { warn "Cancelled."; exit 0; }
    else
        printf "Remove stuck DISABLED User %s? [y/N]: " "$uid"
        read -r ans
        case "$ans" in y|Y|yes|YES) ;; *) warn "Cancelled."; exit 0 ;; esac
    fi
    adb_target shell pm remove-user "$uid"
    adb_target shell pm list users
}

cmd_reset_dpc() {
    local pkg="${1:-com.google.android.apps.work.clouddpc}"
    resolve_serial
    printf "Clear app cache/state for '%s'? [y/N]: " "$pkg"
    read -r ans
    case "$ans" in y|Y|yes|YES) adb_target shell pm clear "$pkg" ;; *) warn "Cancelled." ;; esac
}

cmd_restore_pkg() {
    local pkg="${1:-com.android.managedprovisioning}"
    resolve_serial
    adb_target shell pm enable --user 0 "$pkg" 2>/dev/null || true
    adb_target shell cmd package install-existing --user 0 "$pkg" 2>/dev/null || true
    ok "Completed restore check for $pkg."
}

cmd_export() {
    resolve_serial
    local model ts out_file
    model="$(adb_target shell getprop ro.product.model | tr -d '\r' | tr ' /' '__')"
    ts="$(date +%Y%m%d_%H%M%S)"
    out_file="${1:-${SCRIPT_DIR}/DroidAdbDoctor_Report_${model}_${ts}.txt}"
    {
        NO_COLOR=1 "$0" --serial "$TARGET_SERIAL" check
        echo "=== REDACTED LOGS ==="
        NO_COLOR=1 "$0" --serial "$TARGET_SERIAL" logs 2500
    } | sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[REDACTED_EMAIL]/g; s/RefreshToken=[^, }]+/RefreshToken=[REDACTED]/g; s/AadUserId=[^, }]+/AadUserId=[REDACTED]/g' > "$out_file"
    ok "Saved redacted report: $out_file"
}

cmd_help() {
    print_header
    cat <<EOF
Commands:
  ./dad.sh devices | pair <IP:PORT> <CODE> | connect <IP:PORT> | tcpip [5555]
  ./dad.sh guide [vivo|samsung|oneplus|xiaomi|pixel|all]
  ./dad.sh check | logs [lines] | remove-stuck <UID> | reset-dpc [pkg] | restore-pkg <pkg> | export
EOF
}

CLI_ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --serial|-s)
            if [ $# -lt 2 ] || [ -z "${2:-}" ]; then
                fail "Missing value after $1"
                exit 1
            fi
            TARGET_SERIAL="$2"
            shift 2
            ;;
        --serial=*)
            TARGET_SERIAL="${1#--serial=}"
            if [ -z "$TARGET_SERIAL" ]; then
                fail "Missing value after --serial="
                exit 1
            fi
            shift
            ;;
        *)
            CLI_ARGS+=("$1")
            shift
            ;;
    esac
done
if [ "${#CLI_ARGS[@]}" -gt 0 ]; then
    set -- "${CLI_ARGS[@]}"
else
    set --
fi

SUBCMD="${1:-help}"; shift || true
case "$SUBCMD" in
    devices) cmd_devices "$@" ;;
    pair) cmd_pair "$@" ;;
    connect) cmd_connect "$@" ;;
    tcpip) cmd_tcpip "$@" ;;
    guide) cmd_brand_guide "$@" ;;
    check|doctor) cmd_check "$@" ;;
    logs) cmd_logs "$@" ;;
    remove-stuck) cmd_remove_stuck "$@" ;;
    reset-dpc) cmd_reset_dpc "$@" ;;
    restore-pkg) cmd_restore_pkg "$@" ;;
    export) cmd_export "$@" ;;
    version|-v|--version) echo "$APP_NAME v$VERSION_NAME (Build $BUILD_NUM)" ;;
    help|-h|--help|*) cmd_help ;;
esac
