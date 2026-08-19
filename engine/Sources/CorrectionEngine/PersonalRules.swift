import Foundation

/// The mistakes this writer makes that LanguageTool does not catch. Bulgarian has no indefinite
/// article and marks the definite one as a suffix, so English articles, adverb placement, and
/// bare infinitives go wrong in ways the shipped rules miss.
///
/// These live here rather than inside LanguageTool for a plain reason: LanguageTool has no
/// Bulgarian language module, so its `grammar-l2-<code>.xml` slot for mother-tongue rules cannot
/// be used, and its other extension points are files inside the installation that a Homebrew
/// upgrade would overwrite.
public struct PersonalRules: Sendable {
  public struct Rule: Sendable {
    let id: String
    let pattern: String
    /// `$1`-style references to the pattern's capture groups.
    let replacement: String
    let explanation: String
    let kind: CorrectionKind
    /// When set, the rule only fires if this also matches earlier in the text.
    let requiresEarlier: String?
    let adjust: Adjust

    init(
      id: String, pattern: String, replacement: String, explanation: String,
      kind: CorrectionKind, requiresEarlier: String? = nil, adjust: Adjust = .none
    ) {
      self.id = id
      self.pattern = pattern
      self.replacement = replacement
      self.explanation = explanation
      self.kind = kind
      self.requiresEarlier = requiresEarlier
      self.adjust = adjust
    }
  }

  /// Reordering words strands a capital letter mid-clause: "Always I forget" rearranges to
  /// "I Always forget", and the adverb has to come back down to lower case.
  public enum Adjust: Sendable {
    case none
    case lowercaseSecondWord
  }

  /// Verbs that take an infinitive with "to". Kept as a list rather than a part-of-speech check,
  /// because "want the invoice" must not be corrected to "want to invoice".
  static let bareInfinitives = """
    add|apply|ask|build|change|check|close|create|delete|deploy|do|explain|find|finish|fix|get\
    |give|help|improve|keep|know|learn|make|merge|move|open|read|remove|rename|reply|report|review\
    |run|see|send|share|ship|start|stop|take|tell|test|try|understand|update|use|write
    """

  static let frequencyAdverbs = "Always|Never|Usually|Often|Sometimes|Rarely|Already|Still|Also"

  public static let all: [Rule] = [
    Rule(
      id: "BG_SUBJECT_AFTER_THAT",
      pattern: #"\b(that|which)\s+(it|they|he|she)\s+([a-z]+(?:s|ed|ing))\b"#,
      replacement: "$1 $3",
      explanation: "‘that’ and ‘which’ are already the subject, so English does not add a pronoun after them.",
      kind: .phrasing),

    Rule(
      id: "BG_BARE_INFINITIVE",
      pattern: #"\b(want|wants|wanted|need|needs|needed|would like|try|tried|plan|planned|hope|hoped|forget|forgot)\s+(\#(bareInfinitives))\b"#,
      replacement: "$1 to $2",
      explanation: "‘want’, ‘need’ and ‘try’ take an infinitive with ‘to’. Only modals — can, must, will — drop it.",
      kind: .verbForm),

    Rule(
      id: "BG_ADVERB_BEFORE_SUBJECT",
      pattern: #"\b(\#(frequencyAdverbs))\s+(I|we|you|they|he|she|it)\s+([a-z]+)\b"#,
      replacement: "$2 $1 $3",
      explanation: "A frequency adverb goes after the subject in English: ‘I always forget’, not ‘Always I forget’.",
      kind: .wordOrder,
      adjust: .lowercaseSecondWord),

    Rule(
      id: "BG_PAST_MARKER_PRESENT_TENSE",
      pattern: #"\b(am|are)\s+([a-z]+ing)\b"#,
      replacement: "was $2",
      explanation: "A past time marker needs a past tense. ‘am …ing’ describes what is happening now.",
      kind: .tense,
      requiresEarlier: #"(?i)\b(yesterday|last (week|month|year|night)|this morning|an hour ago|earlier)\b"#),

    Rule(
      id: "BG_SELF_COMPOUND",
      pattern: #"\bself\s+(assessment|employed|service|hosted|billing)\b"#,
      replacement: "self-$1",
      explanation: "‘self’ joins the next word with a hyphen when the two act as one modifier.",
      kind: .spelling),
  ]

  public init() {}

  public func corrections(in text: String) -> [Correction] {
    PersonalRules.all.flatMap { rule -> [Correction] in
      guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { return [] }

      if let earlier = rule.requiresEarlier {
        guard
          let guardRegex = try? NSRegularExpression(pattern: earlier),
          guardRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        else { return [] }
      }

      let whole = NSRange(text.startIndex..., in: text)
      return regex.matches(in: text, range: whole).compactMap { match in
        guard let span = Range(match.range, in: text) else { return nil }
        let replacement = regex.replacementString(
          for: match, in: text, offset: 0, template: rule.replacement)

        return Correction(
          original: String(text[span]),
          replacement: PersonalRules.apply(rule.adjust, to: replacement),
          rule: rule.explanation,
          kind: rule.kind,
          ruleID: rule.id,
          offset: match.range.location,
          length: match.range.length)
      }
    }
  }

  static func apply(_ adjust: Adjust, to replacement: String) -> String {
    switch adjust {
    case .none:
      return replacement
    case .lowercaseSecondWord:
      var words = replacement.split(separator: " ", omittingEmptySubsequences: false)
      guard words.count > 1 else { return replacement }
      words[1] = Substring(words[1].lowercased())
      return words.joined(separator: " ")
    }
  }
}
