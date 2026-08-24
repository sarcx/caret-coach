import AppKit

/// macOS's own speller, asked for a second opinion on misspellings.
///
/// LanguageTool's speller ranks candidates by edit distance, so it answers "whach" with "which"
/// and "whack" and never reaches "watch" — two edits away, and the word actually meant. Apple's
/// speller takes the surrounding words into account, which is exactly the information needed to
/// prefer "watch me as I type".
@MainActor
public enum AppleSpeller {
  /// Candidates for the misspelling at `range`, best first. The contextual correction comes first
  /// when there is one, because it is the only suggestion here that has read the rest of the
  /// sentence.
  public static func candidates(for range: NSRange, in text: String) -> [String] {
    let checker = NSSpellChecker.shared
    let tag = NSSpellChecker.uniqueSpellDocumentTag()
    defer { checker.closeSpellDocument(withTag: tag) }

    var found: [String] = []

    if let contextual = checker.correction(
      forWordRange: range, in: text, language: "en", inSpellDocumentWithTag: tag)
    {
      found.append(contextual)
    }

    if let guesses = checker.guesses(
      forWordRange: range, in: text, language: "en", inSpellDocumentWithTag: tag)
    {
      found.append(contentsOf: guesses)
    }

    let original = (text as NSString).substring(with: range)
    var seen = Set([original.lowercased()])
    return found.filter { seen.insert($0.lowercased()).inserted }
  }

  /// Whether this is a word at all. Used to check what a language model hands back, since a
  /// plausible-looking invention is exactly what it is prone to.
  public static func isRealWord(_ word: String) -> Bool {
    let range = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0)
    return range.location == NSNotFound
  }
}
