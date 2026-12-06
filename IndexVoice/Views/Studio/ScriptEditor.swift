import AppKit
import SwiftUI

/// 包一层 NSTextView：撤销/重做、中文输入法、标签高亮
struct ScriptEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder = L("在这里输入要配音的文字…")

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = NSSize(width: 0, height: 6)
        tv.font = Coordinator.font
        tv.textColor = NSColor(Theme.text)
        tv.insertionPointColor = NSColor(Theme.accent)
        tv.typingAttributes = Coordinator.baseAttributes
        tv.defaultParagraphStyle = Coordinator.paragraph
        tv.string = text
        context.coordinator.textView = tv
        context.coordinator.highlight()
        context.coordinator.placeholderView = PlaceholderLabel(text: placeholder, in: tv)
        context.coordinator.updatePlaceholder()
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        if tv.string != text && !tv.hasMarkedText() {
            let sel = tv.selectedRanges
            tv.string = text
            tv.selectedRanges = sel.filter { $0.rangeValue.upperBound <= (text as NSString).length }
            context.coordinator.highlight()
            context.coordinator.updatePlaceholder()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ScriptEditor
        weak var textView: NSTextView?
        var placeholderView: NSTextField?
        nonisolated(unsafe) var observer: NSObjectProtocol?

        static let font = NSFont.systemFont(ofSize: Theme.editorFontSize)
        static let paragraph: NSParagraphStyle = {
            let p = NSMutableParagraphStyle()
            let lh = Theme.editorFontSize * Theme.editorLineHeight
            p.minimumLineHeight = lh; p.maximumLineHeight = lh
            return p
        }()
        static var baseAttributes: [NSAttributedString.Key: Any] {
            [.font: font, .foregroundColor: NSColor(Theme.text), .paragraphStyle: paragraph,
             .baselineOffset: (Theme.editorFontSize * Theme.editorLineHeight - Theme.editorFontSize) / 4]
        }

        init(_ p: ScriptEditor) {
            parent = p
            super.init()
            observer = NotificationCenter.default.addObserver(forName: .insertIntoEditor, object: nil, queue: .main) { [weak self] n in
                let req = EditorInsert(text: n.userInfo?["text"] as? String,
                                       annotate: n.userInfo?["annotate"] as? Bool == true,
                                       replaceAll: n.userInfo?["replaceAll"] as? String)
                MainActor.assumeIsolated { self?.insert(req) }
            }
        }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
            highlight()
            updatePlaceholder()
        }

        func updatePlaceholder() { placeholderView?.isHidden = !(textView?.string.isEmpty ?? true) }

        /// 标签高亮：[停顿 …] 灰蓝胶囊、[情绪:…] 情绪色、<字|注音> 紫色
        func highlight() {
            guard let tv = textView, let ts = tv.textStorage, !tv.hasMarkedText() else { return }
            let full = NSRange(location: 0, length: ts.length)
            ts.beginEditing()
            ts.setAttributes(Self.baseAttributes, range: full)
            let s = ts.string
            for m in ScriptParser.pauseRegex.matches(in: s, range: full) {
                ts.addAttributes([.backgroundColor: NSColor(Theme.accentLight), .foregroundColor: NSColor(Theme.accent),
                                  .font: NSFont.systemFont(ofSize: 14, weight: .medium)], range: m.range)
            }
            for m in ScriptParser.emotionRegex.matches(in: s, range: full) {
                let name = (s as NSString).substring(with: m.range(at: 1))
                let e = Emotion.parse(name)
                ts.addAttributes([.backgroundColor: NSColor(e?.lightColor ?? Theme.fieldBG),
                                  .foregroundColor: NSColor(e?.solidColor ?? Theme.text2),
                                  .font: NSFont.systemFont(ofSize: 14, weight: .semibold)], range: m.range)
            }
            let anno = try! NSRegularExpression(pattern: #"<[^<>|]+\|[^<>]+>"#)
            for m in anno.matches(in: s, range: full) {
                ts.addAttributes([.foregroundColor: NSColor(Color(hex: 0x8B5CF6)), .backgroundColor: NSColor(Color(hex: 0xF1E9FE))], range: m.range)
            }
            ts.endEditing()
            tv.typingAttributes = Self.baseAttributes
        }

        /// userInfo: ["text": String] 直接插入；["annotate": true] 把选中文字包成 <选中|>，光标放在 | 后
        func insert(_ info: EditorInsert) {
            guard let tv = textView else { return }
            tv.window?.makeFirstResponder(tv)
            let sel = tv.selectedRange()
            if info.annotate {
                let selected = (tv.string as NSString).substring(with: sel)
                let word = selected.isEmpty ? L("文字") : selected
                let s = "<\(word)|>"
                if tv.shouldChangeText(in: sel, replacementString: s) {
                    tv.replaceCharacters(in: sel, with: s); tv.didChangeText()
                    tv.setSelectedRange(NSRange(location: sel.location + (s as NSString).length - 1, length: 0))
                }
            } else if let s = info.text {
                if tv.shouldChangeText(in: sel, replacementString: s) {
                    tv.replaceCharacters(in: sel, with: s); tv.didChangeText()
                }
            } else if let all = info.replaceAll {
                let r = NSRange(location: 0, length: (tv.string as NSString).length)
                if tv.shouldChangeText(in: r, replacementString: all) {
                    tv.replaceCharacters(in: r, with: all); tv.didChangeText()
                }
            }
        }
    }
}

private func PlaceholderLabel(text: String, in tv: NSTextView) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = NSFont.systemFont(ofSize: Theme.editorFontSize)
    l.textColor = NSColor(Theme.text3)
    l.translatesAutoresizingMaskIntoConstraints = false
    tv.addSubview(l)
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: tv.leadingAnchor, constant: 5),
        l.topAnchor.constraint(equalTo: tv.topAnchor, constant: 10),
    ])
    return l
}

nonisolated struct EditorInsert: Sendable {
    var text: String?
    var annotate: Bool
    var replaceAll: String?
}
