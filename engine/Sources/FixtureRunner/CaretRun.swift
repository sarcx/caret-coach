import CorrectionEngine

/// Where the caret lands after a correction is applied. Pure arithmetic, and the kind that is
/// wrong by one without ever looking wrong — which is why it is not left to be checked by hand in
/// a running app.
func runCaretChecks() -> Bool {
  let cases: [(name: String, position: Int, start: Int, length: Int, wording: String, expected: Int)] = [
    // The ordinary case: the writer is at the end of what they typed, and the fix is behind them.
    // "I sended it" → "I sent it", so the end moves from 11 to 9.
    ("shorter replacement behind the caret", 11, 2, 6, "sent", 9),
    ("longer replacement behind the caret", 11, 2, 6, "dispatched", 15),
    ("same length behind the caret", 18, 0, 5, "watch", 18),

    // An inserted comma has no span of its own, and pushes everything after it along by one.
    ("insertion behind the caret", 11, 5, 0, ",", 12),

    // Nothing ahead of the caret concerns it.
    ("replacement after the caret", 1, 2, 6, "sent", 1),
    ("caret exactly at the start of the span", 2, 2, 6, "sent", 2),

    // At the far edge the caret is behind the span, so it slides: 8 + 4 - 6.
    ("caret exactly at the end of the span", 8, 2, 6, "sent", 6),

    // Inside the replaced span there is no exact answer, so it goes to the end of the new wording.
    ("caret inside the span", 5, 2, 6, "sent", 6),

    // UTF-16, not characters. An emoji is two units and é composed is one, so counting characters
    // would drift by one every time either goes past.
    ("emoji replacement is two units wide", 11, 2, 6, "👍", 7),
    ("accented letter is one unit wide", 11, 2, 6, "café", 9),

    // A deletion: the span goes away entirely.
    ("replaced with nothing", 11, 2, 6, "", 5),
  ]

  var failures = 0
  for (name, position, start, length, wording, expected) in cases {
    let got = Caret.moved(position, whenReplacing: start, length, with: wording)
    let ok = got == expected
    if !ok { failures += 1 }

    print("\(ok ? "ok  " : "FAIL")  \(padded("\(position) → \(got)", 10)) \(name)")
    if !ok { print("        expected \(expected)") }
  }

  print("")
  print("\(cases.count - failures)/\(cases.count) caret cases passed")
  return failures == 0
}
