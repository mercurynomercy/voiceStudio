import SwiftUI

struct IconRail: View {
    @Environment(AppState.self) private var app
    @State private var showPerf = false

    var body: some View {
        VStack(spacing: 6) {
            // 红绿灯按钮的位置
            Spacer().frame(height: 34)
            Logo().padding(.bottom, 10)

            ForEach(NavTab.allCases) { t in
                RailButton(icon: t.icon, active: app.tab == t && t != .takes,
                           help: "\(t.title)  ⌘\(t.rawValue)") { app.select(tab: t) }
            }

            Spacer()

            RailButton(icon: "gauge.with.dots.needle.33percent", active: false, help: perfText) { showPerf.toggle() }
                .popover(isPresented: $showPerf, arrowEdge: .trailing) {
                    Text(perfText).font(Theme.mono(12)).padding(12)
                }
            ZStack(alignment: .bottom) {
                RailButton(icon: "cpu", active: app.tab == .backend, help: String(localized: "后端：\(app.backend.status.label)")) { app.tab = .backend }
                Capsule().fill(statusColor).frame(width: 16, height: 3).offset(y: -3)
            }
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: Theme.iconSize))
                    .foregroundStyle(Theme.text2)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .help("设置  ⌘,")
            .padding(.bottom, 12)
        }
        .frame(width: Theme.railWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.railBG)
    }

    private var perfText: String {
        if let rtf = app.backend.lastRTF, let e = app.backend.lastElapsed {
            return String(format: L("最近一次生成\nRTF %.2f · 耗时 %.1f 秒"), rtf, e)
        }
        return L("还没有生成记录")
    }

    private var statusColor: Color {
        switch app.backend.status {
        case .ready: Theme.success
        case .starting: Theme.warning
        case .error: Theme.error
        case .notInstalled, .stopped: Theme.text3
        }
    }
}

struct RailButton: View {
    let icon: String
    let active: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: Theme.iconSize))
                .foregroundStyle(active ? Theme.accent : Theme.text2)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(active ? Theme.card : hovering ? Theme.hover : .clear)
                    .shadow(color: .black.opacity(active ? 0.06 : 0), radius: 2, y: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// 彩色波形 Logo
struct Logo: View {
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array([0.35, 0.7, 1.0, 0.6, 0.85, 0.45].enumerated()), id: \.offset) { i, h in
                Capsule()
                    .fill(LinearGradient(colors: [Color(hex: 0x3B6EF5), Color(hex: 0x8B5CF6), Color(hex: 0xEA7A0C)],
                                         startPoint: .bottom, endPoint: .top))
                    .frame(width: 3, height: 22 * h)
            }
        }
        .frame(width: 36, height: 36)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cardBorder))
    }
}
