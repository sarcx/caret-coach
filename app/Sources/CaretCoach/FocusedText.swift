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

  // MARK: - plumbing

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
