// Renders a text file to a PNG that looks like a job-posting screenshot.
// Test fixture generator only. Never used to create real evaluation data.
import AppKit

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: render_fixture <input.txt> <output.png>\n".data(using: .utf8)!)
    exit(2)
}
let text = try String(contentsOfFile: args[1], encoding: .utf8)
let width: CGFloat = 900
let font = NSFont(name: "Helvetica", size: 15) ?? NSFont.systemFont(ofSize: 15)
let style = NSMutableParagraphStyle()
style.lineSpacing = 4
let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: style]
let attributed = NSAttributedString(string: text, attributes: attrs)
let bounds = attributed.boundingRect(
    with: NSSize(width: width - 80, height: .greatestFiniteMagnitude),
    options: [.usesLineFragmentOrigin, .usesFontLeading]
)
let height = ceil(bounds.height) + 80

let image = NSImage(size: NSSize(width: width, height: height))
image.lockFocus()
NSColor.white.setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()
attributed.draw(with: NSRect(x: 40, y: 40, width: width - 80, height: height - 80),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("render failed\n".data(using: .utf8)!)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: args[2]))
print("wrote \(args[2])")
