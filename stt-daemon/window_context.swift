// Prints the visible text of the frontmost window, so the stt polish can spell the words on screen.
// Usage: window-context [pid]   (default: the frontmost app)
//        window-context --warm  loads the OCR model, which can take 30 s the first time, and exits
// Reads the accessibility tree. When that has almost no text (Chrome hides web pages from it),
// takes a screenshot of the window and reads it with on-device OCR; the image is never saved.
// A separate process, because walking the tree in Lua would block Hammerspoon's main thread.
// Prints nothing for password managers and password fields. Exits with code 1 without a window.

import AppKit
import ApplicationServices
import ScreenCaptureKit
import Vision

let maxChars = 4000
let minChars = 500  // less than this from accessibility: use OCR
let excluded: Set<String> = ["com.1password.1password", "com.apple.Passwords", "com.apple.keychainaccess",
                             "com.bitwarden.desktop"]

struct Item { let text: String; let frame: CGRect }

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, "AXPosition"), let s = attr(e, "AXSize") else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &point)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    return CGRect(origin: point, size: size)
}

// Text elements inside the window, in tree order. Stops after 1 s.
func axItems(_ window: AXUIElement, _ bounds: CGRect) -> [Item] {
    var items: [Item] = [], stack = [window]
    let deadline = Date().addingTimeInterval(1)
    while let e = stack.popLast(), Date() < deadline {
        let role = attr(e, "AXRole") as? String ?? ""
        if ["AXStaticText", "AXTextArea", "AXTextField"].contains(role),
           attr(e, "AXSubrole") as? String != "AXSecureTextField",
           let text = attr(e, "AXValue") as? String, !text.isEmpty,
           let f = frame(e), f.intersects(bounds) {
            items.append(Item(text: text, frame: f))
        }
        let children = attr(e, "AXVisibleChildren") as? [AXUIElement] ?? attr(e, "AXChildren") as? [AXUIElement] ?? []
        stack += children.reversed()
    }
    return items
}

func recognize(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
    let request = VNRecognizeTextRequest()
    request.usesLanguageCorrection = false  // it would "correct" the identifiers we want
    try VNImageRequestHandler(cgImage: image).perform([request])
    return request.results ?? []
}

// The recognizer only loads when there is text to read, so draw some
func warmUp() {
    let image = NSImage(size: NSSize(width: 600, height: 100), flipped: false) { rect in
        NSColor.white.setFill()
        rect.fill()
        "Warm up the text recognizer".draw(at: NSPoint(x: 20, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 32)])
        return true
    }
    if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { _ = try? recognize(cg) }
}

func ocrItems(_ pid: pid_t, _ bounds: CGRect) async throws -> [Item] {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let windows = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
    guard let window = windows.first(where: { $0.frame == bounds }) ?? windows.first else { return [] }
    let config = SCStreamConfiguration()
    config.width = Int(window.frame.width * 2)
    config.height = Int(window.frame.height * 2)
    config.showsCursor = false
    let image = try await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
    return try recognize(image).compactMap { r in
        guard let text = r.topCandidates(1).first?.string else { return nil }
        let b = r.boundingBox  // 0...1, origin at the bottom left
        return Item(text: text, frame: CGRect(x: bounds.minX + b.minX * bounds.width,
                                              y: bounds.minY + (1 - b.maxY) * bounds.height,
                                              width: b.width * bounds.width, height: b.height * bounds.height))
    }
}

func length(_ items: [Item]) -> Int { items.reduce(0) { $0 + $1.text.count } }

_ = NSApplication.shared  // ScreenCaptureKit needs a window server connection
if CommandLine.arguments.contains("--warm") {
    warmUp()
    exit(0)
}
let arg = CommandLine.arguments.dropFirst().first.flatMap { pid_t($0) }
guard let app = arg.flatMap({ NSRunningApplication(processIdentifier: $0) }) ?? NSWorkspace.shared.frontmostApplication
else { exit(1) }
if excluded.contains(app.bundleIdentifier ?? "") { exit(0) }

let ax = AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetMessagingTimeout(ax, 0.5)
guard let window = attr(ax, "AXFocusedWindow"), let bounds = frame(window as! AXUIElement) else { exit(1) }
let focused = attr(ax, "AXFocusedUIElement").map { $0 as! AXUIElement }
if let focused, attr(focused, "AXSubrole") as? String == "AXSecureTextField" { exit(0) }

var items = axItems(window as! AXUIElement, bounds)
var source = "accessibility"
if length(items) < minChars, CGPreflightScreenCaptureAccess(),
   let ocr = try? await ocrItems(app.processIdentifier, bounds), length(ocr) > length(items) {
    items = ocr
    source = "ocr"
}

// Keep the column above the text field in use (the conversation, not the sidebar), when it has enough text
if let focused, let f = frame(focused), f.width > 0 {
    let column = items.filter { $0.frame.maxX > f.minX && $0.frame.minX < f.maxX }
    if length(column) >= minChars { items = column }
}

// Long tokens with letters and digits are keys, hashes and IDs: no help for spelling, and maybe secret.
// ponytail: catches API keys and tokens, not short passwords
let text = items.map(\.text).joined(separator: " ")
    .replacing(#/[A-Za-z0-9_+=\-]{20,}/#) { m in
        m.output.contains(where: \.isNumber) && m.output.contains(where: \.isLetter) ? "[...]" : String(m.output)
    }
    .replacing(#/[ \t]{2,}/#, with: " ")
    .replacing(#/\s*\n\s*/#, with: "\n")
// The newest text is at the end, in chats and terminals
let tail = text.suffix(maxChars)
// stt.lua shows this in the pill
FileHandle.standardError.write(Data("\(source), \(tail.count) chars\n".utf8))
print(tail)
