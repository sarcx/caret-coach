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
    /// The field would not let us select the characters to replace, so there is nowhere safe to
    /// put the correction.
    case couldNotSelect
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

  enum Written {
    case directly
    /// Written through the clipboard, which cannot be confirmed on the spot — a synthetic keystroke
    /// is delivered later, and nothing reports back.
    case pasted
  }

  /// Replaces one span of a field without touching the rest: select those characters, then write
  /// over the selection.
  ///
  /// The write is checked rather than trusted. Chromium answers `AXSelectedText` with success and
  /// then does nothing, which looks identical to a keystroke that never arrived — so the text is
  /// read back, and if it did not change, the characters are pasted over the selection instead.
  @discardableResult
  static func replace(
    in element: AXUIElement, offset: Int, length: Int, with replacement: String
  ) throws -> Written {
    var range = CFRange(location: offset, length: length)
    guard let asValue = AXValueCreate(.cfRange, &range) else { throw Trouble.couldNotWrite }

    guard
      AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, asValue)
        == .success
    else { throw Trouble.couldNotSelect }

    let before = value(of: element)
    try? replaceSelection(in: element, with: replacement)

    if value(of: element) != before { return .directly }

    try pasteOverSelection(with: replacement)
    return .pasted
  }

  /// The fallback for apps that will not be written to. It goes through the clipboard, so what was
  /// on it is put back afterwards.
  static func pasteOverSelection(with replacement: String) throws {
    let pasteboard = NSPasteboard.general
    let saved = pasteboard.string(forType: .string)

    pasteboard.clearContents()
    pasteboard.setString(replacement, forType: .string)

    guard let source = CGEventSource(stateID: .hidSystemState) else { throw Trouble.couldNotWrite }
    let v: CGKeyCode = 9  // kVK_ANSI_V

    let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
    down?.flags = .maskCommand
    let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
    up?.flags = .maskCommand

    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)

    // Long enough for the paste to be read before the clipboard goes back to what it held.
    if let saved {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        pasteboard.clearContents()
        pasteboard.setString(saved, forType: .string)
      }
    }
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
    /// The field's own rectangle, used when the caret's is unavailable.
    let fieldOnScreen: CGRect?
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
      caretOnScreen: caretRect(of: element),
      fieldOnScreen: frame(of: element),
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

  /// Puts the caret somewhere, as a selection of no width — which is what "the caret is here" means
  /// to the accessibility API.
  ///
  /// A refusal is not reported. This runs after a correction has already landed, and an app that
  /// will not move its caret leaves the writer exactly where they would have been anyway.
  static func moveCaret(in element: AXUIElement, to offset: Int) {
    var range = CFRange(location: offset, length: 0)
    guard let asValue = AXValueCreate(.cfRange, &range) else { return }
    _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, asValue)
  }

  /// The caret's rectangle in accessibility coordinates, or nil when no answer is worth using.
  ///
  /// Three ranges are tried, because fields disagree about what they will measure: an empty range
  /// at the caret, the character after it, and the character before it. Each answer is checked
  /// rather than trusted — Slack replies to the first with a zero-sized rectangle at (0, 1117),
  /// which converts to the bottom-left corner of the main display and is where the panel went.
  static func caretRect(of element: AXUIElement) -> CGRect? {
    guard let range = selectedRange(element) else { return nil }

    let attempts = [
      CFRange(location: range.location, length: 0),
      CFRange(location: range.location, length: 1),
      CFRange(location: max(range.location - 1, 0), length: 1),
    ]

    for attempt in attempts {
      if let rect = bounds(element, for: attempt), isUsable(rect) { return rect }
    }
    return nil
  }

  /// A caret has height. Width may be zero — that is what a caret is — but a rectangle with no
  /// height at all is the field declining to answer.
  private static func isUsable(_ rect: CGRect) -> Bool {
    rect.height > 1
      && rect.origin.x.isFinite && rect.origin.y.isFinite
      && rect.width.isFinite && rect.height.isFinite
  }

  /// The text field's own rectangle on screen. Where an app cannot say where the caret is —
  /// Chromium generally cannot — this is a far better place to hang the panel than the mouse
  /// pointer, which may be anywhere at all.
  static func frame(of element: AXUIElement) -> CGRect? {
    guard
      let positionValue = asValue(attribute(element, kAXPositionAttribute)),
      let sizeValue = asValue(attribute(element, kAXSizeAttribute))
    else { return nil }

    var origin = CGPoint.zero
    var size = CGSize.zero
    guard
      AXValueGetValue(positionValue, .cgPoint, &origin),
      AXValueGetValue(sizeValue, .cgSize, &size)
    else { return nil }

    return CGRect(origin: origin, size: size)
  }

  // MARK: - plumbing

  private static func asValue(_ raw: CFTypeRef?) -> AXValue? {
    guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    return (raw as! AXValue)
  }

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
