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

  /// Asks the on-device model which word was meant, for misspellings only.
  ///
  /// On by default, which took two reversals to arrive at. Asked to pick a word it scored 6 of 8
  /// and missed the cases that mattered, so it was left off. Asked instead which *sentence* makes
  /// sense — a different question, and the one a language model is built for — it scores 7 of 8 and
  /// gets both hard cases, for 138 ms on misspellings alone.
  public var asksTheModel = true

  /// Replaces the top suggestion for each misspelling with the model's, where the model has one.
  /// Kept separate from `corrections(in:mayBeIncomplete:)` so the underline can appear at once and
  /// this can arrive late without holding it up.
  public func betterSpellings(
    for corrections: [Correction], in text: String
  ) async -> [Correction] {
    guard asksTheModel else { return corrections }
    let oracle = WordOracle()

    var improved: [Correction] = []
    for correction in corrections {
      guard
        correction.kind == .spelling,
        let word = await oracle.intendedWord(for: correction.original, in: text)
      else {
        improved.append(correction)
        continue
      }

      improved.append(
        Correction(
          original: correction.original,
          replacement: word,
          // The spellers' answers stay one keystroke away: the model read the sentence, but it is
          // still guessing.
          alternatives: ([correction.replacement] + correction.alternatives).filter {
            $0.lowercased() != word.lowercased()
          },
          rule: correction.rule,
          kind: correction.kind,
          ruleID: correction.ruleID,
          offset: correction.offset,
          length: correction.length))
    }
    return improved
  }

  public func corrections(in text: String, mayBeIncomplete: Bool) async throws -> CorrectionResult {
    let fromRules = try await languageTool.corrections(in: text, mayBeIncomplete: mayBeIncomplete)
    let known = fromRules.corrections.filter { !dictionary.contains($0.original.lowercased()) }

    // Compared by position, not by the words themselves: the same wrong phrase can appear twice in
    // one sentence, and matching on text alone silently drops the second one.
    let mine = personal.corrections(in: text).filter { candidate in
      !known.contains { $0.span.overlaps(candidate.span) }
    }

    let all = (known + mine).sorted { $0.offset < $1.offset }
    return CorrectionResult(
      corrections: await Self.withSpellingAlternatives(all, in: text),
      discarded: fromRules.discarded)
  }

  /// Adds Apple's candidates to every misspelling, its contextual guess first. Where the two
  /// spellers disagree, the one that read the sentence leads.
  static func withSpellingAlternatives(
    _ corrections: [Correction], in text: String
  ) async -> [Correction] {
    await MainActor.run {
      corrections.map { correction in
        guard correction.kind == .spelling, correction.length > 0 else { return correction }

        let range = NSRange(location: correction.offset, length: correction.length)
        let fromApple = AppleSpeller.candidates(for: range, in: text)

        // Both spellers stop one edit out, so the word meant is sometimes in neither list. These
        // are generated from the system dictionary two edits out, then checked against Apple's
        // dictionary — the old word list is broad enough to reach "watch" from "whach" but also
        // full of archaisms like "wauch" that nobody meant to type.
        let generated = WordCandidates.near(correction.original)
          .filter(AppleSpeller.isRealWord)

        // Ordered by where the suggestion came from, best source first. There is no frequency list
        // to rank by, which is why an obscurity like "whah" — a word Apple's own dictionary
        // accepts — can sit above a common one.
        let ranked = fromApple + [correction.replacement] + correction.alternatives + generated
        guard let best = ranked.first else { return correction }

        var seen = Set([best.lowercased(), correction.original.lowercased()])
        let alternatives = ranked.filter { seen.insert($0.lowercased()).inserted }

        return Correction(
          original: correction.original,
          replacement: best,
          alternatives: Array(alternatives.prefix(4)),
          rule: correction.rule,
          kind: correction.kind,
          ruleID: correction.ruleID,
          offset: correction.offset,
          length: correction.length)
      }
    }
  }
}
