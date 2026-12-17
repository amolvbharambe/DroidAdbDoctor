import SwiftUI

struct ThemeColors {
    let themeMode: AppThemeMode

    var isAmoled: Bool { themeMode == .amoledDark }

    var canvasBackground: Color {
        isAmoled ? .black : Color(nsColor: .windowBackgroundColor)
    }

    var cardBackground: Color {
        isAmoled ? Color(red: 0.05, green: 0.05, blue: 0.07) : Color(nsColor: .controlBackgroundColor)
    }

    var elevatedBorder: Color {
        isAmoled ? Color.white.opacity(0.14) : Color.primary.opacity(0.10)
    }

    var preferredScheme: ColorScheme? {
        switch themeMode {
        case .system: return nil
        case .light: return .light
        case .dark, .amoledDark: return .dark
        }
    }
}

struct HelpPopoverButton: View {
    let info: HelpInfoContent
    var iconSize: CGFloat = 13
    @State private var isPresented = false

    init(_ key: String, iconSize: CGFloat = 13) {
        self.info = HelpCatalog.info(for: key)
        self.iconSize = iconSize
    }

    private var iconColor: Color {
        if info.dangerAlert != nil || info.tier == .destructive { return .red }
        switch info.tier {
        case .destructive: return .red
        case .caution: return .orange
        case .safeInfo: return .secondary
        }
    }

    private var iconName: String {
        (info.dangerAlert != nil || info.tier == .destructive) ? "questionmark.circle.fill" : "questionmark.circle"
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: iconName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(iconColor)
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .help("Help: \(info.title)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: info.tier == .destructive ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .foregroundStyle(info.tier == .destructive ? .red : .accentColor)
                    Text(info.title).font(.headline)
                }

                if let danger = info.dangerAlert, !danger.isEmpty {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
                        Text(danger)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .background(Color.red.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Text(info.summary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)

                if !info.details.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(info.details, id: \.self) { line in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•").foregroundStyle(.secondary)
                                Text(line).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                if let note = info.safetyNote, !note.isEmpty {
                    Text(note).font(.caption.weight(.medium)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(width: 340)
        }
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    let helpKey: String
    let theme: ThemeColors
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.blue)
                Text(title).font(.headline)
                HelpPopoverButton(helpKey)
                Spacer()
            }
            content
        }
        .padding(14)
        .background(theme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.elevatedBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
