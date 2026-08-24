import CorrectionEngine
import Foundation

/// Where a spelling suggestion comes from, component by component. Written to answer one question:
/// why is "which" the top answer for "whach me as i type"?
func runSpellerBreakdown() async {
  let cases: [(sentence: String, typo: String)] = [
    ("whach me as i type", "whach"),
    ("I need to sedn the invoice", "sedn"),
  ]

  let checker = Checker()

  for (sentence, typo) in cases {
    print("")
    print("“\(sentence)”")

    let range = (sentence as NSString).range(of: typo)

    let fromApple = await MainActor.run { AppleSpeller.candidates(for: range, in: sentence) }
    print("  Apple's speller      \(fromApple.joined(separator: ", "))")

    let generated = WordCandidates.near(typo)
    let real = await MainActor.run { generated.filter(AppleSpeller.isRealWord) }
    print("  our generator        \(generated.joined(separator: ", "))")
    print("  …that Apple knows    \(real.joined(separator: ", "))")

    if let result = try? await checker.corrections(in: sentence, mayBeIncomplete: false) {
      if let spelling = result.corrections.first(where: { $0.kind == .spelling }) {
        print("  spellers alone       \(spelling.replacement)  (then \(spelling.alternatives.joined(separator: ", ")))")
      }

      // What the panel settles on: the model is asked afterwards, so the first paint is not held up.
      let improved = await checker.betterSpellings(for: result.corrections, in: sentence)
      if let spelling = improved.first(where: { $0.kind == .spelling }) {
        print("  after asking model   \(spelling.replacement)  (then \(spelling.alternatives.joined(separator: ", ")))")
      }
    }

    let distances = ["which", "whack", "watch"].map { "\($0) \(WordOracle.distance($0, typo))" }
    print("  edits from “\(typo)”   \(distances.joined(separator: "   "))")
  }
}
