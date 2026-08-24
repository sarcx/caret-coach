import ApplicationServices
import AppKit
import CorrectionEngine

/// Watches the field you are typing in and reports the clause behind the caret once you pause.
///
/// Only the apps on the allow list are watched. Day one that is Notes alone — not a limitation of
/// the mechanism but a decision to earn each app rather than assume it.
@MainActor
final class LiveWatcher {
  struct Finding {
    let corrections: [Correction]
    /// The clause as checked, and where it sits in the field.
    let clause: ClauseWindow.Window
    let element: AXUIElement
    /// Screen rectangle of the caret, in accessibility coordinates.
    let caret: CGRect?
    let app: String
  }

  var onFinding: ((Finding) -> Void)?
  var onNothing: (() -> Void)?

  private let checker = Checker()
  private let allowedBundleIDs: Set<String>
  private let pause: Duration

  private var observer: AXObserver?
  private var observedPID: pid_t?
  private var watchedElement: AXUIElement?
  private var work: Task<Void, Never>?
  private var lastChecked = ""
  private var appName = ""

  init(allowing bundleIDs: Set<String> = ["com.apple.Notes"], pause: Duration = .milliseconds(350)) {
    allowedBundleIDs = bundleIDs
    self.pause = pause
  }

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

  func stop() {
    if let activationObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
    }
    activationObserver = nil
    detach()
    work?.cancel()
    work = nil
  }

  // MARK: - following the frontmost app

  private func follow(_ app: NSRunningApplication?) {
    detach()

    guard
      let app,
      let bundleID = app.bundleIdentifier,
      allowedBundleIDs.contains(bundleID)
    else { return }

    var created: AXObserver?
    guard AXObserverCreate(app.processIdentifier, liveWatcherCallback, &created) == .success,
      let created
    else { return }

    observer = created
    observedPID = app.processIdentifier
    appName = app.localizedName ?? bundleID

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
    guard !FocusedText.isSecure(element) else { return }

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

    // Deliberately told it may be unfinished: this is a clause someone is in the middle of.
    guard
      let result = try? await checker.corrections(in: window.text, mayBeIncomplete: true),
      !result.corrections.isEmpty
    else {
      onNothing?()
      return
    }

    onFinding?(
      Finding(
        corrections: result.corrections,
        clause: window,
        element: element,
        caret: FocusedText.caretRect(of: element),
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
