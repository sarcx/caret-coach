import ApplicationServices
import AppKit
import CorrectionEngine

/// Watches the field you are typing in and reports the clause behind the caret once you pause.
///
/// Only the apps the writer named in `Settings` are watched, and within one of those only the
/// fields that hold prose.
@MainActor
final class LiveWatcher {
  struct Finding {
    let corrections: [Correction]
    /// The clause as checked, and where it sits in the field.
    let clause: ClauseWindow.Window
    let element: AXUIElement
    /// Screen rectangle of the caret, in accessibility coordinates.
    let caret: CGRect?
    /// The field's own rectangle, for apps that cannot say where the caret is.
    let field: CGRect?
    let app: String
  }

  var onFinding: ((Finding) -> Void)?
  var onNothing: (() -> Void)?

  private let checker = Checker()
  private let settings: Settings
  private let pause: Duration

  private var observer: AXObserver?
  private var observedPID: pid_t?
  private var watchedElement: AXUIElement?
  private var work: Task<Void, Never>?
  private var lastChecked = ""
  private var appName = ""

  init(settings: Settings, pause: Duration = .milliseconds(350)) {
    self.settings = settings
    self.pause = pause
  }

  /// The app being watched right now, or why it is not being watched. Shown in the menu, because
  /// silence is otherwise indistinguishable from a broken app.
  private(set) var state = "not watching"

  var isRunning: Bool { observer != nil || activationObserver != nil }
  private var activationObserver: NSObjectProtocol?

  func start() {
    guard activationObserver == nil else { return }

    activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
    ) { [weak self] notification in
      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      MainActor.assumeIsolated { self?.follow(app) }
    }

    follow(NSWorkspace.shared.frontmostApplication)
  }

  /// Re-reads the settings against whatever is in front, so an app added to the list starts being
  /// watched at once rather than after switching away from it and back.
  func reconsider() {
    guard activationObserver != nil else { return }
    follow(NSWorkspace.shared.frontmostApplication)
  }

  func stop() {
    if let activationObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
    }
    activationObserver = nil
    detach()
    work?.cancel()
    work = nil
    state = "not watching"
  }

  // MARK: - following the frontmost app

  private func follow(_ app: NSRunningApplication?) {
    detach()

    guard let app, let bundleID = app.bundleIdentifier else {
      state = "no app in front"
      return
    }
    guard settings.watches(bundleID) else {
      state = "\(app.localizedName ?? bundleID): not on the watched list"
      return
    }

    // Chromium and Electron only build an accessibility tree when asked. Worth asking before
    // registering for notifications that would otherwise never arrive.
    WatchPolicy.coaxAccessibility(from: app)

    var created: AXObserver?
    guard AXObserverCreate(app.processIdentifier, liveWatcherCallback, &created) == .success,
      let created
    else {
      state = "\(app.localizedName ?? bundleID): cannot be observed"
      return
    }

    observer = created
    observedPID = app.processIdentifier
    appName = app.localizedName ?? bundleID
    state = "watching \(appName)"

    let appElement = AXUIElementCreateApplication(app.processIdentifier)
    let refcon = Unmanaged.passUnretained(self).toOpaque()
    AXObserverAddNotification(
      created, appElement, kAXFocusedUIElementChangedNotification as CFString, refcon)

    CFRunLoopAddSource(
      CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)

    attachToFocusedElement()
  }

  private func detach() {
    if let observer {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
    observer = nil
    observedPID = nil
    watchedElement = nil
  }

  /// Value and selection notifications have to be registered on the text element itself, not on the
  /// application, so they are re-registered every time focus moves.
  private func attachToFocusedElement() {
    guard let observer, let pid = observedPID else { return }

    let appElement = AXUIElementCreateApplication(pid)
    var focused: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(
        appElement, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
      let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
    else { return }

    let element = (focused as! AXUIElement)
    watchedElement = element

    let refcon = Unmanaged.passUnretained(self).toOpaque()
    for notification in [kAXValueChangedNotification, kAXSelectedTextChangedNotification] {
      AXObserverAddNotification(observer, element, notification as CFString, refcon)
    }
  }

  // MARK: - reacting

  nonisolated func handle(_ notification: String) {
    MainActor.assumeIsolated {
      if notification == kAXFocusedUIElementChangedNotification {
        attachToFocusedElement()
      }
      scheduleCheck()
    }
  }

  /// Restarting the timer on every keystroke is the whole debounce: the check only runs once the
  /// typing stops, and an earlier one is dropped rather than raced.
  private func scheduleCheck() {
    work?.cancel()
    work = Task { [weak self] in
      guard let self else { return }
      try? await Task.sleep(for: self.pause)
      guard !Task.isCancelled else { return }
      await self.check()
    }
  }

  private func check() async {
    guard let element = watchedElement else { return }
    guard WatchPolicy.isWorthWatching(element) else { return }

    guard
      let text = FocusedText.value(of: element),
      let caret = FocusedText.caretOffset(of: element),
      let window = ClauseWindow.clause(in: text, caretAt: caret)
    else {
      onNothing?()
      return
    }

    guard window.text != lastChecked else { return }
    lastChecked = window.text

    // Nothing in this engine speaks anything but English, so a clause in another alphabet is left
    // alone rather than corrected badly. Silently, because switching keyboards is not a mistake to
    // be told about every time.
    guard Script.of(window.text) == .latin else {
      onNothing?()
      return
    }

    // Deliberately told it may be unfinished: this is a clause someone is in the middle of.
    guard
      let result = try? await checker.corrections(in: window.text, mayBeIncomplete: true),
      !result.corrections.isEmpty
    else {
      onNothing?()
      return
    }

    // Asking the model happens after the check, not inside it, so a suggestion that costs 13 ms
    // is never held up by one that costs 150.
    //
    // It gets the sentence as far as the caret, including the half-typed word the checker itself
    // ignores. Judging "whach me as i" leaves out exactly the context that makes "watch" obvious,
    // and this component is only worth having for its reading of the sentence.
    var corrections = result.corrections
    if settings.asksTheModel {
      let context = ClauseWindow.sentence(in: text, caretAt: caret) ?? window.text
      corrections = await checker.betterSpellings(for: corrections, in: context)
    }

    onFinding?(
      Finding(
        corrections: corrections,
        clause: window,
        element: element,
        caret: FocusedText.caretRect(of: element),
        field: FocusedText.frame(of: element),
        app: appName))
  }
}

/// AXObserver hands back a C function pointer, so the instance travels in the refcon.
private func liveWatcherCallback(
  _ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ refcon: UnsafeMutableRawPointer?
) {
  guard let refcon else { return }
  let watcher = Unmanaged<LiveWatcher>.fromOpaque(refcon).takeUnretainedValue()
  watcher.handle(notification as String)
}
