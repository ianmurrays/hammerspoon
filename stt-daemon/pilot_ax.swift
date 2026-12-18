// Lists what is in an app's focused window, for pilot.lua. Reads only, never presses anything.
// Usage: pilot-ax <pid>
// Prints {"title", "window": frame, "focus", "field": frame of the focused element, "secure",
//         "items": [{"role", "label", "act", "x", "y", "w", "h"}]}
// A separate process, because walking the tree in Lua would block Hammerspoon's main thread.

import AppKit
import ApplicationServices

struct Item: Encodable { let role, label: String; let act: Bool; let x, y, w, h: Double }
struct Box: Encodable { let x, y, w, h: Double; init(_ f: CGRect) { x = f.minX; y = f.minY; w = f.width; h = f.height } }
struct Output: Encodable {
    var title: String
    var window: Box
    var focus = ""
    var field: Box?
    var secure = false
    var items: [Item]
}

let actionable: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXTextArea", "AXCheckBox", "AXPopUpButton",
                               "AXMenuButton", "AXComboBox", "AXRadioButton", "AXMenuItem", "AXDisclosureTriangle"]
let chromium: Set<String> = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac"]
let maxItems = 400

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

func string(_ e: AXUIElement, _ name: String) -> String? {
    guard let s = attr(e, name) as? String else { return nil }
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
}

func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, "AXPosition"), let s = attr(e, "AXSize") else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &point)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    return CGRect(origin: point, size: size)
}

func children(_ e: AXUIElement) -> [AXUIElement] {
    attr(e, "AXVisibleChildren") as? [AXUIElement] ?? attr(e, "AXChildren") as? [AXUIElement] ?? []
}

func isSecure(_ e: AXUIElement) -> Bool { attr(e, "AXSubrole") as? String == "AXSecureTextField" }

func label(_ e: AXUIElement, _ role: String) -> String {
    if isSecure(e) { return "password field" }
    var names = ["AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue", "AXHelp"]
    if role == "AXTextField" || role == "AXTextArea" { names = ["AXDescription", "AXTitle", "AXPlaceholderValue"] }
    var found = names.lazy.compactMap { string(e, $0) }.first
    if role == "AXTextField" || role == "AXTextArea", let v = string(e, "AXValue") {
        found = (found.map { $0 + ": " } ?? "") + v
    }
    // A popup's name is often a separate text (Calendar's "Travel Time:"), and its title hides its value
    if role == "AXPopUpButton" || role == "AXComboBox" {
        let name = (attr(e, "AXTitleUIElement")).flatMap { string($0 as! AXUIElement, "AXValue") }
            ?? string(e, "AXTitle") ?? string(e, "AXDescription")
        let value = string(e, "AXValue")
        if let n = name, let v = value, n != v { found = n.hasSuffix(":") ? "\(n) \(v)" : "\(n): \(v)" }
    } else if let t = attr(e, "AXTitleUIElement"), let n = string(t as! AXUIElement, "AXValue") {
        found = found.map { "\(n) \($0)" } ?? n
    }
    // A button whose name is only a text inside it
    if found == nil, actionable.contains(role) {
        found = children(e).lazy.compactMap { string($0, "AXValue") ?? string($0, "AXTitle") ?? string($0, "AXDescription") }.first
    }
    return String((found ?? "").replacingOccurrences(of: "\n", with: " ").prefix(300))
}

// Visible elements in tree order, for at most 2 s. Also says whether a web page had content.
func walk(_ window: AXUIElement, _ bounds: CGRect) -> (items: [Item], web: Bool) {
    var items: [Item] = [], web = false, stack = [window]
    let deadline = Date().addingTimeInterval(2)
    while let e = stack.popLast(), items.count < maxItems, Date() < deadline {
        let role = attr(e, "AXRole") as? String ?? ""
        let kids = children(e)
        if role == "AXWebArea", !kids.isEmpty { web = true }
        let act = actionable.contains(role)
        if act || role == "AXStaticText" || role == "AXHeading",
           let f = frame(e), f.width > 2, f.height > 2, f.intersects(bounds) {
            let l = label(e, role)
            if act || !l.isEmpty {
                items.append(Item(role: role, label: l, act: act, x: f.minX, y: f.minY, w: f.width, h: f.height))
            }
        }
        stack += kids.reversed()
    }
    return (items, web)
}

guard let pid = CommandLine.arguments.dropFirst().first.flatMap({ pid_t($0) }),
      let app = NSRunningApplication(processIdentifier: pid) else { exit(1) }
let ax = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(ax, 0.5)
guard let w = attr(ax, "AXFocusedWindow") ?? attr(ax, "AXMainWindow"), let bounds = frame(w as! AXUIElement) else {
    // For Pilot's log. -25204: the app didn't answer in time, -25212: it has no window
    var v: CFTypeRef?
    let code = AXUIElementCopyAttributeValue(ax, "AXFocusedWindow" as CFString, &v).rawValue
    FileHandle.standardError.write(Data("no window, accessibility code \(code)\n".utf8))
    exit(1)
}
let window = w as! AXUIElement

var result = walk(window, bounds)
if !result.web {
    // Chrome and Electron hide their pages until asked. Chrome's flag disturbs window moves, so it goes back off.
    let name = chromium.contains(app.bundleIdentifier ?? "") ? "AXEnhancedUserInterface" : "AXManualAccessibility"
    if AXUIElementSetAttributeValue(ax, name as CFString, kCFBooleanTrue) == .success {
        usleep(700_000)
        result = walk(window, bounds)
        if name == "AXEnhancedUserInterface" { AXUIElementSetAttributeValue(ax, name as CFString, kCFBooleanFalse) }
    }
}

var out = Output(title: string(window, "AXTitle") ?? "", window: Box(bounds), items: result.items)
if let f = attr(ax, "AXFocusedUIElement") {
    out.focus = attr(f as! AXUIElement, "AXRole") as? String ?? ""
    out.secure = isSecure(f as! AXUIElement)
    // The part inside the window: a long page or document reaches past it
    if let b = frame(f as! AXUIElement)?.intersection(bounds), b.width > 2, b.height > 2 { out.field = Box(b) }
}
FileHandle.standardOutput.write(try JSONEncoder().encode(out))
