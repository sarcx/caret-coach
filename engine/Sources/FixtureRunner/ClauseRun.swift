import CorrectionEngine

/// Clause extraction decides what live mode actually sends to the checker, and it is easy to get
/// silently wrong — an off-by-one here means correcting the wrong words in someone's note.
func runClauseChecks() -> Bool {
  let cases: [(text: String, caret: Int, expected: String?)] = [
    // The word under the caret is still being typed, so it is left out.
    ("I want fix this bug tomorr", 25, "I want fix this bug"),

    // Sentence boundaries end a clause; only the current one is checked.
    ("The invoice was paid. I want fix this", 36, "I want fix"),

    // A newline is a boundary too: in a note, each line is its own thought.
    ("Shopping list\nI need buy milk", 29, "I need buy"),

    // One word, or one partial word, is not worth checking.
    ("Hello", 5, nil),
    ("Hello wor", 9, nil),

    // A trailing space means the last word is finished.
    ("I want fix ", 11, "I want fix"),

    // Caret in the middle: nothing after it is our business yet. At 10 the caret sits just after
    // "fix", so "fix" is the word being typed and what remains behind it is "I want".
    ("I want fix this bug", 10, "I want"),
    ("I want fix this bug", 15, "I want fix"),

    // Leading whitespace after a boundary is trimmed away.
    ("Done.    I need buy milk ", 25, "I need buy milk"),
  ]

  var failures = 0
  for (text, caret, expected) in cases {
    let got = ClauseWindow.clause(in: text, caretAt: caret)?.text
    let ok = got == expected
    if !ok { failures += 1 }

    let shown = text.replacingOccurrences(of: "\n", with: "\\n")
    print("\(ok ? "ok  " : "FAIL")  caret \(padded("\(caret)", 4)) “\(shown)”")
    if !ok {
      print("        expected \(expected.map { "“\($0)”" } ?? "nothing")")
      print("        got      \(got.map { "“\($0)”" } ?? "nothing")")
    }
  }

  print("")
  print("\(cases.count - failures)/\(cases.count) clause cases passed")
  return failures == 0
}
