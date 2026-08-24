import FoundationModels

public enum CorrectionKind: String, Sendable, Equatable, CaseIterable {
  case spelling
  case article
  case preposition
  case verbForm
  case tense
  case agreement
  case wordOrder
  case wordChoice
  case punctuation
  case phrasing
}

public struct Correction: Sendable, Equatable {
  /// The span of the writer's text that is wrong, as the model quoted it.
  public let original: String
  /// What that span should say instead.
  public let replacement: String
  /// Other candidates, best first. A speller ranks by spelling, not by meaning: "whach" is one
  /// edit from "which" and two from "watch", so the top answer is often not the intended word.
  /// Offering the runners-up is more honest than guessing.
  public let alternatives: [String]
  /// One sentence naming the rule, for the writer to read.
  public let rule: String
  public let kind: CorrectionKind
  /// Set when the finding came from a named rule, which is what the learning layer will group by.
  /// Nil when a language model produced it, since there is no rule to point at.
  public let ruleID: String?

  /// Where the span sits in the text, in UTF-16 units, the way both LanguageTool and
  /// `NSRegularExpression` count. The overlay needs this to draw, and two findings can only be
  /// told apart by position — the same words can be wrong twice in one sentence.
  public let offset: Int
  public let length: Int

  public init(
    original: String, replacement: String, alternatives: [String] = [], rule: String,
    kind: CorrectionKind, ruleID: String? = nil, offset: Int, length: Int
  ) {
    self.original = original
    self.replacement = replacement
    self.alternatives = alternatives
    self.rule = rule
    self.kind = kind
    self.ruleID = ruleID
    self.offset = offset
    self.length = length
  }

  var span: Range<Int> { offset..<(offset + length) }

  /// Offset for a span whose position is not yet known.
  public static let unlocated = -1
}

extension CorrectionKind {
  public var slug: String { rawValue }
}

// The `@Generable` macro would write this file for us, but its compiler plugin ships only with
// full Xcode. `DynamicGenerationSchema` is the supported way to describe the same shape without
// it, so the engine builds against the Command Line Tools alone.
enum CorrectionReport {
  static let schema: GenerationSchema = {
    let kind = DynamicGenerationSchema(
      name: "kind",
      description: "Which kind of mistake this is.",
      anyOf: CorrectionKind.allCases.map(\.rawValue))

    let correction = DynamicGenerationSchema(
      name: "correction",
      description: "One mistake found in text the writer has already typed.",
      properties: [
        .init(
          name: "original",
          description: "The smallest span of the writer's text that is wrong, copied character for character from the input.",
          schema: DynamicGenerationSchema(type: String.self)),
        .init(
          name: "replacement",
          description: "What that span should say instead.",
          schema: DynamicGenerationSchema(type: String.self)),
        .init(
          name: "rule",
          description: "One short sentence, addressed to the writer, naming the rule they missed.",
          schema: DynamicGenerationSchema(type: String.self)),
        .init(
          name: "kind",
          schema: DynamicGenerationSchema(referenceTo: "kind")),
      ])

    let root = DynamicGenerationSchema(
      name: "report",
      description: "Every mistake found in the input, or nothing at all if it is correct as written.",
      properties: [
        .init(
          name: "corrections",
          description: "One entry per mistake. Empty when the text is correct.",
          schema: DynamicGenerationSchema(
            arrayOf: DynamicGenerationSchema(referenceTo: "correction"),
            maximumElements: 5)),
      ])

    // A schema built from literals here cannot fail at runtime; a mistake in it is a programming
    // error, not a condition to handle.
    return try! GenerationSchema(root: root, dependencies: [correction, kind])
  }()

  static func corrections(from content: GeneratedContent) throws -> [Correction] {
    guard
      case .structure(let properties, _) = content.kind,
      case .array(let entries)? = properties["corrections"]?.kind
    else {
      throw CorrectorFailure.couldNotDecode
    }

    return try entries.map { entry in
      Correction(
        original: try entry.value(String.self, forProperty: "original"),
        replacement: try entry.value(String.self, forProperty: "replacement"),
        rule: try entry.value(String.self, forProperty: "rule"),
        kind: CorrectionKind(rawValue: try entry.value(String.self, forProperty: "kind")) ?? .phrasing,
        // A model quotes a span rather than locating it; `sift` finds where it sits, if it sits
        // anywhere at all.
        offset: Correction.unlocated,
        length: 0)
    }
  }
}
