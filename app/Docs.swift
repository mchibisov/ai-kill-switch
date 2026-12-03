// In-app documentation: renders docs/MANUAL.md (bundled) in its own window.
// Supports what the manual uses: headings, paragraphs, bullet and numbered lists, code blocks,
// inline Markdown (bold, code, links).
import Cocoa
import SwiftUI

enum DocsWindow {
    private static var window: NSWindow?

    static var manualURL: URL? { Bundle.main.url(forResource: "MANUAL", withExtension: "md") }

    static func show() {
        if window == nil {
            let text = manualURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "# Documentation\n\nMANUAL.md is missing from the app bundle."
            let w = NSWindow(contentViewController: NSHostingController(rootView: DocsView(blocks: DocBlock.parse(text))))
            w.title = "AI Kill Switch: документация"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 680, height: 640))
            w.contentMinSize = NSSize(width: 480, height: 360)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

enum DocBlock: Hashable {
    case heading(Int, String)
    case paragraph(String)
    case bullet(String, marker: String)
    case code(String)

    static func parse(_ text: String) -> [DocBlock] {
        var blocks: [DocBlock] = []
        var paragraph: [String] = []
        var code: [String]? = nil
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { blocks.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if let level = ["### ": 3, "## ": 2, "# ": 1].first(where: { line.hasPrefix($0.key) }) {
                flush(); blocks.append(.heading(level.value, String(line.dropFirst(level.key.count)))); continue
            }
            if line.hasPrefix("- ") { flush(); blocks.append(.bullet(String(line.dropFirst(2)), marker: "•")); continue }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
               line[line.index(after: dot)...].hasPrefix(" ") {
                flush(); blocks.append(.bullet(String(line[line.index(dot, offsetBy: 2)...]), marker: String(line[...dot]))); continue
            }
            if raw.hasPrefix("  "), case .bullet(let t, let m)? = blocks.last, paragraph.isEmpty {
                blocks[blocks.count - 1] = .bullet(t + " " + line, marker: m); continue
            }
            paragraph.append(line)
        }
        flush()
        if let c = code { blocks.append(.code(c.joined(separator: "\n"))) }
        return blocks
    }
}

struct DocsView: View {
    let blocks: [DocBlock]
    var scrolls = true   // false for --snapshot

    var body: some View {
        if scrolls { ScrollView { content } } else { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .padding(24)
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity)
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(for block: DocBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inline(text)
                .font(.system(size: level == 1 ? 24 : level == 2 ? 18 : 14, weight: .semibold))
                .padding(.top, level == 1 ? 0 : 10)
        case .paragraph(let text):
            inline(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        case .bullet(let text, let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).font(.system(size: 13)).foregroundStyle(.secondary).frame(minWidth: 14, alignment: .trailing)
                inline(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        }
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }
}
