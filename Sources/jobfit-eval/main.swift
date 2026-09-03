import Foundation
import JobFitKit

/// CLI bridge between the Python eval harness and the real on-device model.
///
/// This exists so the harness measures the model that actually ships in the app rather than a
/// stand-in (brief 2.2). Python orchestrates the run and computes metrics; every model call
/// happens here, through the same JobFitKit code the app uses.

struct Output: Codable {
    var itemID: String
    var ok: Bool
    var error: String?
    var sourceCharacters: Int
    var ocrMS: Int?
    var timings: JobExtractor.Timings?
    var promptVersion: String
    var extraction: JobExtraction?
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

func emit(_ output: Output) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(output) else { fail("could not encode output") }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write("\n".data(using: .utf8)!)
}

let args = CommandLine.arguments

if args.count == 3, args[1] == "--eligibility-only" {
    let text = try String(contentsOfFile: args[2], encoding: .utf8)
    let r = try await JobExtractor().extractEligibilityOnly(from: text)
    print("\(r.eligibility.rawValue) region='\(r.regionLabel ?? "")' signals=\(r.signals.count)")
    exit(0)
}

if args.count >= 3, args[1] == "--detect" {
    var inputs: [String] = []
    for a in args.dropFirst(2) { if a.hasPrefix("--") { break }; inputs.append(a) }
    let text = inputs[0].hasSuffix(".txt")
        ? (try String(contentsOfFile: inputs[0], encoding: .utf8))
        : (try await ScreenshotOCR.recognizeText(at: inputs.map { URL(fileURLWithPath: $0) }))
    let d = LanguageGate.detect(text)
    print("detected=\(d.displayName) code=\(d.languageCode ?? "-") confidence=\(String(format: "%.2f", d.confidence)) supported=\(d.isSupported)")
    exit(0)
}

if args.count >= 3, args[1] == "--budget" {
    var inputs: [String] = []
    for a in args.dropFirst(2) { if a.hasPrefix("--") { break }; inputs.append(a) }
    let text = inputs[0].hasSuffix(".txt")
        ? (try String(contentsOfFile: inputs[0], encoding: .utf8))
        : (try await ScreenshotOCR.recognizeText(at: inputs.map { URL(fileURLWithPath: $0) }))
    for (stage, instructions, prompt, schema) in Prompts.debugStages(for: text) {
        if let e = await ContextBudget.estimate(instructions: instructions, prompt: prompt, schema: schema) {
            print("\(stage): instructions=\(e.instructions) prompt=\(e.prompt) schema=\(e.schema) used=\(e.used)/\(e.contextSize) fits=\(e.fits)")
        } else {
            print("\(stage): token counting unavailable on this OS")
        }
    }
    exit(0)
}

if args.count == 2, args[1] == "--prompts" {
    print("=== INSTRUCTIONS ===")
    print(Prompts.debugEligibilityInstructions)
    print("=== PAYLOAD PREFIX ===")
    print(Prompts.debugEligibilityReadingGuide)
    exit(0)
}

if args.count == 2, args[1] == "--check" {
    do {
        try JobExtractor.assertModelAvailable()
        print("available")
    } catch {
        print("unavailable: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

guard args.count >= 3 else {
    fail("""
    usage:
      jobfit-eval --text  <file.txt>  [--id <item-id>]
      jobfit-eval --image <file.png> [more.png ...] [--id <item-id>]
      jobfit-eval --ocr   <file.png> [more.png ...]   # OCR only, prints recognized text
      jobfit-eval --check                       # report model availability
    """)
}

let mode = args[1]

/// Everything between the mode and the first flag is an input path, so a carousel is passed as
/// `--image a.png b.png c.png` in reading order (brief 1).
var paths: [String] = []
for argument in args.dropFirst(2) {
    if argument.hasPrefix("--") { break }
    paths.append(argument)
}
guard let path = paths.first else { fail("no input path given") }

var itemID = URL(fileURLWithPath: path).lastPathComponent
if let idIndex = args.firstIndex(of: "--id"), idIndex + 1 < args.count {
    itemID = args[idIndex + 1]
}

if mode == "--ocr" {
    do {
        let text = try await ScreenshotOCR.recognizeText(at: paths.map { URL(fileURLWithPath: $0) })
        print(text)
        exit(0)
    } catch {
        fail(error.localizedDescription)
    }
}

var ocrMS: Int?
var source = ""

switch mode {
case "--text":
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        fail("could not read \(path)")
    }
    source = text
case "--image":
    let start = ContinuousClock.now
    do {
        source = try await ScreenshotOCR.recognizeText(at: paths.map { URL(fileURLWithPath: $0) })
    } catch {
        emit(Output(
            itemID: itemID, ok: false, error: error.localizedDescription,
            sourceCharacters: 0, ocrMS: nil, timings: nil,
            promptVersion: Prompts.version, extraction: nil
        ))
        exit(1)
    }
    let elapsed = start.duration(to: .now)
    ocrMS = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
default:
    fail("unknown mode \(mode)")
}

do {
    let result = try await JobExtractor().extract(from: source)
    emit(Output(
        itemID: itemID, ok: true, error: nil,
        sourceCharacters: source.count, ocrMS: ocrMS, timings: result.timings,
        promptVersion: Prompts.version, extraction: result.extraction
    ))
} catch {
    emit(Output(
        itemID: itemID, ok: false, error: error.localizedDescription,
        sourceCharacters: source.count, ocrMS: ocrMS, timings: nil,
        promptVersion: Prompts.version, extraction: nil
    ))
    exit(1)
}
