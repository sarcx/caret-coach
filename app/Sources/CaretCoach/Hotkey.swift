import Carbon.HIToolbox
import AppKit

/// A system-wide hotkey. `RegisterEventHotKey` rather than a global event monitor, because a
/// monitor only watches the keystroke — it cannot stop the app underneath also acting on it.
///
/// Main actor throughout: Carbon delivers hot-key events on the main event dispatcher, and the
/// registry below is only ever touched from there.
@MainActor
final class Hotkey {
  private var reference: EventHotKeyRef?
  private static var handlers: [UInt32: () -> Void] = [:]
  private static var nextID: UInt32 = 1
  private static var installedHandler = false
  private let id: UInt32

  /// - Parameters:
  ///   - key: a virtual key code, e.g. `kVK_ANSI_G`.
  ///   - modifiers: Carbon modifier mask, e.g. `optionKey | cmdKey`.
  init?(key: Int, modifiers: Int, action: @escaping () -> Void) {
    id = Hotkey.nextID
    Hotkey.nextID += 1
    Hotkey.handlers[id] = action
    Hotkey.installHandlerIfNeeded()

    let hotKeyID = EventHotKeyID(signature: OSType(0x4343_4348), id: id)  // 'CCCH'
    let status = RegisterEventHotKey(
      UInt32(key), UInt32(modifiers), hotKeyID, GetEventDispatcherTarget(), 0, &reference)

    guard status == noErr else {
      Hotkey.handlers[id] = nil
      return nil
    }
  }

  /// Call this to give the key back. `deinit` cannot do it: the registry is main-actor state and a
  /// deinitialiser runs outside the actor, so dropping the last reference alone would leave the
  /// action behind and grow the registry for as long as the app runs.
  func stop() {
    if let reference {
      UnregisterEventHotKey(reference)
      self.reference = nil
    }
    Hotkey.handlers[id] = nil
  }

  // No deinit: a nonisolated deinitialiser may not touch this class's state at all under Swift 6,
  // so releasing the key has to be a deliberate call rather than a side effect of going out of
  // scope. Every registration site pairs with a `stop()`.

  private static func installHandlerIfNeeded() {
    guard !installedHandler else { return }
    installedHandler = true

    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

    InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, event, _ -> OSStatus in
        var pressed = EventHotKeyID()
        let read = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
          nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
        guard read == noErr else { return read }

        // Carbon calls this on the main thread; the compiler cannot see that from a C callback.
        MainActor.assumeIsolated { Hotkey.handlers[pressed.id]?() }
        return noErr
      },
      1, &type, nil, nil)
  }
}
