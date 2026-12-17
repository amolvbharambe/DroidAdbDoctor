# Security Policy

## Reporting a Vulnerability

If you discover a security or privacy issue in **DroidAdbDoctor**, please report it privately rather than opening a public issue:

- **Maintainer:** Amol Vasant Bharambe (`@amolvbharambe`)
- **Contact:** Use GitHub Private Vulnerability Reporting on `https://github.com/amolvbharambe/DroidAdbDoctor/security/advisories/new`

## Security & Privacy Design Notes
- All ADB diagnostics run strictly locally over USB cable, USB-C OTG, or local Wi-Fi—nothing is uploaded to external servers.
- Diagnostic log extractors mask email addresses and token-like fields before export.
- Remember to turn **Developer options** and **Wireless / USB debugging** **OFF** on Android devices when troubleshooting is complete.
