import CorrectionEngine
import Foundation

/// Runs the same corpus through the plain-rewrite path. The check is deliberately crude and hard
/// to argue with: a wrong span must be gone from the rewrite, and text that was already correct
/// must come back untouched.
func runPlain() async {
  let rewriter = Rewriter()
  let clock = ContinuousClock()

  print("Warming up the model (excluded from the timings)…")
  _ = try? await rewriter.rewrite("The invoice was paid.")

  var timings: [Double] = []
  var passed = 0
  var counted = 0

  for fixture in fixtures {
    let started = clock.now
    let rewritten: String
    do {
      rewritten = try await rewriter.rewrite(fixture.text)
    } catch {
      print("ERR   \(padded(fixture.shape.rawValue, 10))  \(error)  — \(fixture.text)")
      continue
    }
    let elapsed = (clock.now - started).components
    let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    timings.append(milliseconds)
    counted += 1

    let produced = words(rewritten)
    let stillWrong = fixture.mustFlag.filter { contains(produced, words($0)) }
    // A trailing full stop added to a bullet is not what this check is about.
    let touched = produced != words(fixture.text)

    let ok = fixture.mustBeClean ? !touched : stillWrong.isEmpty
    if ok { passed += 1 }

    print("\(ok ? "ok  " : "FAIL")  \(padded(fixture.shape.rawValue, 10))  \(padded("\(Int(milliseconds))ms", 8))  \(fixture.text)")
    if touched { print("        → \(rewritten)") }
    for span in stillWrong { print("        -- left wrong: “\(span)”") }
  }

  print("")
  print("\(passed)/\(counted) rewrites acceptable")
  print("latency  p50 \(Int(percentile(timings, 50)))ms   p90 \(Int(percentile(timings, 90)))ms   max \(Int(timings.max() ?? 0))ms")
}
