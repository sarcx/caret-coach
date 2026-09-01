import AppKit

/// One app the writer asked to have watched.
///
/// The name is stored next to the identifier rather than looked up when needed, so the list still
/// reads properly when the app is not running — or has been deleted since.
struct WatchedApp: Codable, Equatable, Sendable {
  let bundleID: String
  let name: String
}

/// What the writer chose, kept in `UserDefaults`.
///
/// The choices outlive a rebuild because they are filed under the bundle identifier, and the bundle
/// script signs every build with the same one. Nothing here is passed on the command line or
/// compiled in: a setting you have to rebuild to change is not a setting.
@MainActor
final class Settings {
  private enum Key {
    static let watchedApps = "watchedApps"
    static let watchesAsYouType = "watchesAsYouType"
    static let recordsAccepted = "recordsAccepted"
    static let asksTheModel = "asksTheModel"
  }

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults

    // Registered rather than read with a fallback, because `bool(forKey:)` answers false both for
    // "turned off" and for "never asked". A setting that is on until you say otherwise has to tell
    // those two apart.
    defaults.register(defaults: [
      Key.watchesAsYouType: true, Key.recordsAccepted: true, Key.asksTheModel: true,
    ])

    // Seeded once, then the writer's. An allow list that starts empty means the app watches
    // nothing on first run, which reads as broken rather than as unconfigured.
    if defaults.data(forKey: Key.watchedApps) == nil {
      watchedApps = Self.installedDefaults
    }
  }

  /// Whether the clause behind the caret is checked as you type. On unless it is turned off:
  /// correcting as you write is what the app is for, and an app that does nothing until you find
  /// the switch makes a poor first impression.
  var watchesAsYouType: Bool {
    get { defaults.bool(forKey: Key.watchesAsYouType) }
    set { defaults.set(newValue, forKey: Key.watchesAsYouType) }
  }

  /// Whether an accepted correction is written to the log that "This week's mistakes" reads. On
  /// unless it is turned off: the record is the point of the app, but it is a record of your own
  /// writing, so it has to be refusable.
  var recordsAccepted: Bool {
    get { defaults.bool(forKey: Key.recordsAccepted) }
    set { defaults.set(newValue, forKey: Key.recordsAccepted) }
  }

  /// Whether misspellings get a second opinion from the on-device model.
  ///
  /// On by default, which took two reversals to arrive at. Asked to pick a word it scored 6 of 8
  /// and missed the cases that mattered, so it was left off. Asked instead which *sentence* makes
  /// sense — a different question, and the one a language model is built for — it scores 7 of 8 and
  /// gets both hard cases, for 138 ms on misspellings alone.
  var asksTheModel: Bool {
    get { defaults.bool(forKey: Key.asksTheModel) }
    set { defaults.set(newValue, forKey: Key.asksTheModel) }
  }

  /// The apps watched as you type, and no others.
  ///
  /// An allow list rather than a deny list. A URL bar, a search box and a terminal are all text
  /// fields, and there is no end to the list of places a proofreader is unwelcome — so the writer
  /// names the few places it is.
  var watchedApps: [WatchedApp] {
    get {
      guard let data = defaults.data(forKey: Key.watchedApps) else { return [] }
      return (try? JSONDecoder().decode([WatchedApp].self, from: data)) ?? []
    }
    set {
      let sorted = newValue.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      guard let data = try? JSONEncoder().encode(sorted) else { return }
      defaults.set(data, forKey: Key.watchedApps)
    }
  }

  func watches(_ bundleID: String) -> Bool {
    watchedApps.contains { $0.bundleID == bundleID }
  }

  func watch(_ app: WatchedApp) {
    guard !watches(app.bundleID) else { return }
    watchedApps += [app]
  }

  func stopWatching(_ bundleID: String) {
    watchedApps = watchedApps.filter { $0.bundleID != bundleID }
  }

  /// Where prose usually gets written. Only what the machine actually has is seeded — a list naming
  /// three apps you do not own is worse than a short one.
  private static let candidates = [
    "com.apple.Notes", "com.apple.mail", "com.apple.MobileSMS", "com.apple.TextEdit",
    "com.tinyspeck.slackmacgap", "notion.id", "md.obsidian", "net.shinyfrog.bear",
  ]

  private static var installedDefaults: [WatchedApp] {
    candidates.compactMap(installed)
  }

  static func installed(_ bundleID: String) -> WatchedApp? {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
      return nil
    }
    return WatchedApp(bundleID: bundleID, name: name(at: url))
  }

  /// The app's own name, read from the copy on disk. The file name is the last resort, and it is a
  /// poor one — plenty of apps ship under a name nobody calls them.
  static func name(at url: URL) -> String {
    let info = Bundle(url: url)?.infoDictionary
    let declared = info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String
    return declared ?? url.deletingPathExtension().lastPathComponent
  }
}
