import Foundation

/// Every real word within a couple of edits of what was typed.
///
/// This exists because both spellers stop one edit out. "whach" is two edits from "watch", so
/// neither LanguageTool nor Apple ever generates it, and no amount of re-ranking can surface a
/// candidate that was never generated. Generating them here means the right answer is at least
/// present, and something else can decide which one it is.
public enum WordCandidates {
  /// The system word list. It carries proper nouns as well, which are dropped: a misspelling of a
  /// common word is what we are correcting.
  /// Bucketed by length, because the length filter rules out most of the dictionary and there is no
  /// reason to walk past those words to discover it. Stored as arrays of characters: the distance
  /// function would otherwise re-split the same word on every lookup.
  private static let wordsByLength: [Int: [(word: String, letters: [Character])]] = {
    guard let contents = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else {
      return [:]
    }
    let usable = contents
      .split(separator: "\n")
      .map(String.init)
      .filter { word in
        word.count > 1 && word.allSatisfy { $0.isLowercase && $0.isLetter }
      }
    return Dictionary(grouping: usable.map { ($0, Array($0)) }, by: { $0.letters.count })
  }()

  public static var isAvailable: Bool { !wordsByLength.isEmpty }

  /// Candidates for `typo`, closest first. Length is checked before distance because it rules out
  /// most of the dictionary for the cost of an integer comparison.
  public static func near(_ typo: String, within limit: Int = 2, most: Int = 8) -> [String] {
    let needle = typo.lowercased()
    guard needle.count > 1 else { return [] }

    let typed = Array(needle)
    var found: [(word: String, distance: Int)] = []

    for length in (needle.count - limit)...(needle.count + limit) {
      for candidate in wordsByLength[length] ?? [] {
        let distance = WordOracle.distance(candidate.letters, typed, stoppingAbove: limit)
        if distance > 0, distance <= limit {
          found.append((candidate.word, distance))
        }
      }
    }

    return found
      .sorted {
        rank($0.word, $0.distance, needle)
          .lexicographicallyPrecedes(rank($1.word, $1.distance, needle))
      }
      .prefix(most)
      .map(\.word)
  }

  /// Ordering without a frequency list, using what a typo usually preserves.
  ///
  /// Each of these was earned the hard way. Sorting by length alone buried "watch" under "ach" and
  /// "wha"; falling back to alphabetical order buried it again under "beach" and "coach", because
  /// w comes last. Fingers slip in the middle of a word far more often than on its first letter,
  /// and they rarely change which letters are involved at all.
  private static func rank(_ word: String, _ distance: Int, _ typo: String) -> [Int] {
    let firstDiffers = word.first != typo.first ? 1 : 0
    let lengthGap = abs(word.count - typo.count)
    let shared = Set(word).intersection(Set(typo)).count
    return [distance, firstDiffers, lengthGap, -shared, word.count]
  }
}
