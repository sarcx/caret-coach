import Foundation

/// What the app actually calls: LanguageTool for broad coverage, plus the personal rules for the
/// mistakes it does not know about. LanguageTool wins any overlap, because its explanations have
/// been read by more people than ours have.
public struct Checker: Sendable {
  private let languageTool: LanguageToolChecker
  private let personal = PersonalRules()

  /// Words this writer uses that are not misspellings. LanguageTool's speller flags product and
  /// repo names, so “Qonto” comes back as “Onto”.
  public var dictionary: Set<String>

  public init(port: Int = 8081, dictionary: Set<String> = Checker.defaultDictionary) {
    languageTool = LanguageToolChecker(port: port)
    self.dictionary = dictionary
  }

  public static let defaultDictionary: Set<String> = [
    "qonto", "codegen", "dext", "sidekiq", "anycable", "graphql", "rubocop", "rspec", "sonto",
  ]

  public func corrections(in text: String, mayBeIncomplete: Bool) async throws -> CorrectionResult {
    let fromRules = try await languageTool.corrections(in: text, mayBeIncomplete: mayBeIncomplete)
    let known = fromRules.corrections.filter { !dictionary.contains($0.original.lowercased()) }

    // Compared by position, not by the words themselves: the same wrong phrase can appear twice in
    // one sentence, and matching on text alone silently drops the second one.
    let mine = personal.corrections(in: text).filter { candidate in
      !known.contains { $0.span.overlaps(candidate.span) }
    }

    return CorrectionResult(
      corrections: (known + mine).sorted { $0.offset < $1.offset },
      discarded: fromRules.discarded)
  }
}
