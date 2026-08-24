import CorrectionEngine
import Foundation

/// Which way of asking gets the intended word? The cases are typos where the word meant is two or
/// more edits away, which is where both spellers give up: they generate candidates one edit out and
/// never reach the right answer.
func runOracleChecks() async {
  guard WordOracle().isAvailable else {
    print("Apple Intelligence is not available, so there is nothing to ask.")
    exit(2)
  }

  let cases: [(sentence: String, typo: String, wanted: String)] = [
    ("whach me as i type", "whach", "watch"),
    ("I need to sedn the invoice today", "sedn", "send"),
    ("can you revew the pull request", "revew", "review"),
    ("the paymnet was late", "paymnet", "payment"),
    ("we shuold deploy on Friday", "shuold", "should"),
    ("I forgot the atachment", "atachment", "attachment"),
    ("lets meet in the confrence room", "confrence", "conference"),
    ("the sevrer is down again", "sevrer", "server"),
  ]

  print("── candidates generated from the system dictionary ──")
  for (_, typo, wanted) in cases {
    let candidates = WordCandidates.near(typo)
    let has = candidates.contains(wanted) ? "has it " : "MISSING"
    print("\(has)  \(padded(typo, 11)) \(candidates.joined(separator: ", "))")
  }

  let clock = ContinuousClock()

  for approach in WordOracle.Approach.allCases {
    let oracle = WordOracle(approach: approach)
    var right = 0
    var timings: [Double] = []

    print("")
    print("── \(approach.rawValue) " + String(repeating: "─", count: max(0, 40 - approach.rawValue.count)))

    for (sentence, typo, wanted) in cases {
      let started = clock.now
      let got = await oracle.intendedWord(for: typo, in: sentence)
      let elapsed = (clock.now - started).components
      timings.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)

      let ok = got?.lowercased() == wanted.lowercased()
      if ok { right += 1 }

      print("\(ok ? "ok  " : "FAIL")  \(padded("\(Int(timings.last ?? 0))ms", 7)) “\(typo)” → \(got.map { "“\($0)”" } ?? "nothing")\(ok ? "" : "   wanted “\(wanted)”")")

      if !ok {
        let raw = await oracle.rawAnswer(for: typo, in: sentence) ?? ""
        print("        model said: “\(raw.replacingOccurrences(of: "\n", with: " ").prefix(60))”")
      }
    }

    print("\(right)/\(cases.count) right   p50 \(Int(percentile(timings, 50)))ms")
  }
}
