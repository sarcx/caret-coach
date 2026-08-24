import Foundation

/// Trims LanguageTool's messages down to something worth reading mid-sentence.
///
/// The rewriting is deliberately narrow. A message that already says something useful is left
/// exactly as it is — the point is to remove noise, not to paraphrase rules that people wrote
/// carefully.
enum Explanation {
  /// The speller has no rule to explain, so it says the same empty sentence every time. The
  /// correction itself carries the information.
  private static let spellerNoise: Set<String> = [
    "Possible spelling mistake found.",
    "Possible spelling mistake found",
  ]

  static func short(_ message: String) -> String {
    let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
    if spellerNoise.contains(trimmed) { return "Spelling." }

    // "Did you mean X or Y?" repeats the suggestion the panel already shows.
    var kept = trimmed
    if let question = kept.range(of: " Did you mean", options: .caseInsensitive) {
      kept = String(kept[..<question.lowerBound])
    }

    return kept
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
  }
}
