import CorrectionEngine

/// What gets left alone, and — just as important — what does not. A pattern here that reaches too
/// far is worse than one that reaches too short: it silently stops correcting ordinary prose, and
/// nothing on screen says why.
func runVerbatimChecks() -> Bool {
  let cases: [(text: String, expected: [String])] = [
    ("read app/Sources/CaretCoach/Settings.swift please", ["app/Sources/CaretCoach/Settings.swift"]),
    ("the userName field is wrong", ["userName"]),
    ("Please open https://github.com/todor/caret-coach now", ["https://github.com/todor/caret-coach"]),
    ("check dext.com/invoices for the detials", ["dext.com/invoices"]),
    ("mail it to someone@example.com today", ["someone@example.com"]),
    ("open ~/Sites/caret-coach and run ./bin/bundle", ["~/Sites/caret-coach", "./bin/bundle"]),
    ("set max_retry_count to 5", ["max_retry_count"]),
    ("see #general and ping @todor about it", ["#general", "@todor"]),
    ("we are on v6.8.1 of it now", ["v6.8.1"]),
    ("the API returned 0xDEADBEEF yesterday", ["0xDEADBEEF"]),
    ("use the `git rebase` command", ["`git rebase`"]),
    ("it runs on macOS and iOS", ["macOS", "iOS"]),

    // Ordinary prose, which must come back with nothing matched at all. "and/or" is the one that
    // catches a path pattern written as "anything with a slash in it", and the missing space after
    // a full stop is a real mistake that a loose domain pattern would swallow.
    ("I want to fix this bug tomorrow", []),
    ("the invoice was paid and/or refunded", []),
    ("It depends of the account settings", []),
    ("I finished the report.Then I sent it", []),
    ("that costs £29.99 including tax", ["29.99"]),
  ]

  var failures = 0
  for (text, expected) in cases {
    let got = Verbatim(in: text).matches(in: text)
    let ok = got == expected
    if !ok { failures += 1 }

    print("\(ok ? "ok  " : "FAIL")  “\(text)”")
    print("        left alone: \(got.isEmpty ? "nothing" : got.joined(separator: " · "))")
    if !ok {
      print("        expected:   \(expected.isEmpty ? "nothing" : expected.joined(separator: " · "))")
    }
  }

  print("")
  print("\(cases.count - failures)/\(cases.count) verbatim cases passed")
  return failures == 0
}
