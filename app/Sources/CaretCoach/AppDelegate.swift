import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CorrectionEngine
import UniformTypeIdentifiers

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
  private let log = CorrectionLog()
  private let settings = Settings()
  private lazy var watcher = LiveWatcher(settings: settings)

  private var correctHotkey: Hotkey?
  private var reportHotkey: Hotkey?
  private var acceptHotkey: Hotkey?
  private var dismissHotkey: Hotkey?
  private var choiceHotkeys: [Hotkey] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    rebuildMenu()

    panel.onClose = { [weak self] in self?.releaseAcceptHotkeys() }
    panel.onShow = { [weak self] in self?.installDismissHotkey() }

    if !FocusedText.isPermitted {
      FocusedText.requestPermission()
    }

    correctHotkey = Hotkey(key: kVK_ANSI_G, modifiers: optionKey | cmdKey) { [weak self] in
      self?.correctSelection()
    }

    // A hotkey rather than a menu item: opening the status menu moves focus to the menu, so the
    // field we want to describe would no longer be the focused one.
    reportHotkey = Hotkey(key: kVK_ANSI_R, modifiers: optionKey | cmdKey) { [weak self] in
      self?.reportFocus()
    }

    watcher.onFinding = { [weak self] finding in self?.present(finding) }

    // Last, because the watcher must not start reporting findings before there is something to
    // report them to.
    applyWatchSetting()
  }

  /// ✎ when idle, ✎● while watching, and ✎! when a hotkey could not be claimed. The trouble wins:
  /// it is the one that needs doing something about.
  private var statusTitle: String {
    if hotkeyTrouble != nil { return "✎!" }
    return settings.watchesAsYouType ? "✎●" : "✎"
  }

  /// Registration fails silently when another app already owns the combination, which is worth
  /// saying out loud rather than leaving the key looking broken.
  private var hotkeyTrouble: String? {
    switch (correctHotkey == nil, reportHotkey == nil) {
    case (true, true): "⌥⌘G and ⌥⌘R are both taken by another app"
    case (true, false): "⌥⌘G is taken by another app"
    case (false, true): "⌥⌘R is taken by another app"
    case (false, false): nil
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

    if let hotkeyTrouble {
      menu.addItem(withTitle: hotkeyTrouble, action: nil, keyEquivalent: "")
    }

    menu.addItem(.separator())

    menu.addItem(withTitle: watcher.state, action: nil, keyEquivalent: "")

    menu.addItem(withTitle: "Correct selection   ⌥⌘G", action: #selector(correctSelection), keyEquivalent: "")
      .target = self
    menu.addItem(withTitle: "Report focused field   ⌥⌘R", action: #selector(reportFocus), keyEquivalent: "")
      .target = self

    menu.addItem(.separator())
    menu.addItem(withTitle: "This week's mistakes", action: #selector(showWeek), keyEquivalent: "")
      .target = self

    menu.addItem(.separator())
    let settingsItem = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
    settingsItem.submenu = settingsSubmenu()
    menu.addItem(settingsItem)

    menu.addItem(.separator())
    menu.addItem(withTitle: "Quit Caret Coach", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

    statusItem.menu = menu
  }

  private func settingsSubmenu() -> NSMenu {
    let menu = NSMenu()

    let watchItem = NSMenuItem(
      title: "Watch as I type", action: #selector(toggleWatching), keyEquivalent: "")
    watchItem.target = self
    watchItem.state = settings.watchesAsYouType ? .on : .off
    menu.addItem(watchItem)

    let recordItem = NSMenuItem(
      title: "Record what I accept", action: #selector(toggleRecording), keyEquivalent: "")
    recordItem.target = self
    recordItem.state = settings.recordsAccepted ? .on : .off
    menu.addItem(recordItem)

    let oracleItem = NSMenuItem(
      title: "Ask the model about misspellings", action: #selector(toggleOracle), keyEquivalent: "")
    oracleItem.target = self
    oracleItem.state = settings.asksTheModel ? .on : .off
    menu.addItem(oracleItem)

    menu.addItem(.separator())

    let appsItem = NSMenuItem(title: "Watched apps", action: nil, keyEquivalent: "")
    appsItem.submenu = watchedAppsSubmenu()
    menu.addItem(appsItem)

    menu.addItem(withTitle: "Add an app…", action: #selector(addWatchedApps), keyEquivalent: "")
      .target = self

    return menu
  }

  private func watchedAppsSubmenu() -> NSMenu {
    let menu = NSMenu()
    let apps = settings.watchedApps

    guard !apps.isEmpty else {
      menu.addItem(
        withTitle: "None — nothing is watched as you type", action: nil, keyEquivalent: "")
      return menu
    }

    for app in apps {
      let item = NSMenuItem(
        title: app.name, action: #selector(stopWatchingApp(_:)), keyEquivalent: "")
      item.target = self
      item.state = .on
      // The identifier travels on the item rather than being looked up from the title, which two
      // apps are free to share.
      item.representedObject = app.bundleID
      menu.addItem(item)
    }

    menu.addItem(.separator())
    menu.addItem(withTitle: "Click one to stop watching it", action: nil, keyEquivalent: "")
    return menu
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

  @objc private func toggleOracle() {
    settings.asksTheModel.toggle()
    rebuildMenu()
  }

  @objc private func toggleRecording() {
    settings.recordsAccepted.toggle()
    rebuildMenu()
  }

  @objc private func stopWatchingApp(_ item: NSMenuItem) {
    guard let bundleID = item.representedObject as? String else { return }
    settings.stopWatching(bundleID)
    watcher.reconsider()
    rebuildMenu()
  }

  /// Choosing the app on disk rather than from the list of what is running: the app you want to
  /// write in is not necessarily open when you go looking for this setting.
  @objc private func addWatchedApps() {
    // A menu-bar app is never the active one, and an open panel from an inactive app opens behind
    // whatever you were using.
    NSApp.activate()

    let picker = NSOpenPanel()
    picker.message = "Choose the apps to watch as you type."
    picker.prompt = "Watch"
    picker.directoryURL = URL(filePath: "/Applications")
    picker.allowedContentTypes = [.application]
    picker.allowsMultipleSelection = true
    picker.canChooseDirectories = false

    guard picker.runModal() == .OK else { return }

    var unreadable: [String] = []
    for url in picker.urls {
      guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
        unreadable.append(Settings.name(at: url))
        continue
      }
      settings.watch(WatchedApp(bundleID: bundleID, name: Settings.name(at: url)))
    }

    watcher.reconsider()
    rebuildMenu()

    // An app with no bundle identifier cannot be recognised when it comes to the front, so adding
    // it would put a line in the list that never does anything.
    if !unreadable.isEmpty {
      panel.showMessage(
        "\(unreadable.joined(separator: ", ")) could not be added: macOS reports no identifier for it.")
    }
  }

  @objc private func toggleWatching() {
    settings.watchesAsYouType.toggle()
    applyWatchSetting()
  }

  /// Brings the watcher into line with the setting, whether it was just changed or restored from
  /// the last run.
  private func applyWatchSetting() {
    if settings.watchesAsYouType {
      watcher.start()
    } else {
      watcher.stop()
      panel.close()
    }
    statusItem.button?.title = statusTitle
    rebuildMenu()
  }

  // MARK: - the field report

  @objc private func reportFocus() {
    panel.showMessage(focusReport())
  }

  private func focusReport() -> String {
    guard let found = FocusedText.describeFocus() else { return "Nothing is focused." }

    let caret = found.caretOnScreen.map {
      "at \(Int($0.origin.x)), \(Int($0.origin.y))  \(Int($0.width))×\(Int($0.height))"
    } ?? "NOT AVAILABLE"

    let field = found.fieldOnScreen.map {
      "at \(Int($0.origin.x)), \(Int($0.origin.y))  \(Int($0.width))×\(Int($0.height))"
    } ?? "NOT AVAILABLE"

    let displays = NSScreen.screens.map {
      "\(Int($0.frame.origin.x)),\(Int($0.frame.origin.y)) \(Int($0.frame.width))×\(Int($0.frame.height))"
    }
    let atOrigin = NSScreen.screens.first(where: { $0.frame.origin == .zero }) != nil

    return """
      \(found.app) — \(found.role)\(found.subrole.map { " / \($0)" } ?? "")
      text: \(found.characters.map { "\($0) chars" } ?? "not readable")
      caret range: \(found.caretRange.map { "\($0.location), length \($0.length)" } ?? "not readable")
      caret on screen: \(caret)
      field on screen: \(field)
      writable: \(found.writable ? "yes" : "no")
      displays: \(displays.joined(separator: "  |  "))
      one at origin: \(atOrigin ? "yes" : "NO — that breaks the flip")
      """
  }

  // MARK: - correcting a selection, on request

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
    } catch FocusedText.Trouble.nothingSelected {
      // Nothing selected is the moment the field report is worth reading, so it comes with one
      // rather than needing a separate hotkey.
      panel.showMessage("Select some text, then press ⌥⌘G.\n\n" + focusReport())
      return
    } catch FocusedText.Trouble.selectionUnavailable(let app, let role) {
      panel.showMessage(
        "\(app) does not expose the text in its \(role), so Caret Coach cannot read it.")
      return
    } catch {
      panel.showMessage("No text field is focused. Click into one first.")
      return
    }

    Task { await check(selection) }
  }

  private func check(_ selection: (text: String, element: AXUIElement, app: String)) async {
    // Said out loud here, unlike in live mode: you pressed the key and asked, so silence would read
    // as the app being broken.
    switch Script.of(selection.text) {
    case .cyrillic:
      panel.showMessage("That is Cyrillic. Caret Coach only checks English.")
      return
    case .other:
      panel.showMessage("That is not written in the Latin alphabet. Caret Coach only checks English.")
      return
    case .wordless:
      panel.showMessage("There are no words in that to check.")
      return
    case .latin:
      break
    }

    let result: CorrectionResult
    do {
      // Selected text is deliberate, so it is judged as written rather than as a half-typed clause.
      result = try await checker.corrections(in: selection.text, mayBeIncomplete: false)
    } catch LanguageToolChecker.Trouble.serverNotRunning {
      panel.showMessage("The checker is not running. Start it with: brew services start languagetool")
      return
    } catch {
      panel.showMessage("The checker did not answer.")
      return
    }

    guard !result.corrections.isEmpty else {
      panel.showMessage("Nothing wrong with that.")
      return
    }

    panel.onChoose = { [weak self] index in
      let chosen = result.corrections.map { correction in
        Correction(
          original: correction.original, replacement: Self.wording(correction, index),
          rule: correction.rule, kind: correction.kind, ruleID: correction.ruleID,
          offset: correction.offset, length: correction.length)
      }
      self?.write(Self.apply(chosen, to: selection.text), over: selection)
      for correction in chosen { self?.record(correction, in: selection.app) }
      self?.releaseAcceptHotkeys()
    }

    let corrected = Self.apply(result.corrections, to: selection.text)
    panel.show(corrections: result.corrections, caret: nil) { [weak self] in
      self?.write(corrected, over: selection)
      // Only what you accepted is recorded. A suggestion you waved away is not a mistake you agree
      // you made, and counting it would teach you the wrong lesson.
      for correction in result.corrections {
        self?.record(correction, in: selection.app)
      }
      self?.releaseAcceptHotkeys()
    }
    installAcceptHotkeys()
  }

  /// Writes over what you selected, pasting instead where the app refuses to be written to, and
  /// saying so if neither works.
  private func write(
    _ text: String, over selection: (text: String, element: AXUIElement, app: String)
  ) {
    do {
      try FocusedText.replaceSelection(in: selection.element, with: text)
    } catch {
      do {
        try FocusedText.pasteOverSelection(with: text)
      } catch {
        panel.showMessage("\(selection.app) would not let the text be changed.")
      }
    }
  }

  /// Writes an accepted correction to the log, unless the writer turned that off. Corrections are
  /// accepted in three places, so the check belongs here rather than at each of them.
  private func record(_ correction: Correction, in app: String) {
    guard settings.recordsAccepted else { return }
    log.record(correction, in: app)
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
      characters.replaceSubrange(
        correction.offset..<(correction.offset + correction.length),
        with: Array(correction.replacement.utf16))
    }
    return String(decoding: characters, as: UTF16.self)
  }

  // MARK: - correcting as you type

  private func present(_ finding: LiveWatcher.Finding) {
    panel.onChoose = { [weak self] index in
      self?.applyLive(finding, choosing: index)
      self?.releaseAcceptHotkeys()
    }
    panel.show(corrections: finding.corrections, caret: finding.caret, field: finding.field) {
      [weak self] in
      self?.applyLive(finding, choosing: 0)
      self?.releaseAcceptHotkeys()
    }
    installAcceptHotkeys()
  }

  /// Each span is replaced in place, back to front, and only after checking that the words still
  /// sit where they did — you may have carried on typing since the suggestion appeared.
  ///
  /// The caret goes back where it was. Replacing a span leaves the caret at the end of it, which
  /// throws you back into the middle of a sentence you had already typed past — so the position is
  /// noted first and carried through every replacement.
  private func applyLive(_ finding: LiveWatcher.Finding, choosing index: Int) {
    var moved = 0
    var refused = 0
    var applied = 0
    var pasted = false
    let before = FocusedText.value(of: finding.element)
    var caret = FocusedText.caretOffset(of: finding.element)

    for correction in finding.corrections.sorted(by: { $0.offset > $1.offset }) {
      let start = finding.clause.offset + correction.offset
      guard
        let current = FocusedText.value(of: finding.element),
        FocusedText.text(in: current, at: start, length: correction.length) == correction.original
      else {
        moved += 1
        continue
      }

      let wording = Self.wording(correction, index)
      do {
        let how = try FocusedText.replace(
          in: finding.element, offset: start, length: correction.length, with: wording)
        if how == .pasted { pasted = true }
        applied += 1
        // Safe to keep applying to the running value: the spans are taken back to front, so every
        // span still to come sits before this one and its offset has not moved.
        caret = caret.map {
          Caret.moved($0, whenReplacing: start, correction.length, with: wording)
        }
        record(correction, in: finding.app)
      } catch {
        refused += 1
      }
    }

    let restoreCaret = {
      guard applied > 0, let caret else { return }
      FocusedText.moveCaret(in: finding.element, to: caret)
    }

    // A paste is a keystroke sent into another app, and nothing reports whether it landed. The only
    // way to know is to look at the text a moment later.
    if pasted {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
        guard FocusedText.value(of: finding.element) == before else {
          // Moving the caret any earlier than this would only have the arriving paste move it
          // again.
          restoreCaret()
          return
        }
        self?.panel.showMessage("\(finding.app) would not accept the change.")
      }
    } else {
      restoreCaret()
    }

    // Saying nothing when a correction did not land is the worst of the options: it looks like the
    // keystroke was not registered at all.
    if refused > 0 {
      panel.showMessage("\(finding.app) would not let the text be changed.")
    } else if moved > 0, moved == finding.corrections.count {
      panel.showMessage("The text moved while the suggestion was up, so nothing was changed.")
    }
  }

  // MARK: - what you keep getting wrong

  @objc private func showWeek() {
    let since = Date().addingTimeInterval(-7 * 24 * 60 * 60)
    let tallies = log.tallies(since: since)

    guard !tallies.isEmpty else {
      panel.showMessage("Nothing recorded in the last week.")
      return
    }

    let lines = tallies.prefix(8).map { tally in
      let times = tally.count == 1 ? "once" : "\(tally.count)×"
      return "\(padded(times, 5)) \(tally.example.original) → \(tally.example.replacement)\n"
        + "      \(tally.example.rule)"
    }

    panel.showMessage("This week\n\n" + lines.joined(separator: "\n"))
  }

  private func padded(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
  }

  // MARK: - the keys the panel borrows

  /// ⌥⏎ and ⌥1–⌥5 belong to the app only while a suggestion is up, so they are never taken away from
  /// whatever you are typing in.
  private func installAcceptHotkeys() {
    guard acceptHotkey == nil else { return }
    acceptHotkey = Hotkey(key: kVK_Return, modifiers: optionKey) { [weak self] in
      self?.panel.acceptFromHotkey()
    }

    // Option and a digit, not a bare digit: while the panel is up you are still typing, and a
    // plain "2" has to remain a "2".
    // Five, to match the five wordings the panel can show.
    for (index, key) in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5].enumerated() {
      let hotkey = Hotkey(
        key: key, modifiers: optionKey,
        action: { [weak self] in self?.panel.chooseFromHotkey(index) })
      if let hotkey { choiceHotkeys.append(hotkey) }
    }
  }

  /// Esc is claimed for anything the panel shows, not only suggestions: a message has no other way
  /// to be closed.
  private func installDismissHotkey() {
    guard dismissHotkey == nil else { return }
    dismissHotkey = Hotkey(key: kVK_Escape, modifiers: 0) { [weak self] in
      self?.panel.close()
    }
  }

  private func releaseAcceptHotkeys() {
    acceptHotkey?.stop()
    dismissHotkey?.stop()
    choiceHotkeys.forEach { $0.stop() }
    acceptHotkey = nil
    dismissHotkey = nil
    choiceHotkeys = []
  }

  /// The wording the writer picked: index 0 is the suggestion shown, then its alternatives.
  private static func wording(_ correction: Correction, _ index: Int) -> String {
    guard index > 0 else { return correction.replacement }
    guard index - 1 < correction.alternatives.count else { return correction.replacement }
    return correction.alternatives[index - 1]
  }
}
