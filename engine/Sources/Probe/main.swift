import ApplicationServices
import AppKit

// M3. Answers three questions about whatever text field you are typing in: can we read it, can we
// find the caret on screen, and can we change one word without disturbing the rest. No UI, and no
// writing unless you ask for it with --write.

let wantsWrite = CommandLine.arguments.contains("--write")

// MARK: - reading the accessibility tree

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
  return value
}

func string(_ element: AXUIElement, _ name: String) -> String? {
  attribute(element, name) as? String
}

/// Everything out of the accessibility API arrives as `CFTypeRef`, so casts have to be checked
/// against the real Core Foundation type rather than hoped at.
func asAXValue(_ raw: CFTypeRef?) -> AXValue? {
  guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
  return (raw as! AXValue)
}

func asElement(_ raw: CFTypeRef?) -> AXUIElement? {
  guard let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
  return (raw as! AXUIElement)
}

func selectedRange(_ element: AXUIElement) -> CFRange? {
  guard let value = asAXValue(attribute(element, kAXSelectedTextRangeAttribute)) else { return nil }
  var range = CFRange()
  guard AXValueGetValue(value, .cfRange, &range) else { return nil }
  return range
}

/// Where a run of characters sits on screen. This is what the caret-anchored overlay needs, and
/// the attribute most likely to be missing in a non-native text view.
func bounds(_ element: AXUIElement, for range: CFRange) -> CGRect? {
  var range = range
  guard let asValue = AXValueCreate(.cfRange, &range) else { return nil }

  var out: CFTypeRef?
  let code = AXUIElementCopyParameterizedAttributeValue(
    element, kAXBoundsForRangeParameterizedAttribute as CFString, asValue, &out)
  guard code == .success, let raw = asAXValue(out) else { return nil }

  var rect = CGRect.zero
  guard AXValueGetValue(raw, .cgRect, &rect) else { return nil }
  return rect
}

func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
  var settable = DarwinBoolean(false)
  guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else { return false }
  return settable.boolValue
}

func owningApp(_ element: AXUIElement) -> String {
  var pid: pid_t = 0
  guard AXUIElementGetPid(element, &pid) == .success else { return "?" }
  return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
}

// MARK: - permission

// The constant itself is a mutable global, which Swift 6 will not let us touch; its value is this.
let promptForPermission = "AXTrustedCheckOptionPrompt" as CFString

guard AXIsProcessTrustedWithOptions([promptForPermission: true] as CFDictionary) else {
  print("""
    No Accessibility permission yet — a system prompt should have appeared.

    Because this runs from a terminal, macOS grants the permission to the terminal application,
    not to this binary. Tick your terminal in System Settings › Privacy & Security › Accessibility,
    then run the probe again. The real app will ask for itself.
    """)
  exit(2)
}

print("Accessibility granted. Click into a text field and type; the probe reports every second.")
print("Nothing is modified\(wantsWrite ? " until it sees a word it can round-trip — --write is on." : ". Pass --write to test replacing a word.")\n")

// MARK: - poll

let system = AXUIElementCreateSystemWide()
var lastReport = ""
var didWrite = false

while true {
  defer { Thread.sleep(forTimeInterval: 1) }

  guard let focused = asElement(attribute(system, kAXFocusedUIElementAttribute)) else { continue }

  let app = owningApp(focused)
  let role = string(focused, kAXRoleAttribute) ?? "?"
  let subrole = string(focused, kAXSubroleAttribute)
  let text = string(focused, kAXValueAttribute)
  let range = selectedRange(focused)
  let caret = range.flatMap { bounds(focused, for: CFRange(location: $0.location, length: max($0.length, 1))) }
  let writable = isSettable(focused, kAXValueAttribute)

  func mark(_ ok: Bool) -> String { ok ? "yes" : "NO " }

  let report = """
    \(app) — \(role)\(subrole.map { " / \($0)" } ?? "")
      read text     \(mark(text != nil))\(text.map { "  \($0.count) chars" } ?? "")
      caret range   \(mark(range != nil))\(range.map { "  at \($0.location), length \($0.length)" } ?? "")
      caret on screen \(mark(caret != nil))\(caret.map { "  \(Int($0.origin.x)), \(Int($0.origin.y))  \(Int($0.width))×\(Int($0.height))" } ?? "")
      writable      \(mark(writable))
    """

  // Only reprint when something changed, so leaving it running stays readable.
  if report != lastReport {
    print(report)
    lastReport = report
  }

  guard wantsWrite, !didWrite, writable, let text, let range, range.length == 0 else { continue }

  // Round-trip one word: append a marker, read it back, then put the original text returned.
  let probeText = text + " [caret-coach]"
  let wrote = AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, probeText as CFString)
  guard wrote == .success else {
    print("  write        NO  (\(wrote.rawValue))\n")
    didWrite = true
    continue
  }

  let readBack = string(focused, kAXValueAttribute)
  let stuck = readBack == probeText
  _ = AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, text as CFString)
  let restored = string(focused, kAXValueAttribute) == text

  print("""
      write         yes
      change stuck  \(mark(stuck))
      restored      \(mark(restored))

    """)
  didWrite = true
}
