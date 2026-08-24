import Foundation

/// Picks the piece of text worth checking while someone is still typing: from the last sentence
/// boundary up to the caret, minus the word being typed.
///
/// Offsets are UTF-16 units, matching what the accessibility API reports and what `Correction`
/// carries, so a finding inside the clause can be mapped back onto the whole field.
public enum ClauseWindow {
  public struct Window: Sendable, Equatable {
    public let text: String
    /// Where `text` starts in the field, so corrections can be placed in the original.
    public let offset: Int
  }

  /// Characters that end a clause. A newline counts: in a note, each line is its own thought.
  private static let boundaries: Set<UInt16> = Set(".!?\n\r".utf16)

  /// The whole sentence up to the caret, half-typed word and all. The checker wants the clause
  /// without that word, because it is not a mistake yet; anything judging what the sentence means
  /// wants every word there is.
  public static func sentence(in text: String, caretAt caret: Int) -> String? {
    let units = Array(text.utf16)
    guard caret >= 0, caret <= units.count else { return nil }

    var start = caret
    while start > 0, !boundaries.contains(units[start - 1]) {
      start -= 1
    }
    while start < caret, units[start] == 32 {
      start += 1
    }
    guard start < caret else { return nil }

    return String(decoding: units[start..<caret], as: UTF16.self)
  }

  public static func clause(in text: String, caretAt caret: Int) -> Window? {
    let units = Array(text.utf16)
    guard caret >= 0, caret <= units.count else { return nil }

    var start = caret
    while start > 0, !boundaries.contains(units[start - 1]) {
      start -= 1
    }

    // The word under the caret is still being typed, so it is not a mistake yet. Everything up to
    // the last space is fair game.
    var end = caret
    while end > start, units[end - 1] != 32 {
      end -= 1
    }

    while start < end, units[start] == 32 {
      start += 1
    }
    guard start < end else { return nil }

    let clause = String(decoding: units[start..<end], as: UTF16.self)
      .trimmingCharacters(in: .whitespaces)
    guard clause.split(separator: " ").count >= 2 else { return nil }

    return Window(text: clause, offset: start)
  }
}
