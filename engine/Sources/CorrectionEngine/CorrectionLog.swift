import Foundation

/// Every correction you accepted, kept locally, so the mistakes you repeat become visible.
///
/// This is the part Apple's Writing Tools will never do, and the reason to build this rather than
/// reach for Proofread. It only works because findings arrive with a rule identifier: counting them
/// is a query, not a guess about what two corrections have in common.
public struct CorrectionLog: Sendable {
  public struct Entry: Codable, Sendable {
    public let at: Date
    public let ruleID: String
    public let kind: String
    public let original: String
    public let replacement: String
    public let rule: String
    public let app: String
  }

  /// One mistake, and how often you made it.
  public struct Tally: Sendable {
    public let ruleID: String
    public let count: Int
    /// The most recent example, so the summary shows your own words back to you.
    public let example: Entry
  }

  private let file: URL

  public init(file: URL? = nil) {
    self.file = file ?? CorrectionLog.defaultFile
  }

  public static var defaultFile: URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appending(path: "CaretCoach/corrections.jsonl")
  }

  /// One JSON object per line, appended. A format that survives a crash mid-write, that can be read
  /// with any tool, and that you can delete with `rm` when you want it gone.
  public func record(_ correction: Correction, in app: String, at date: Date = Date()) {
    guard let ruleID = correction.ruleID else { return }

    let entry = Entry(
      at: date, ruleID: ruleID, kind: correction.kind.slug, original: correction.original,
      replacement: correction.replacement, rule: correction.rule, app: app)

    guard var line = try? JSONEncoder().encode(entry) else { return }
    line.append(0x0A)

    let directory = file.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    if let handle = try? FileHandle(forWritingTo: file) {
      defer { try? handle.close() }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: line)
    } else {
      try? line.write(to: file)
    }
  }

  public func entries(since: Date) -> [Entry] {
    guard let contents = try? String(contentsOf: file, encoding: .utf8) else { return [] }
    let decoder = JSONDecoder()

    return contents
      .split(separator: "\n")
      .compactMap { try? decoder.decode(Entry.self, from: Data($0.utf8)) }
      .filter { $0.at >= since }
  }

  /// Grouped by rule, most repeated first. Ties are broken by recency, so a summary of a quiet week
  /// still leads with what you did last.
  public func tallies(since: Date) -> [Tally] {
    Dictionary(grouping: entries(since: since), by: \.ruleID)
      .compactMap { ruleID, entries in
        guard let latest = entries.max(by: { $0.at < $1.at }) else { return nil }
        return Tally(ruleID: ruleID, count: entries.count, example: latest)
      }
      .sorted {
        $0.count == $1.count ? $0.example.at > $1.example.at : $0.count > $1.count
      }
  }
}
