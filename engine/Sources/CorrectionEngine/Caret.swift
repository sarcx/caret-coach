import Foundation

/// Where the caret belongs after the text around it has been corrected.
///
/// Accepting a suggestion must not move the writer. A correction lands behind the caret — the
/// clause that was checked ends before the word still being typed — and replacing a span leaves the
/// caret at the end of that span, which throws the writer back into the middle of a sentence they
/// had already typed past.
public enum Caret {
  /// A caret at `position` once the span starting at `start`, `length` units long, has become
  /// `wording`.
  ///
  /// Counted in UTF-16 units throughout, which is what the accessibility API, LanguageTool and
  /// `Correction` all use. Anything that counts characters instead is wrong the first time an
  /// emoji or an accented letter goes past.
  public static func moved(
    _ position: Int, whenReplacing start: Int, _ length: Int, with wording: String
  ) -> Int {
    let width = wording.utf16.count

    // Behind the span: everything after it slides by the difference in length.
    if position >= start + length { return position + width - length }

    // Inside the span, which has no exact answer — the character it sat next to may not exist any
    // more. The end of the new wording is the one place that always makes sense.
    if position > start { return start + width }

    // Ahead of the span, so nothing about it moved.
    return position
  }
}
