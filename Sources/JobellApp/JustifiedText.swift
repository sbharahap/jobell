import AppKit
import SwiftUI
import JobellKit

/// Text laid out the way the exported PDF lays it out, with blue clickable hyperlinks.
///
/// SwiftUI's `Text` has no justified alignment: leading, centre and trailing are the only
/// options. The review screen is meant to show what the resume will look like, so a preview
/// with a ragged right edge and a justified export is showing something that will not be
/// exported. This wraps AppKit, which does have it.
struct JustifiedText: NSViewRepresentable {
    let text: String
    var links: [ResumeDocument.Link] = []
    var font: NSFont
    var color: NSColor = .labelColor
    var justified: Bool = true

    private func attributed() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = justified ? .justified : .natural
        paragraph.lineBreakMode = .byWordWrapping

        let out = NSMutableAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])

        let linkColor = NSColor(red: 0.00, green: 0.42, blue: 0.96, alpha: 1.0)
        let textNSString = text as NSString
        for link in links {
            let range = textNSString.range(of: link.label)
            guard range.location != NSNotFound else { continue }
            var targetURL = URL(string: link.url)
            if targetURL == nil, !link.url.contains("://") {
                targetURL = URL(string: "https://\(link.url)")
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: linkColor,
            ]
            if let targetURL {
                attrs[.link] = targetURL
            }
            out.addAttributes(attrs, range: range)
        }
        return out
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithAttributedString: attributed())
        field.isEditable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isSelectable = true
        field.allowsEditingTextAttributes = true
        field.lineBreakMode = .byWordWrapping
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.attributedStringValue = attributed()
        field.alignment = justified ? .justified : .natural
    }

    /// SwiftUI asks how tall this is for a given width, and AppKit answers exactly, so the
    /// wrapping matches what will be drawn rather than being estimated.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? nsView.frame.width
        guard width > 0, width.isFinite else { return nil }
        nsView.preferredMaxLayoutWidth = width
        return CGSize(width: width, height: nsView.fittingSize.height)
    }
}
