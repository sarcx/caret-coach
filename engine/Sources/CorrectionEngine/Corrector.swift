import FoundationModels
import Foundation

public enum CorrectorUnavailable: Error, Sendable {
  case deviceNotEligible
  case appleIntelligenceNotEnabled
  case modelNotReady
  case unknownReason
}

public enum CorrectorFailure: Error, Sendable {
  case rateLimited
  case refused
  case clauseTooLong
  case modelAssetsUnavailable
  case couldNotDecode
  case other(String)
}

public struct CorrectionResult: Sendable {
  /// Corrections the app is willing to show: locatable in the text, and an actual change.
  public let corrections: [Correction]
  /// What the model produced that we refuse to show, and why it was thrown out.
  public let discarded: [(Correction, DiscardReason)]

  public enum DiscardReason: String, Sendable {
    case notInTheText
    case changesNothing
    case duplicate
    /// Written in an alphabet this engine does not read.
    case notEnglish
    /// Part of a URL, a path or an identifier — something that is not prose and cannot be
    /// proofread.
    case notProse
  }
}

public struct Corrector: Sendable {
  private let model: SystemLanguageModel

  // Greedy sampling because proofreading the same clause twice should give the same answer, and a
  // hard token ceiling because an unbounded list of corrections is how the model talked itself
  // past the context window.
  private static let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 400)

  public init(permissive: Bool = true) {
    model = permissive
      ? SystemLanguageModel(guardrails: .permissiveContentTransformations)
      : .default
  }

  /// The schema is assembled by hand rather than by the `@Generable` macro, so it is worth being
  /// able to look at what the model is actually asked for.
  public static var schemaDescription: String { CorrectionReport.schema.debugDescription }

  public static func check() throws(CorrectorUnavailable) {
    switch SystemLanguageModel.default.availability {
    case .available: return
    case .unavailable(.deviceNotEligible): throw .deviceNotEligible
    case .unavailable(.appleIntelligenceNotEnabled): throw .appleIntelligenceNotEnabled
    case .unavailable(.modelNotReady): throw .modelNotReady
    case .unavailable: throw .unknownReason
    }
  }

  public func corrections(in clause: String) async throws -> CorrectionResult {
    let session = LanguageModelSession(model: model, instructions: CorrectorInstructions.text)
    do {
      let response = try await session.respond(to: clause, schema: CorrectionReport.schema, options: Self.options)
      return Self.sift(try CorrectionReport.corrections(from: response.content), against: clause)
    } catch let error as LanguageModelSession.GenerationError {
      throw Self.failure(for: error)
    }
  }

  /// A correction we cannot find in the text is one we cannot underline, and a correction that
  /// changes nothing is one the writer would not understand being shown. Both get dropped before
  /// anything reaches the screen.
  static func sift(_ corrections: [Correction], against clause: String) -> CorrectionResult {
    var kept: [Correction] = []
    var discarded: [(Correction, CorrectionResult.DiscardReason)] = []
    var seen: Set<String> = []

    for correction in corrections {
      let original = correction.original.trimmingCharacters(in: .whitespaces)
      let replacement = correction.replacement.trimmingCharacters(in: .whitespaces)

      if original.isEmpty {
        discarded.append((correction, .notInTheText))
      } else if original == replacement {
        discarded.append((correction, .changesNothing))
      } else if !seen.insert("\(correction.offset):\(original)→\(replacement)").inserted {
        discarded.append((correction, .duplicate))
      } else if correction.offset != Correction.unlocated {
        kept.append(correction)
      } else if let located = locate(original, in: clause, as: correction) {
        kept.append(located)
      } else {
        discarded.append((correction, .notInTheText))
      }
    }

    return CorrectionResult(corrections: kept, discarded: discarded)
  }

  /// A model hands back the words it objects to, not where they are. Anything we cannot find in
  /// the text cannot be underlined, so it is thrown away rather than guessed at.
  private static func locate(_ span: String, in clause: String, as correction: Correction) -> Correction? {
    guard let found = clause.range(of: span, options: .caseInsensitive) else { return nil }
    let offset = clause.utf16.distance(from: clause.utf16.startIndex, to: found.lowerBound)

    return Correction(
      original: correction.original,
      replacement: correction.replacement,
      rule: correction.rule,
      kind: correction.kind,
      ruleID: correction.ruleID,
      offset: offset,
      length: span.utf16.count)
  }

  static func failure(for error: LanguageModelSession.GenerationError) -> CorrectorFailure {
    switch error {
    case .rateLimited, .concurrentRequests: .rateLimited
    case .guardrailViolation, .refusal: .refused
    case .exceededContextWindowSize: .clauseTooLong
    case .assetsUnavailable: .modelAssetsUnavailable
    case .decodingFailure: .couldNotDecode
    default: .other(error.localizedDescription)
    }
  }
}
