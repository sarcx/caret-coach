import ApplicationServices
import AppKit

/// Decides whether a particular field is somewhere a proofreader is welcome.
///
/// Which apps get watched at all is the writer's choice and lives in `Settings`. This is the filter
/// that runs inside an app they did choose: a URL bar, a search box and a password field are all
/// text fields, and being asked to watch Slack is not being asked to watch its search box.
enum WatchPolicy {
  /// Chromium and Electron build their accessibility tree only when something asks for it. Asked of
  /// every app rather than of a list of the ones known to need it: the request means nothing to a
  /// native app and is ignored there, and a hardcoded list could never keep up with what the writer
  /// adds.
  static func coaxAccessibility(from app: NSRunningApplication) {
    let element = AXUIElementCreateApplication(app.processIdentifier)
    _ = AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
  }

  /// Whether this particular field is somewhere prose gets written.
  static func isWorthWatching(_ element: AXUIElement) -> Bool {
    guard !FocusedText.isSecure(element) else { return false }

    let role = attribute(element, kAXRoleAttribute) as? String
    let subrole = attribute(element, kAXSubroleAttribute) as? String

    // A search field is never prose, whatever app it belongs to.
    if subrole == kAXSearchFieldSubrole { return false }

    // Chromium's address bar is a plain text field whose description gives it away. Same for the
    // one-line filters and search boxes that fill every app.
    let description = (attribute(element, kAXRoleDescriptionAttribute) as? String)?.lowercased() ?? ""
    if description.contains("search") || description.contains("address") { return false }

    // Multi-line areas are where prose lives. A single-line field might be a message box or might
    // be a form entry, so it has to earn it by holding a sentence's worth of text.
    if role == kAXTextAreaRole { return true }
    if role == kAXTextFieldRole {
      let text = FocusedText.value(of: element) ?? ""
      return text.count >= 25
    }
    return false
  }

  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }
}
