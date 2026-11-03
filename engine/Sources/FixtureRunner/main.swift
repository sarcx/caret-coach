import CorrectionEngine
import Foundation

struct Outcome {
  let fixture: Fixture
  let result: CorrectionResult
  let milliseconds: Double
  let missed: [String]
  let extra: [Correction]

  var failed: Bool {
    if !missed.isEmpty { return true }
    // A fixture with nothing to flag has to come back clean whatever its shape, which is what
    // "empty means nothing at all may be flagged" was always meant to say.
    if fixture.mustBeClean { return !extra.isEmpty }
    // Noise on a fragment or a cut-off clause is the failure this harness exists to catch.
    return !extra.isEmpty && fixture.shape != .sentence
  }
}

func words(_ text: String) -> [String] {
  text.lowercased()
    // Hyphens stay inside words: adding one is itself a correction ("self assessment" →
    // "self-assessment"), so splitting on it would hide the fix.
    .split { !$0.isLetter && !$0.isNumber && !"'’-".contains($0) }
    .map(String.init)
}

/// Whole-word containment. Substring matching is not good enough here: "before" contains "befor",
/// so a fixed spelling would read as still broken.
func contains(_ haystack: [String], _ needle: [String]) -> Bool {
  guard !needle.isEmpty, haystack.count >= needle.count else { return false }
  return (0...(haystack.count - needle.count)).contains { start in
    Array(haystack[start..<(start + needle.count)]) == needle
  }
}

func overlaps(_ span: String, _ requirement: String) -> Bool {
  let a = words(span)
  let b = words(requirement)
  return contains(a, b) || contains(b, a)
}

func judge(_ fixture: Fixture, _ result: CorrectionResult, _ milliseconds: Double) -> Outcome {
  Outcome(
    fixture: fixture,
    result: result,
    milliseconds: milliseconds,
    missed: fixture.mustFlag.filter { requirement in
      !result.corrections.contains { overlaps($0.original, requirement) }
    },
    extra: result.corrections.filter { correction in
      !fixture.mustFlag.contains { overlaps(correction.original, $0) }
    })
}

func percentile(_ values: [Double], _ p: Double) -> Double {
  guard !values.isEmpty else { return 0 }
  let sorted = values.sorted()
  return sorted[min(sorted.count - 1, Int((p / 100) * Double(sorted.count)))]
}

func padded(_ text: String, _ width: Int) -> String {
  text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

// MARK: - run

if CommandLine.arguments.contains("--schema") {
  print(Corrector.schemaDescription)
  exit(0)
}

// Pure logic, no server and no model needed — so they run before the check for one.
if CommandLine.arguments.contains("--clauses") {
  exit(runClauseChecks() ? 0 : 1)
}

if CommandLine.arguments.contains("--script") {
  exit(runScriptChecks() ? 0 : 1)
}

if CommandLine.arguments.contains("--verbatim") {
  exit(runVerbatimChecks() ? 0 : 1)
}

if CommandLine.arguments.contains("--caret") {
  exit(runCaretChecks() ? 0 : 1)
}

do {
  try Corrector.check()
} catch {
  switch error {
  case .appleIntelligenceNotEnabled:
    print("Apple Intelligence is switched off. Turn it on in System Settings, then run again.")
  case .modelNotReady:
    print("The on-device model is still downloading. Try again once it has finished.")
  case .deviceNotEligible:
    print("This Mac cannot run Apple Intelligence.")
  case .unknownReason:
    print("The model is unavailable for a reason this build does not recognise.")
  }
  exit(2)
}

if CommandLine.arguments.contains("--spellers") {
  await runSpellerBreakdown()
  exit(0)
}

if CommandLine.arguments.contains("--oracle") {
  await runOracleChecks()
  exit(0)
}

// The engine as the app will use it: LanguageTool plus the personal rules.
if CommandLine.arguments.contains("--check") {
  await runLanguageTool(personalRules: true)
  exit(0)
}

// LanguageTool alone, to keep the comparison against the model honest.
if CommandLine.arguments.contains("--languagetool") {
  await runLanguageTool(personalRules: false)
  exit(0)
}

if CommandLine.arguments.contains("--plain") {
  await runPlain()
  exit(0)
}

let corrector = Corrector()
let clock = ContinuousClock()

print("Warming up the model (excluded from the timings)…")
_ = try? await corrector.corrections(in: "The invoice was paid.")

var outcomes: [Outcome] = []
var errors = 0

for fixture in fixtures {
  let started = clock.now
  let result: CorrectionResult
  do {
    result = try await corrector.corrections(in: fixture.text)
  } catch let failure as CorrectorFailure {
    print("ERR   \(padded(fixture.shape.rawValue, 10))  \(failure)  — \(fixture.text)")
    errors += 1
    continue
  }
  let elapsed = (clock.now - started).components
  let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15

  let outcome = judge(fixture, result, milliseconds)
  outcomes.append(outcome)

  let words = fixture.text.split(separator: " ").count
  print("\(outcome.failed ? "FAIL" : "ok  ")  \(padded(fixture.shape.rawValue, 10))  \(padded("\(Int(milliseconds))ms", 8))  \(padded("\(words)w", 5))  \(fixture.text)")

  for correction in outcome.result.corrections {
    let tag = outcome.extra.contains(correction) ? " ~" : "  "
    print("      \(tag) \(padded(correction.kind.slug, 12)) “\(correction.original)” → “\(correction.replacement)”")
    print("                      \(correction.rule)")
  }
  for missed in outcome.missed {
    print("      -- missed: “\(missed)”")
  }
  for (correction, reason) in outcome.result.discarded {
    print("      xx \(padded(reason.rawValue, 15)) “\(correction.original)” → “\(correction.replacement)”")
  }
}

// MARK: - summary

let failures = outcomes.filter(\.failed)
let timings = outcomes.map(\.milliseconds)

print("")
print("\(outcomes.count - failures.count)/\(outcomes.count) fixtures passed\(errors > 0 ? ", \(errors) errored" : "")")

for shape in [Fixture.Shape.sentence, .truncated, .fragment] {
  let group = outcomes.filter { $0.fixture.shape == shape }
  print("  \(padded(shape.rawValue, 10)) \(group.filter { !$0.failed }.count)/\(group.count)")
}

print("")
print("latency  p50 \(Int(percentile(timings, 50)))ms   p90 \(Int(percentile(timings, 90)))ms   max \(Int(timings.max() ?? 0))ms")
print("shown    \(outcomes.flatMap(\.result.corrections).count) corrections, of which \(outcomes.flatMap(\.extra).count) nobody asked for")
print("dropped  \(outcomes.flatMap(\.result.discarded).count) before reaching the screen")

exit(failures.isEmpty ? 0 : 1)
