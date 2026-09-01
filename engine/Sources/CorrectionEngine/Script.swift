import Foundation

/// Which alphabet a piece of text is written in.
///
/// Every part of this engine assumes English: the rules come from LanguageTool's English rule set,
/// both spellers hold English dictionaries, and the model is asked which English word was meant.
/// Handed Bulgarian, none of them returns nothing — they return confident nonsense, and "здравей"
/// picks up a suggestion to become an English word it has no relation to.
///
/// So the alphabet is checked first, and text that is not written in Latin letters is left alone.
public enum Script: Sendable, Equatable {
  /// English and its neighbours — what the rules, the spellers and the dictionary all assume.
  case latin
  /// The one that prompted this. Named apart from the rest only so the writer can be told what was
  /// seen rather than just that it was refused.
  case cyrillic
  /// Another alphabet entirely: Greek, Hebrew, Japanese. Treated exactly as Cyrillic is.
  case other
  /// Nothing with a letter in it — digits, punctuation, an emoji on its own.
  case wordless

  /// The alphabet most of the letters belong to. Judged by counting rather than by the first letter
  /// found, so one English brand name in a Bulgarian sentence does not make the sentence English.
  public static func of(_ text: String) -> Script {
    var latin = 0
    var cyrillic = 0
    var other = 0

    for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
      switch alphabet(of: scalar) {
      case .latin: latin += 1
      case .cyrillic: cyrillic += 1
      default: other += 1
      }
    }

    guard latin + cyrillic + other > 0 else { return .wordless }

    // Latin has to win outright rather than merely tie. A sentence split evenly between two
    // alphabets is not one to go correcting English in.
    guard latin > cyrillic, latin > other else {
      return cyrillic >= other ? .cyrillic : .other
    }
    return .latin
  }

  /// Whether every letter is Latin, for judging a single word rather than a sentence.
  ///
  /// Digits, punctuation and spaces count neither way, so "Wi-Fi 6" is Latin. So is the empty
  /// string, which matters: a correction that inserts a missing comma has no original text, and
  /// refusing those would quietly drop half of what LanguageTool finds.
  public static func isEntirelyLatin(_ text: String) -> Bool {
    !text.unicodeScalars.contains { $0.properties.isAlphabetic && alphabet(of: $0) != .latin }
  }

  private static func alphabet(of scalar: Unicode.Scalar) -> Script {
    switch scalar.value {
    case 0x0041...0x005A, 0x0061...0x007A,  // A–Z, a–z
      0x00C0...0x024F,  // the accented Latin letters
      0x1E00...0x1EFF:  // Latin Extended Additional
      .latin
    case 0x0400...0x04FF,  // Cyrillic
      0x0500...0x052F,  // Cyrillic Supplement
      0x2DE0...0x2DFF,  // Cyrillic Extended-A
      0xA640...0xA69F:  // Cyrillic Extended-B
      .cyrillic
    default:
      .other
    }
  }
}
