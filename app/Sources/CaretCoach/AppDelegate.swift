import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CorrectionEngine

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
  }

  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let checker = Checker()
  private let panel = CorrectionPanel()

  private var correctHotkey: Hotkey?
  private var acceptHotkey: Hotkey?
  private var dismissHotkey: Hotkey?

  /// Set while a suggestion is on screen, so accepting knows what to write and where.
  private var pending: (element: AXUIElement, corrected: String)?

  func applicationDidFinishLaunching(_ notification: Notification) {
    statusItem.button?.title = "✎"
    rebuildMenu()

    panel.onClose = { [weak self] in
      self?.pending = nil
      self?.releaseAcceptHotkeys()
    }

    if !FocusedText.isPermitted {
      FocusedText.requestPermission()
    }

    correctHotkey = Hotkey(key: kVK_ANSI_G, modifiers: optionKey | cmdKey) { [weak self] in
      self?.correctSelection()
    }
    if correctHotkey == nil {
      statusItem.button?.title = "✎!"
    }
  }

  // MARK: - the menu

  private func rebuildMenu() {
    let menu = NSMenu()
    let permission = FocusedText.isPermitted
      ? "Accessibility: granted"
      : "Accessibility: not granted — click to open Settings"

    let permissionItem = NSMenuItem(
      title: permission, action: #selector(openAccessibilitySettings), keyEquivalent: "")
    permissionItem.target = self
    menu.addItem(permissionItem)

    menu.addItem(.separator())
    menu.addItem(withTitle: "Correct selection   ⌥⌘G", action: #selector(correctSelection), keyEquivalent: "")
      .target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: "Quit Caret Coach", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

    statusItem.menu = menu
  }

  @objc private func openAccessibilitySettings() {
    if FocusedText.isPermitted {
      rebuildMenu()
      return
    }
    FocusedText.requestPermission()
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
  }

  // MARK: - correcting

  @objc private func correctSelection() {
    rebuildMenu()

    guard FocusedText.isPermitted else {
      panel.showMessage("Caret Coach needs Accessibility permission to read the text you selected.")
      return
    }

    let selection: (text: String, element: AXUIElement, app: String)
    do {
      selection = try FocusedText.selection()
    } catch FocusedText.Trouble.secureField {
      panel.showMessage("That is a password field. Caret Coach does not read those.")
      return
    } catch FocusedText.Trouble.nothingSelected(let app) {
      panel.showMessage("Nothing is selected in \(app). Select some text, then press ⌥⌘G.")
      return
    } catch FocusedText.Trouble.selectionUnavailable(let app, let role) {
      panel.showMessage(
        "\(app) does not expose the text in its \(role), so Caret Coach cannot read it. "
          + "This is the limit the plan expected for apps that are not native text views.")
      return
    } catch {
      panel.showMessage("No text field is focused. Click into one first.")
      return
    }

    Task { await check(selection) }
  }

  private func check(_ selection: (text: String, element: AXUIElement, app: String)) async {
    let result: CorrectionResult
    do {
      // Selected text is deliberate, so it is judged as written rather than as a half-typed clause.
      result = try await checker.corrections(in: selection.text, mayBeIncomplete: false)
    } catch LanguageToolChecker.Trouble.serverNotRunning {
      await MainActor.run {
        panel.showMessage("The checker is not running. Start it with: brew services start languagetool")
      }
      return
    } catch {
      await MainActor.run { panel.showMessage("The checker did not answer.") }
      return
    }

    await MainActor.run { present(result, for: selection) }
  }

  @MainActor
  private func present(
    _ result: CorrectionResult, for selection: (text: String, element: AXUIElement, app: String)
  ) {
    guard !result.corrections.isEmpty else {
      panel.showMessage("Nothing wrong with that.")
      return
    }

    let corrected = Self.apply(result.corrections, to: selection.text)
    pending = (selection.element, corrected)

    panel.show(corrections: result.corrections, in: selection.text) { [weak self] in
      self?.acceptPending()
    }
    installAcceptHotkeys()
  }

  /// Applies the corrections back to front, so replacing one span cannot shift the offsets of the
  /// spans that have not been applied yet.
  static func apply(_ corrections: [Correction], to text: String) -> String {
    var characters = Array(text.utf16)
    for correction in corrections.sorted(by: { $0.offset > $1.offset }) {
      guard
        correction.offset >= 0,
        correction.offset + correction.length <= characters.count
      else { continue }
      let replacement = Array(correction.replacement.utf16)
      characters.replaceSubrange(
        correction.offset..<(correction.offset + correction.length), with: replacement)
    }
    return String(decoding: characters, as: UTF16.self)
  }

  private func acceptPending() {
    guard let pending else { return }
    try? FocusedText.replaceSelection(in: pending.element, with: pending.corrected)
    self.pending = nil
    releaseAcceptHotkeys()
  }

  /// ⌥⏎ and esc belong to the app only while the panel is up, so they are never taken away from
  /// whatever you are typing in.
  private func installAcceptHotkeys() {
    acceptHotkey = Hotkey(key: kVK_Return, modifiers: optionKey) { [weak self] in
      self?.panel.acceptFromHotkey()
    }
    dismissHotkey = Hotkey(key: kVK_Escape, modifiers: 0) { [weak self] in
      self?.pending = nil
      self?.panel.close()
      self?.releaseAcceptHotkeys()
    }
  }

  private func releaseAcceptHotkeys() {
    acceptHotkey?.stop()
    dismissHotkey?.stop()
    acceptHotkey = nil
    dismissHotkey = nil
  }
}
