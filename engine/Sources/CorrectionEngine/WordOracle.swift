import FoundationModels
import Foundation

/// Asks the on-device model one narrow question: which word did the writer mean?
///
/// The model was rejected for this project after being measured — it states grammar rules that are
/// false, misses the mistakes that matter, and finishes sentences that were left unfinished. This
/// is the one job where it beats a speller outright, because it is the only component that reads
/// the surrounding words. "whach me as i type" is two edits from "watch", so both spellers offer
/// "which" and never generate the word meant; a model that has read the sentence does not need to
/// guess by edit distance.
///
/// It proposes a word and nothing else. No explanations — those come from rules, where they are
/// correct because people wrote them.
public struct WordOracle: Sendable {
  /// How the question is put to the model. It turns out to matter more than anything else here.
  public enum Approach: String, Sendable, CaseIterable {
    /// Show the typo and ask what was meant. Asks the model to reason about spelling.
    case correctTheWord
    /// Blank the typo out and ask what belongs there. Asks the model to predict a word from
    /// context, which is the thing it is actually built to do.
    case fillTheBlank
    /// Rewrite the whole sentence, then see which word took the typo's place.
    case rewriteTheSentence
    /// Generate every real word within two edits ourselves, and ask the model only to choose. The
    /// hard part — having the right word available at all — stops being the model's problem.
    case chooseFromCandidates
    /// Write each candidate back into the sentence and ask which sentence makes sense. Judging a
    /// whole sentence is a different task from picking a word, and much closer to what a language
    /// model does well.
    case judgeSentences
    /// Judge the sentences, and where that yields nothing, ask for the word instead. The two fail
    /// on different words, so the second catches what the first drops.
    case judgeThenAsk
  }

  public var approach: Approach = .judgeThenAsk

  public init() {}

  public init(approach: Approach) {
    self.approach = approach
  }

  private static func instructions(for approach: Approach) -> String {
    switch approach {
    case .correctTheWord:
      """
      One word in the sentence is misspelled. Reply with the single English word the writer meant.

      Reply with that word alone. No punctuation, no quotes, no explanation, no sentence.
      """
    case .fillTheBlank:
      """
      One word has been replaced with ___ . Reply with the single English word that belongs there.

      Reply with that word alone. No punctuation, no quotes, no explanation, no sentence.
      """
    case .rewriteTheSentence:
      """
      Rewrite the sentence in correct English. Change only what is wrong.

      Reply with the sentence and nothing else.
      """
    case .chooseFromCandidates:
      """
      A word in the sentence is misspelled. One of the listed words is what the writer meant.

      Reply with that word alone, copied from the list. No punctuation, no explanation.
      """
    case .judgeSentences, .judgeThenAsk:
      """
      One of the numbered sentences is what the writer meant. The others use the wrong word and
      make no sense.

      Reply with that sentence's number alone. No words, no explanation.
      """
    }
  }

  private static let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 60)

  /// How far the answer may sit from what was typed. A model asked for a spelling will sometimes
  /// answer with a better sentence instead, and this is what catches that.
  private static let furthestAccepted = 3

  public var isAvailable: Bool {
    SystemLanguageModel.default.availability == .available
  }

  public func intendedWord(for typo: String, in sentence: String) async -> String? {
    guard approach == .judgeThenAsk else {
      return await Self.accept(rawAnswer(for: typo, in: sentence) ?? "", for: typo)
    }

    var judging = self
    judging.approach = .judgeSentences
    if let judged = await judging.intendedWord(for: typo, in: sentence) { return judged }

    var asking = self
    asking.approach = .correctTheWord
    return await asking.intendedWord(for: typo, in: sentence)
  }

  /// The model's answer before the guards, for working out why a suggestion was refused.
  public func rawAnswer(for typo: String, in sentence: String) async -> String? {
    guard isAvailable else { return nil }

    let session = LanguageModelSession(
      model: SystemLanguageModel(guardrails: .permissiveContentTransformations),
      instructions: Self.instructions(for: approach))

    let prompt: String
    switch approach {
    case .correctTheWord:
      prompt = "Sentence: \(sentence)\nMisspelled word: \(typo)"
    case .fillTheBlank:
      prompt = sentence.replacingOccurrences(
        of: typo, with: "___", options: [.caseInsensitive])
    case .rewriteTheSentence:
      prompt = sentence
    case .chooseFromCandidates:
      let candidates = WordCandidates.near(typo)
      guard !candidates.isEmpty else { return nil }
      prompt = """
        Sentence: \(sentence)
        Misspelled word: \(typo)
        Choices: \(candidates.joined(separator: ", "))
        """

    case .judgeSentences, .judgeThenAsk:
      let candidates = Array(WordCandidates.near(typo, most: 5))
      guard !candidates.isEmpty else { return nil }

      let numbered = candidates.enumerated().map { index, candidate in
        "\(index + 1). \(sentence.replacingOccurrences(of: typo, with: candidate, options: [.caseInsensitive]))"
      }
      let answer = try? await session.respond(
        to: numbered.joined(separator: "\n"), options: Self.options
      ).content

      // The reply is a number, so it has to be turned back into the word it stands for.
      guard
        let digits = answer?.first(where: \.isNumber),
        let choice = Int(String(digits)), choice >= 1, choice <= candidates.count
      else { return nil }
      return candidates[choice - 1]
    }

    let answer = try? await session.respond(to: prompt, options: Self.options).content
    guard let answer else { return nil }

    // A rewritten sentence has to be diffed to find which word took the typo's place.
    guard approach == .rewriteTheSentence else { return answer }
    return Self.wordReplacing(typo, from: sentence, in: answer)
  }

  /// Finds the word that stands where the typo stood, by position among the words.
  static func wordReplacing(_ typo: String, from sentence: String, in rewritten: String) -> String? {
    let before = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
    let after = rewritten.split(whereSeparator: \.isWhitespace).map(String.init)

    guard
      let position = before.firstIndex(where: {
        $0.lowercased().contains(typo.lowercased())
      }),
      position < after.count
    else { return nil }

    return after[position]
  }

  /// Everything the model says is treated as a suggestion under suspicion: one word, a real word,
  /// a different word, and close enough to what was typed to be a correction of it.
  @MainActor
  static func accept(_ raw: String, for typo: String) -> String? {
    let word = raw
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)

    guard
      !word.isEmpty,
      word.split(whereSeparator: \.isWhitespace).count == 1,
      word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }),
      word.lowercased() != typo.lowercased(),
      distance(word.lowercased(), typo.lowercased()) <= furthestAccepted,
      AppleSpeller.isRealWord(word)
    else { return nil }

    return word
  }

  public static func distance(_ one: String, _ other: String) -> Int {
    distance(Array(one), Array(other), stoppingAbove: Int.max)
  }

  /// Levenshtein distance, two rows at a time.
  ///
  /// `stoppingAbove` abandons a comparison as soon as every cell in a row exceeds the limit, which
  /// is most of them when scanning a dictionary for near misses.
  static func distance(_ a: [Character], _ b: [Character], stoppingAbove limit: Int) -> Int {
    guard !a.isEmpty else { return b.count }
    guard !b.isEmpty else { return a.count }

    var previous = Array(0...b.count)
    var current = [Int](repeating: 0, count: b.count + 1)

    for i in 1...a.count {
      current[0] = i
      var best = current[0]
      for j in 1...b.count {
        let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
        current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
        best = min(best, current[j])
      }
      if best > limit { return limit + 1 }
      swap(&previous, &current)
    }
    return previous[b.count]
  }
}
