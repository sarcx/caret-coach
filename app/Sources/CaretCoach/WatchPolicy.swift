import ApplicationServices
import AppKit

/// Decides where live mode is welcome. Correcting a selection was always safe, because you asked
/// for it. Watching everything you type is not: a URL bar, a search box and a terminal are all
/// text fields, and none of them wants a proofreader.
enum WatchPolicy {
  /// Apps where prose is the exception. Code is not English, and a corrector nagging about a shell
  /// command or a variable name is worse than useless.
  static let deniedApps: Set<String> = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "com.mitchellh.ghostty",
    "com.cmuxterm.app",
    "com.apple.dt.Xcode",
    "com.microsoft.VSCode",
    "com.todesktop.230313mzl4w4u92",  // Cursor
    "com.jetbrains.intellij",
    "com.sublimetext.4",
    "com.1password.1password",
    "com.apple.keychainaccess",
    "com.apple.Passwords",
  ]

  /// Chromium and Electron build their accessibility tree only when something asks for it. This is
  /// the documented request; it is refused as often as it is honoured, so the result is ignored and
  /// the app is tried either way.
  static let needsCoaxing: Set<String> = [
    "com.brave.Browser",
    "com.google.Chrome",
    "com.microsoft.edgemac",
    "com.tinyspeck.slackmacgap",
    "com.hnc.Discord",
    "notion.id",
    "md.obsidian",
  ]

  static func shouldWatch(_ app: NSRunningApplication) -> Bool {
    guard let bundleID = app.bundleIdentifier else { return false }
    return !deniedApps.contains(bundleID)
  }

  static func coaxAccessibility(from app: NSRunningApplication) {
    guard let bundleID = app.bundleIdentifier, needsCoaxing.contains(bundleID) else { return }
    let element = AXUIElementCreateApplication(app.processIdentifier)
    _ = AXUIElementSetAttributeValue(
      element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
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
