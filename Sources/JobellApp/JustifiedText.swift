import AppKit
import SwiftUI

/// Text laid out the way the exported PDF lays it out.
///
/// SwiftUI's `Text` has no justified alignment: leading, centre and trailing are the only
/// options. The review screen is meant to show what the resume will look like, so a preview
/// with a ragged right edge and a justified export is showing something that will not be
/// exported. This wraps AppKit, which does have it.
struct JustifiedText: NSViewRepresentable {
    let text: String
    var font: NSFont
    var color: NSColor = .labelColor
    var justified: Bool = true

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.isEditable = false
        field.isBezeled = false
        field.drawsBackground = false
        // Selectable, because a reviewer copying a line out of their own resume is reasonable.
        field.isSelectable = true
        field.lineBreakMode = .byWordWrapping
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.stringValue = text
        field.font = font
        field.textColor = color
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
