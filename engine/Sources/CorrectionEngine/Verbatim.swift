import Foundation

/// Spans that have to survive exactly as they were typed.
///
/// A URL, a file path or an identifier is not prose and cannot be proofread. Every suggestion made
/// about one is wrong by construction: it breaks the link, the path or the build.
///
/// LanguageTool is better at this than it might be, and most of what is matched here it already
/// leaves alone. Two things it does not:
///
///   read app/Sources/CaretCoach/Settings.swift please
///        → "CaretCoach" becomes "Caret Coach", which breaks the path
///   the userName field is wrong
///        → "userName" becomes "username", which breaks the build
///
/// The second is the obvious case. The first is the one worth the whole file: the flagged span sits
/// *inside* a path LanguageTool otherwise handled correctly, so a rule that only skipped whole
/// matched tokens would still have let it through. Anything that runs into one of these spans is
/// dropped, not just anything equal to one.
///
/// The rest of the patterns are here because this engine has more than one source of corrections —
/// the personal rules and both spellers all read the same text — and a filter is cheaper than
/// finding out which of them mangles an email address next.
public struct Verbatim: Sendable {
  private let ranges: [Range<Int>]

  public init(in text: String) {
    let whole = NSRange(text.startIndex..., in: text)
    let found = Self.expressions.flatMap { expression in
      expression.matches(in: text, range: whole).map {
        $0.range.location..<($0.range.location + $0.range.length)
      }
    }
    ranges = Self.merged(found)
  }

  /// Whether a correction would change any of them.
  public func touches(_ span: Range<Int>) -> Bool {
    ranges.contains { range in
      // An insertion has no width of its own. Putting a comma in the middle of a URL breaks it
      // just as surely as respelling one, so an empty span counts as touching what it sits inside.
      span.isEmpty ? range.contains(span.lowerBound) : range.overlaps(span)
    }
  }

  /// For the harness, which has to show what was matched to be worth trusting.
  public func matches(in text: String) -> [String] {
    let units = Array(text.utf16)
    return ranges.map { String(decoding: units[$0], as: UTF16.self) }
  }

  private static let patterns = [
    // Whatever the writer fenced off themselves. The clearest signal there is, and the only one
    // they control.
    "`[^`]+`",

    // A URL with a scheme needs no guessing at all.
    "\\b[a-z][a-z0-9+.-]*://[^\\s<>\"']+",
    "\\bwww\\.[^\\s<>\"']+",

    // A bare domain, judged by a list of endings rather than by "a dot and some letters" — the
    // loose version swallows the "sentence.The" in a missing space after a full stop, which is a
    // real mistake and has to stay correctable.
    "(?i:\\b[a-z0-9][a-z0-9-]*(?:\\.[a-z0-9-]+)*\\.(?:com|org|net|io|dev|app|ai|co|uk|bg|de|fr|eu|me|sh|so|xyz|gov|edu|info|blog)\\b(?:/[^\\s]*)?)",

    "\\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}\\b",

    // Paths: rooted at / or ~, explicitly relative, or carrying a file extension. The lookbehind is
    // what keeps "and/or" out of it.
    "(?<![\\w.])~?/[^\\s]+",
    "\\.{1,2}/[^\\s]+",
    "\\b[\\w.-]+/[\\w./-]*\\.[A-Za-z0-9]+",

    "[@#][A-Za-z0-9_][\\w-]*",

    // snake_case and SCREAMING_SNAKE_CASE.
    "\\b[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)+\\b",

    // A capital inside a word, which prose does not do and code does constantly: userName,
    // CaretCoach, macOS, iPhone.
    "\\b[a-z][a-z0-9]*[A-Z][A-Za-z0-9]*\\b",

    // Version and build numbers.
    "\\bv?\\d+(?:\\.\\d+)+(?:[-+][\\w.]+)?\\b",

    "\\b0[xX][0-9a-fA-F]+\\b",
  ]

  /// A bad pattern here is a programming error rather than a condition to handle, but it must not
  /// take the whole checker down with it — the rest of the patterns still do useful work.
  private static let expressions = patterns.compactMap { try? NSRegularExpression(pattern: $0) }

  /// Overlapping matches are joined, so a path and the identifier inside it count once.
  private static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
    var merged: [Range<Int>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      if let last = merged.last, range.lowerBound <= last.upperBound {
        merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
      } else {
        merged.append(range)
      }
    }
    return merged
  }
}
