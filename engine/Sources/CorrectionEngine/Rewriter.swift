import FoundationModels

/// The same job asked for in the model's simplest mode: no schema, no explanation, just the text
/// back. If this works where the structured ask does not, the explanations have to come from
/// somewhere other than the model.
public struct Rewriter: Sendable {
  private static let instructions = """
  Rewrite the text in correct English.

  It may stop part way through a sentence, and it may be a bullet or a heading. Leave it that \
  way. Do not finish it and do not turn it into a sentence.

  Change only what is wrong. If nothing is wrong, repeat the text exactly as it is.

  Reply with the text and nothing else.
  """

  private static let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 200)

  public init() {}

  public func rewrite(_ clause: String) async throws -> String {
    let session = LanguageModelSession(
      model: SystemLanguageModel(guardrails: .permissiveContentTransformations),
      instructions: Self.instructions)
    do {
      let response = try await session.respond(to: clause, options: Self.options)
      return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    } catch let error as LanguageModelSession.GenerationError {
      throw Corrector.failure(for: error)
    }
  }
}
