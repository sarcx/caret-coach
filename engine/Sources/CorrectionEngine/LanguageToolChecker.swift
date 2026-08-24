import Foundation

/// Talks to a LanguageTool server on localhost. Rules, and the explanations that come with them,
/// are written by people — so unlike the model, this cannot state a rule that does not exist.
public struct LanguageToolChecker: Sendable {
  public enum Trouble: Error, Sendable {
    case serverNotRunning
    case badResponse(String)
  }

  private let endpoint: URL

  public init(port: Int = 8081) {
    endpoint = URL(string: "http://localhost:\(port)/v2/check")!
  }

  /// - Parameter mayBeIncomplete: true when the text is a cut-off clause or a fragment, which
  ///   suppresses the rules LanguageTool itself marks as meaningless on unfinished input.
  public func corrections(in text: String, mayBeIncomplete: Bool) async throws -> CorrectionResult {
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = form(["language": "en-US", "text": text])

    let data: Data
    do {
      (data, _) = try await URLSession.shared.data(for: request)
    } catch {
      throw Trouble.serverNotRunning
    }

    let matches: [Match]
    do {
      matches = try JSONDecoder().decode(Response.self, from: data).matches
    } catch {
      throw Trouble.badResponse(String(decoding: data.prefix(200), as: UTF8.self))
    }

    let corrections = matches.compactMap { match -> Correction? in
      if mayBeIncomplete, match.ignoreForIncompleteSentence == true { return nil }
      guard
        let replacement = match.replacements.first?.value,
        let span = Self.span(of: text, offset: match.offset, length: match.length)
      else { return nil }

      return Correction(
        original: span,
        replacement: replacement,
        // Three is enough to choose from and few enough to read without stopping to think.
        alternatives: match.replacements.dropFirst().prefix(3).map(\.value),
        rule: Explanation.short(match.message),
        kind: Self.kind(for: match.rule),
        ruleID: match.rule.id,
        offset: match.offset,
        length: match.length)
    }

    return Corrector.sift(corrections, against: text)
  }

  private func form(_ fields: [String: String]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return fields
      .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
      .joined(separator: "&")
      .data(using: .utf8)!
  }

  /// LanguageTool counts in UTF-16 code units, the way Java does.
  static func span(of text: String, offset: Int, length: Int) -> String? {
    let units = Array(text.utf16)
    guard offset >= 0, length > 0, offset + length <= units.count else { return nil }
    return String(decoding: units[offset..<(offset + length)], as: UTF16.self)
  }

  static func kind(for rule: Rule) -> CorrectionKind {
    switch rule.issueType {
    case "misspelling", "typographical": return rule.category.id == "PUNCTUATION" ? .punctuation : .spelling
    case "whitespace", "punctuation": return .punctuation
    case "style", "register", "redundancy": return .phrasing
    case "grammar":
      let id = rule.id
      if id.contains("AGREEMENT") || id.contains("PLURAL") { return .agreement }
      if id.contains("TENSE") { return .tense }
      if id.contains("DT") || id.contains("ARTICLE") { return .article }
      if id.contains("TO") || id.contains("PREPOSITION") { return .preposition }
      if id.contains("VB") || id.contains("VERB") { return .verbForm }
      if id.contains("ORDER") { return .wordOrder }
      return .phrasing
    default: return .wordChoice
    }
  }

  // MARK: - wire format

  struct Response: Decodable { let matches: [Match] }

  struct Match: Decodable {
    let message: String
    let replacements: [Replacement]
    let offset: Int
    let length: Int
    let ignoreForIncompleteSentence: Bool?
    let rule: Rule
  }

  struct Replacement: Decodable { let value: String }

  public struct Rule: Decodable {
    let id: String
    let issueType: String?
    let category: Category

    struct Category: Decodable { let id: String }
  }
}
