import ApplicationServices
import AppKit

/// Reading and writing the text of whatever field has focus, in whichever app owns it.
enum FocusedText {
  enum Trouble: Error {
    case noFocusedField
    /// A text field, and it told us its selection is empty.
    case nothingSelected(app: String)
    /// A focused element that does not expose a selection at all — the app cannot be corrected
    /// this way, which is a different problem from the user not having selected anything.
    case selectionUnavailable(app: String, role: String)
    /// A password field. Never read, never corrected, no matter what is selected in it.
    case secureField
    case couldNotWrite
  }

  static var isPermitted: Bool {
    AXIsProcessTrusted()
  }

  /// Shows the system prompt once. macOS only shows it while the app is not yet listed, so this is
  /// safe to call on every launch.
  static func requestPermission() {
    let prompt = "AXTrustedCheckOptionPrompt" as CFString
    _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
  }

  static func selection() throws -> (text: String, element: AXUIElement, app: String) {
    guard let element = focusedElement() else { throw Trouble.noFocusedField }

    let app = owningApp(element)
    let role = attribute(element, kAXRoleAttribute) as? String ?? "unknown element"

    // Before anything is read. A proofreader has no business inside a password field, and the
    // check has to come first so the text is never even fetched.
    if attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
      throw Trouble.secureField
    }

    // Absent attribute and empty attribute mean different things, and the difference is the whole
    // diagnosis: one is "you selected nothing", the other is "this app will never tell us".
    guard let selected = attribute(element, kAXSelectedTextAttribute) as? String else {
      throw Trouble.selectionUnavailable(app: app, role: role)
    }
    guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Trouble.nothingSelected(app: app)
    }
    return (selected, element, app)
  }

  /// Replaces the selection in place. Setting the selected text is the supported way to do this;
  /// where a field refuses it, the caller is told rather than the text being mangled.
  static func replaceSelection(in element: AXUIElement, with replacement: String) throws {
    let code = AXUIElementSetAttributeValue(
      element, kAXSelectedTextAttribute as CFString, replacement as CFString)
    guard code == .success else { throw Trouble.couldNotWrite }
  }

  /// Replaces one span of a field without touching the rest: select those characters, then write
  /// over the selection.
  static func replace(in element: AXUIElement, offset: Int, length: Int, with replacement: String) throws {
    var range = CFRange(location: offset, length: length)
    guard let asValue = AXValueCreate(.cfRange, &range) else { throw Trouble.couldNotWrite }

    guard
      AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, asValue)
        == .success
    else { throw Trouble.couldNotWrite }

    try replaceSelection(in: element, with: replacement)
  }

  /// The characters at a UTF-16 range, or nil when the range no longer fits — which is how we tell
  /// that the text moved under us.
  static func text(in text: String, at offset: Int, length: Int) -> String? {
    let units = Array(text.utf16)
    guard offset >= 0, length >= 0, offset + length <= units.count else { return nil }
    return String(decoding: units[offset..<(offset + length)], as: UTF16.self)
  }

  /// What live mode needs to know about a field before it can watch it: whether the text can be
  /// read, and whether the caret can be found on screen to hang an overlay from.
  struct Description {
    let app: String
    let role: String
    let subrole: String?
    let characters: Int?
    let caretRange: (location: Int, length: Int)?
    let caretOnScreen: CGRect?
    let writable: Bool
  }

  static func describeFocus() -> Description? {
    guard let element = focusedElement() else { return nil }

    let text = attribute(element, kAXValueAttribute) as? String
    let range = selectedRange(element)

    var settable = DarwinBoolean(false)
    _ = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)

    return Description(
      app: owningApp(element),
      role: attribute(element, kAXRoleAttribute) as? String ?? "unknown",
      subrole: attribute(element, kAXSubroleAttribute) as? String,
      characters: text?.count,
      caretRange: range.map { (Int($0.location), Int($0.length)) },
      caretOnScreen: range.flatMap {
        bounds(element, for: CFRange(location: $0.location, length: max($0.length, 1)))
      },
      writable: settable.boolValue)
  }

  // MARK: - reading one element, for live mode

  static func isSecure(_ element: AXUIElement) -> Bool {
    attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
  }

  static func value(of element: AXUIElement) -> String? {
    attribute(element, kAXValueAttribute) as? String
  }

  static func caretOffset(of element: AXUIElement) -> Int? {
    selectedRange(element).map { Int($0.location) }
  }

  /// The caret's rectangle in accessibility coordinates. Asked for as a zero-length range first:
  /// some fields answer that with a caret-thin rect, while a one-character range can return the
  /// whole line when the caret sits at the end of one.
  static func caretRect(of element: AXUIElement) -> CGRect? {
    guard let range = selectedRange(element) else { return nil }
    return bounds(element, for: CFRange(location: range.location, length: 0))
      ?? bounds(element, for: CFRange(location: range.location, length: 1))
  }

  // MARK: - plumbing

  private static func selectedRange(_ element: AXUIElement) -> CFRange? {
    guard
      let raw = attribute(element, kAXSelectedTextRangeAttribute),
      CFGetTypeID(raw) == AXValueGetTypeID()
    else { return nil }

    var range = CFRange()
    guard AXValueGetValue((raw as! AXValue), .cfRange, &range) else { return nil }
    return range
  }

  /// Screen coordinates for a run of characters. The attribute most likely to be missing outside a
  /// native text view, and the one the caret-anchored panel cannot do without.
  private static func bounds(_ element: AXUIElement, for range: CFRange) -> CGRect? {
    var range = range
    guard let asValue = AXValueCreate(.cfRange, &range) else { return nil }

    var out: CFTypeRef?
    let code = AXUIElementCopyParameterizedAttributeValue(
      element, kAXBoundsForRangeParameterizedAttribute as CFString, asValue, &out)
    guard
      code == .success, let out, CFGetTypeID(out) == AXValueGetTypeID()
    else { return nil }

    var rect = CGRect.zero
    guard AXValueGetValue((out as! AXValue), .cgRect, &rect) else { return nil }
    return rect
  }

  private static func focusedElement() -> AXUIElement? {
    let system = AXUIElementCreateSystemWide()
    guard
      let raw = attribute(system, kAXFocusedUIElementAttribute),
      CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { return nil }
    return (raw as! AXUIElement)
  }

  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private static func owningApp(_ element: AXUIElement) -> String {
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success else { return "this app" }
    return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "this app"
  }
}
