import SwiftUI
import UIKit

struct SourceParagraph: Identifiable {
    let id: Int
    let text: String
    func contains(_ range: NSRange) -> Bool { range.location >= id && NSMaxRange(range) <= id + text.utf16Count }

    static func split(_ source: String) -> [Self] {
        let text = source as NSString
        let separator = try? NSRegularExpression(pattern: #"\n(?:[\t ]*\n)+"#)
        var cursor = 0
        var paragraphs: [Self] = []
        for match in separator?.matches(in: source, range: NSRange(location: 0, length: text.length)) ?? [] {
            if match.range.location > cursor {
                paragraphs.append(Self(id: cursor, text: text.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            cursor = NSMaxRange(match.range)
        }
        if cursor < text.length { paragraphs.append(Self(id: cursor, text: text.substring(from: cursor))) }
        return paragraphs
    }
}

struct SourceJump {
    let id = UUID()
    let range: NSRange
}

enum SourceAction: CaseIterable, Identifiable {
    case note, highlight, speak

    var id: Self { self }

    var title: String {
        switch self {
        case .note: "Ghi chú"
        case .highlight: "Tô màu"
        case .speak: "Nghe phát âm"
        }
    }

    var symbol: String {
        switch self {
        case .note: "note.text"
        case .highlight: "highlighter"
        case .speak: "speaker.wave.2"
        }
    }
}

struct SelectableSource: UIViewRepresentable {
    let paragraph: SourceParagraph
    var marks: [Annotation] = []
    var focus: NSRange? = nil
    var jump: SourceJump? = nil
    var lineSpacing: Double = 48
    var wordSpacing: Double = 0
    var textStyle: UIFont.TextStyle = .body
    let act: (NSRange, SourceAction) -> Void
    var open: ((Annotation) -> Void)? = nil

    func makeUIView(context: Context) -> SourceTextView {
        let view = SourceTextView()
        view.backgroundColor = .clear
        view.isEditable = false
        view.isScrollEnabled = false
        view.isSelectable = true
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = .zero
        view.adjustsFontForContentSizeCategory = true
        view.delegate = context.coordinator
        if open != nil {
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.openMark(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = context.coordinator
            view.addGestureRecognizer(tap)
        }
        return view
    }

    func updateUIView(_ view: SourceTextView, context: Context) {
        context.coordinator.parent = self
        let standard = UIFont.preferredFont(forTextStyle: textStyle, compatibleWith: view.traitCollection)
        let font = standard.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: standard.pointSize) } ?? standard
        let style = NSMutableParagraphStyle()
        style.lineSpacing = max(3, (lineSpacing - 36) * 0.35)
        let text = NSMutableAttributedString(string: paragraph.text, attributes: [
            .font: font, .foregroundColor: UIColor.label, .paragraphStyle: style
        ])
        for mark in marks {
            if let color = UIColor.hex(mark.color) {
                text.addAttributes([.backgroundColor: color, .foregroundColor: UIColor.black], range: local(mark.range))
            }
        }
        if let focus, paragraph.contains(focus) {
            let range = local(focus)
            if marks.contains(where: { NSIntersectionRange($0.range, focus).length > 0 }) {
                text.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue,
                                    .underlineColor: UIColor.systemTeal], range: range)
            } else {
                text.addAttribute(.backgroundColor, value: UIColor.systemTeal.withAlphaComponent(0.22), range: range)
            }
        }
        if wordSpacing > 0 {
            for (offset, char) in paragraph.text.utf16.enumerated() where char == 32 {
                text.addAttribute(.kern, value: font.pointSize * wordSpacing, range: NSRange(location: offset, length: 1))
            }
        }
        if !view.attributedText.isEqual(to: text) {
            let selection = view.selectedRange
            view.attributedText = text
            if NSMaxRange(selection) <= text.length { view.selectedRange = selection }
        }
        if let jump, paragraph.contains(jump.range) {
            view.reveal(local(jump.range), id: jump.id)
        }
    }

    private func local(_ range: NSRange) -> NSRange {
        NSRange(location: range.location - paragraph.id, length: range.length)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SourceTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: SelectableSource

        init(parent: SelectableSource) { self.parent = parent }

        @available(iOS 26.0, *)
        func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue],
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard ranges.count == 1, let range = ranges.first?.rangeValue else { return nil }
            return editMenu(textView, range: range, suggestedActions: suggestedActions)
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            editMenu(textView, range: range, suggestedActions: suggestedActions)
        }

        private func editMenu(_ view: UITextView, range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let span = Range(range, in: parent.paragraph.text), !span.isEmpty else { return nil }
            let substring = String(parent.paragraph.text[span])
            let quote = substring.trimmed
            guard !quote.isEmpty else { return nil }
            let trimmed = (substring as NSString).range(of: quote)
            let selected = NSRange(location: parent.paragraph.id + range.location + trimmed.location, length: trimmed.length)
            let commands = SourceAction.allCases.map { action in
                UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak self, weak view] _ in
                    guard let self else { return }
                    if action != .speak { view?.resignFirstResponder() }
                    parent.act(selected, action)
                }
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: commands)] + suggestedActions)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

        @objc func openMark(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? UITextView, view.selectedRange.length == 0,
                  let position = view.characterRange(at: recognizer.location(in: view)) else { return }
            let offset = view.offset(from: view.beginningOfDocument, to: position.start) + parent.paragraph.id
            if let mark = parent.marks.last(where: { $0.start <= offset && offset < $0.end }) { parent.open?(mark) }
        }
    }
}

final class SourceTextView: UITextView {
    private var pendingReveal: (range: NSRange, id: UUID)?
    private var revealedID: UUID?

    func reveal(_ range: NSRange, id: UUID) {
        guard revealedID != id, pendingReveal?.id != id else { return }
        pendingReveal = (range, id)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let request = pendingReveal, bounds.width > 0, bounds.height > 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.finishReveal(id: request.id) }
    }

    private func finishReveal(id: UUID) {
        guard let request = pendingReveal, request.id == id, window != nil,
              let scroll = enclosingScrollView(),
              let start = position(from: beginningOfDocument, offset: request.range.location),
              let end = position(from: start, offset: request.range.length),
              let selection = textRange(from: start, to: end) else { return }
        scroll.layoutIfNeeded()
        let firstLine = firstRect(for: selection)
        guard !firstLine.isNull, !firstLine.isInfinite, firstLine.height > 0 else { return }
        let target = convert(firstLine, to: scroll)
        let inset = scroll.adjustedContentInset
        let minimum = -inset.top
        let maximum = max(minimum, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
        let visibleHeight = scroll.bounds.height - inset.top - inset.bottom
        let y = min(maximum, max(minimum, target.midY - inset.top - visibleHeight * 0.4))
        pendingReveal = nil
        revealedID = id
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func enclosingScrollView() -> UIScrollView? {
        var parent = superview
        while let view = parent {
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled { return scroll }
            parent = view.superview
        }
        return nil
    }
}
