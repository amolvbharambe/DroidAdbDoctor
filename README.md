# DroidAdbDoctor

**DroidAdbDoctor** is an open-source **CLI + macOS + Android USB-C OTG / TCP ADB** diagnostic toolkit for inspecting Android multi-user tables, stuck `DISABLED` secondary/managed profile slots, OEM app-clone users, `ManagedProvisioning` health, DNS/VPN/Developer Options hygiene, and redacted provisioning logs across Vivo, Samsung, OnePlus, Oppo, Realme, Xiaomi, Motorola, and Pixel devices.

## Components
1. **Zero-Token Mac CLI (`dad.sh`, `v1.0.0 Build 1`):** Fast single-line Terminal diagnostics, pairing (`adb pair`), USB-to-Wi-Fi `:5555`, per-brand ADB enable guides, redacted report export, and confirmation-guarded cleanup.
2. **macOS Universal App (`macos/`, `v1.0.0 Build 1`):** Native Swift/AppKit GUI supporting USB, mDNS discovery, Android 11+ 6-digit Wireless Pairing, Guided Auto-Fix Wizard, Read-Only Audit mode, AMOLED True Black theme, scheduled reminders, and `?` help popovers on every control.
3. **Android Helper APK (`android/`, `v1.0.0 Build 1`):** Pure Android SDK Java app (`minSdk 26`) supporting **USB-C OTG** direct phone-to-phone ADB (`UsbManager`), **Wi-Fi TCP (`IP:Port` / `:5555`)**, and **This Phone Only (Local Read-Only Check)**. *(Note: Android 11+ 6-digit SPAKE2 wireless pairing requires macOS `DroidAdbDoctor` or plugging via USB-C OTG once to enable `:5555`.)*

## Quick Build (macOS & Android SDK)
All compiled artifacts (`.app`, `.dmg`, `.apk`, `debug.keystore`) are written outside the git tree under `../_local_builds/DroidAdbDoctor/` so the source tree remains clean:

```bash
./macos/build.sh
./android/build.sh
```

## Disclaimer & Safety
Read [DISCLAIMER.md](./DISCLAIMER.md), [SECURITY.md](./SECURITY.md), and [LICENSE](./LICENSE). Use strictly on devices you own or are authorized to service, and turn Developer Options / ADB **OFF** when finished.
