import CorrectionEngine
import Foundation

/// The same corpus, the same pass conditions, checked by LanguageTool instead of the model.
func runLanguageTool(personalRules: Bool) async {
  let plain = LanguageToolChecker()
  let composed = Checker()
  let clock = ContinuousClock()

  // The first request pays for loading the English rule set; timing it would slander the rest.
  _ = try? await plain.corrections(in: "The invoice was paid.", mayBeIncomplete: false)

  var outcomes: [Outcome] = []

  for fixture in fixtures {
    let started = clock.now
    let result: CorrectionResult
    do {
      let incomplete = fixture.shape != .sentence
      result = personalRules
        ? try await composed.corrections(in: fixture.text, mayBeIncomplete: incomplete)
        : try await plain.corrections(in: fixture.text, mayBeIncomplete: incomplete)
    } catch LanguageToolChecker.Trouble.serverNotRunning {
      print("No LanguageTool server on localhost:8081. Start it with:")
      print("  /opt/homebrew/opt/languagetool/bin/languagetool-server \\")
      print("    --config /opt/homebrew/etc/languagetool/server.properties --port 8081 --allow-origin")
      exit(2)
    } catch {
      print("ERR   \(padded(fixture.shape.rawValue, 10))  \(error)  — \(fixture.text)")
      continue
    }
    let elapsed = (clock.now - started).components
    let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15

    let outcome = judge(fixture, result, milliseconds)
    outcomes.append(outcome)

    print("\(outcome.failed ? "FAIL" : "ok  ")  \(padded(fixture.shape.rawValue, 10))  \(padded("\(Int(milliseconds))ms", 7))  \(fixture.text)")
    for correction in result.corrections {
      let tag = outcome.extra.contains(correction) ? " ~" : "  "
      print("      \(tag) \(padded(correction.kind.slug, 12)) \(padded(correction.ruleID ?? "-", 26)) “\(correction.original)” → “\(correction.replacement)”")
      print("                      \(correction.rule)")
      if !correction.alternatives.isEmpty {
        print("                      or: \(correction.alternatives.joined(separator: " · "))")
      }
    }
    for missed in outcome.missed { print("      -- missed: “\(missed)”") }
    for (correction, reason) in result.discarded {
      print("      xx \(padded(reason.rawValue, 15)) “\(correction.original)” → “\(correction.replacement)”")
    }
  }

  let failures = outcomes.filter(\.failed)
  let timings = outcomes.map(\.milliseconds)

  print("")
  print("\(outcomes.count - failures.count)/\(outcomes.count) fixtures passed")
  for shape in [Fixture.Shape.sentence, .truncated, .fragment] {
    let group = outcomes.filter { $0.fixture.shape == shape }
    print("  \(padded(shape.rawValue, 10)) \(group.filter { !$0.failed }.count)/\(group.count)")
  }
  print("")
  print("latency  p50 \(Int(percentile(timings, 50)))ms   p90 \(Int(percentile(timings, 90)))ms   max \(Int(timings.max() ?? 0))ms")
  print("shown    \(outcomes.flatMap(\.result.corrections).count) corrections, of which \(outcomes.flatMap(\.extra).count) nobody asked for")
  print("dropped  \(outcomes.flatMap(\.result.discarded).count) before reaching the screen")
}
