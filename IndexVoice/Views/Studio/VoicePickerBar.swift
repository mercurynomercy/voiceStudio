import SwiftUI

struct VoicePickerBar: View {
    @Environment(AppState.self) private var app
    @State private var hovering = false

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 10) {
            Button { app.showVoiceSwitcher.toggle() } label: {
                HStack(spacing: 8) {
                    AvatarView(voice: app.selectedVoice, size: 28)
                    Text("角色 ·").foregroundStyle(Theme.text2)
                    Text(app.selectedVoice?.displayName ?? L("选择角色")).fontWeight(.semibold).foregroundStyle(Theme.text)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text2)
                }
                .font(.system(size: 14))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(hovering ? Theme.hover : .clear))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("切换角色  ⌘K")
            .popover(isPresented: $app.showVoiceSwitcher, arrowEdge: .bottom) { VoiceSwitcherPopover() }

            if app.jobs.currentSynth != nil, app.jobs.currentSynth?.voice.name != app.selectedVoiceName {
                Text("当前任务继续使用原角色「\(app.jobs.currentSynth?.voice.name ?? "")」")
                    .font(Theme.caption).foregroundStyle(Theme.warning)
            }
            Spacer()
            Button { app.showInspector.toggle() } label: { Label("音色样本", systemImage: "waveform") }
                .buttonStyle(.ghost(active: app.showInspector))
                .help("展开 / 收起右侧面板  ⌘⌥\\")
        }
    }
}

/// 头像网格 + 搜索；键盘上下左右选择，回车确认
struct VoiceSwitcherPopover: View {
    @Environment(AppState.self) private var app
    @State private var q = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    private var list: [Voice] {
        let all = app.library.sortedVoices
        guard !q.isEmpty else { return all }
        return all.filter { $0.displayName.localizedCaseInsensitiveContains(q) || $0.meta.tags.contains { $0.localizedCaseInsensitiveContains(q) } }
    }
    private let columns = 4

    var body: some View {
        VStack(spacing: 10) {
            SearchField(text: $q, placeholder: L("搜索角色（↑↓←→ 选择，回车确认）"), focused: $focused)
                .onChange(of: q) { index = 0 }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 8), count: columns), spacing: 10) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, v in
                        VStack(spacing: 4) {
                            AvatarView(voice: v, size: 44)
                            Text(v.displayName).font(.system(size: 11)).lineLimit(1)
                        }
                        .frame(width: 72, height: 72)
                        .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(i == index ? Theme.selectedBG : .clear))
                        .overlay(RoundedRectangle(cornerRadius: Theme.rSmall).strokeBorder(v.name == app.selectedVoiceName ? Theme.accent : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture { choose(v) }
                    }
                }
            }
            .frame(height: 260)
        }
        .padding(12)
        .frame(width: 352)
        .onAppear { focused = true; index = list.firstIndex { $0.name == app.selectedVoiceName } ?? 0 }
        .onKeyPress(.downArrow) { move(columns) }
        .onKeyPress(.upArrow) { move(-columns) }
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .onKeyPress(.return) {
            if list.indices.contains(index) { choose(list[index]) }
            return .handled
        }
    }

    private func move(_ d: Int) -> KeyPress.Result {
        guard !list.isEmpty else { return .ignored }
        index = max(0, min(list.count - 1, index + d))
        return .handled
    }

    private func choose(_ v: Voice) {
        app.selectedVoiceName = v.name
        app.showVoiceSwitcher = false
    }
}
