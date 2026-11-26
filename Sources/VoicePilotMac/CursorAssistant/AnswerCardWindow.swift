import AppKit
import SwiftUI

/// A floating card for longer answers (explanations, research) with the
/// sources they came from. It does not take focus; Esc or × closes it.
@MainActor
final class AnswerCardWindow {
    private var panel: NSPanel?
    private var escapeMonitor: Any?

    func show(_ answer: KnowledgeAnswer) {
        close()
        let screen = ScreenGeometry.screen(containingAppKitPoint: NSEvent.mouseLocation) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width: CGFloat = 440
        let height = min(560, visible.height * 0.7)
        let frame = CGRect(x: visible.maxX - width - 20, y: visible.maxY - height - 16, width: width, height: height)

        let made = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = true
        made.level = .floating
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        made.isReleasedWhenClosed = false
        made.becomesKeyOnlyIfNeeded = true
        made.contentView = NSHostingView(rootView: AnswerCardView(answer: answer) { [weak self] in self?.close() })
        made.orderFrontRegardless()
        panel = made

        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

struct AnswerCardView: View {
    let answer: KnowledgeAnswer
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: answer.sources.isEmpty ? "text.viewfinder" : "globe")
                    .foregroundStyle(.secondary)
                Text(answer.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
            }
            ScrollView {
                AnswerCardContent(answer: answer)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    /// Markdown for **bold** and links, keeping line breaks and bullets.
    static func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let bulleted = text.replacingOccurrences(of: #"(?m)^\s*[-*]\s+"#, with: "•  ", options: .regularExpression)
        return (try? AttributedString(markdown: bulleted, options: options)) ?? AttributedString(text)
    }
}

/// The answer text and its sources (inside the card's scroll view).
struct AnswerCardContent: View {
    let answer: KnowledgeAnswer

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(AnswerCardView.formatted(answer.body))
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !answer.sources.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sources")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(answer.sources.enumerated()), id: \.offset) { index, source in
                        Link(destination: source.url) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("[\(index + 1)]").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(source.title).font(.caption).lineLimit(1)
                                    Text(source.url.host ?? "").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                Text("From \(answer.origin)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
