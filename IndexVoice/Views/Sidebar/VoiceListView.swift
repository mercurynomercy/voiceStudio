import SwiftUI
import UniformTypeIdentifiers

struct VoiceListView: View {
    @Environment(AppState.self) private var app
    @State private var mode = 0
    @State private var query = ""
    @State private var dropTargeted = false
    @State private var confirmDelete: Voice?
    @FocusState private var searchFocused: Bool

    private var list: [Voice] {
        let base = mode == 0 ? app.library.sortedVoices : app.recentVoices
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { v in
            v.displayName.lowercased().contains(q) || v.name.lowercased().contains(q) || v.meta.tags.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "person.wave.2").foregroundStyle(Theme.text2)
                Text("角色").font(Theme.title).foregroundStyle(Theme.text)
                Spacer()
                IconButton(icon: "sidebar.left", help: L("收起角色列表  ⌘\\")) { app.showSidebar = false }
            }
            .padding(.horizontal, 14).frame(height: 56)

            VStack(spacing: 10) {
                PillSegmented(items: [(0, L("已保存")), (1, L("最近使用"))], selection: $mode)
                SearchField(text: $query, placeholder: L("搜索名字或标签"), focused: $searchFocused)
            }
            .padding(.horizontal, 12).padding(.bottom, 8)

            if app.library.rootURL == nil {
                emptyHint(L("尚未设置角色库目录"))
            } else if list.isEmpty {
                emptyHint(query.isEmpty ? (mode == 0 ? L("还没有角色") : L("还没有最近使用的角色")) : L("没有匹配的角色"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(list) { v in
                            VoiceRow(voice: v, selected: app.selectedVoiceName == v.name)
                                .onTapGesture { app.selectedVoiceName = v.name; app.tab = .studio }
                                .contextMenu { menu(v) }
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                }
            }

            Spacer(minLength: 0)
            Rectangle().fill(Theme.divider).frame(height: 1)
            Button { app.importPrefill = ImportPrefill() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("导入角色")
                    Spacer()
                    Text("⌘I").font(Theme.mono(11)).foregroundStyle(Theme.text3)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.accentLight))
            }
            .buttonStyle(.plain)
            .padding(12)
        }
        .background(Theme.panelBG)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: Theme.rMedium)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Theme.accentLight.opacity(0.6))
                    .overlay(Text("松开以导入角色").foregroundStyle(Theme.accent).font(.system(size: 13, weight: .medium)))
                    .padding(6)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            DropUtil.urls(from: providers) { urls in handleDrop(urls) }
        }
        .onChange(of: app.focusSearch) { _, v in if v { searchFocused = true; app.focusSearch = false } }
        .alert("删除角色？", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { v in
            Button("移到废纸篓", role: .destructive) {
                do {
                    try app.library.trash(v)
                    if app.selectedVoiceName == v.name { app.selectedVoiceName = app.library.sortedVoices.first?.name }
                } catch { app.notify(.error, L("删除失败"), error.localizedDescription) }
            }
            Button("取消", role: .cancel) {}
        } message: { v in Text("「\(v.displayName)」的文件夹（含参考音频和情绪样本）将移到废纸篓。") }
    }

    private func emptyHint(_ s: String) -> some View {
        VStack(spacing: 8) {
            Spacer().frame(height: 40)
            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 28)).foregroundStyle(Theme.text3)
            Text(s).font(Theme.body).foregroundStyle(Theme.text3)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func menu(_ v: Voice) -> some View {
        Button("试听参考") { app.player.toggle(v.refURL) }.disabled(!v.hasRef)
        Button("编辑…") { app.editVoice = v }
        Button("重新生成情绪样本") { app.generateSamples(for: v) }.disabled(!v.hasRef)
        Button(v.meta.favorite ? L("取消收藏") : L("收藏")) { app.library.toggleFavorite(v) }
        Button("在 Finder 中显示") { app.reveal(v.url) }
        Divider()
        Button("删除…", role: .destructive) { confirmDelete = v }
    }

    /// 拖入：单个 wav/文件夹 → 导入向导预填；含多个角色子文件夹的目录 → 批量导入
    private func handleDrop(_ urls: [URL]) {
        guard let u = urls.first else { return }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
        if isDir.boolValue {
            let subs = BatchImportSheet.candidates(in: u)
            if subs.count > 1 {
                app.batchImportDir = u
            } else {
                app.importPrefill = BatchImportSheet.prefill(from: subs.first?.dir ?? u)
            }
        } else if Panels.audioTypes.contains(u.pathExtension.lowercased()) {
            let txt = u.deletingPathExtension().appendingPathExtension("txt")
            app.importPrefill = ImportPrefill(audio: u, text: (try? String(contentsOf: txt, encoding: .utf8)) ?? "",
                                              name: u.deletingPathExtension().lastPathComponent)
        }
    }
}

struct VoiceRow: View {
    @Environment(AppState.self) private var app
    let voice: Voice
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(voice: voice, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(voice.displayName)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(voice.hasRef ? Theme.text : Theme.text3)
                        .lineLimit(1)
                    statusIcon
                    if voice.meta.favorite {
                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Color(hex: 0xE0A800))
                    }
                }
                if !voice.hasRef {
                    Text("缺少参考音频").font(Theme.caption).foregroundStyle(Theme.warning)
                } else if !voice.meta.tags.isEmpty {
                    Text(voice.meta.tags.joined(separator: " · ")).font(Theme.caption).foregroundStyle(Theme.text3).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let (d, t) = app.jobs.sampleProgress(voice: voice.name) {
                ProgressRing(done: d, total: t).help("情绪样本 \(d)/\(t)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: Theme.rSmall)
                .fill(selected ? Theme.selectedBG : hovering ? Theme.hover : .clear)
        )
        .overlay(alignment: .leading) {
            if selected { RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3).padding(.vertical, 10) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var statusIcon: some View {
        switch app.library.cacheStates[voice.name] {
        case .ready:
            Image(systemName: "touchid").font(.system(size: 11)).foregroundStyle(Theme.accent).help("音色已缓存")
        case .building:
            ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 12, height: 12).help("正在生成音色缓存")
        case .failed(let m):
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Theme.warning).help("音色缓存失败：\(m)")
        default:
            EmptyView()
        }
    }
}
