import CorrectionEngine

/// Which alphabet the text is in decides whether it gets checked at all, so getting this wrong is
/// either a Bulgarian sentence covered in nonsense suggestions or an English one never checked.
func runScriptChecks() -> Bool {
  let sentences: [(text: String, expected: Script)] = [
    ("watch me as i type", .latin),
    ("Здравей, как си?", .cyrillic),
    ("Утре ще изпратя фактурата", .cyrillic),

    // Mixed. The alphabet most of the letters are in wins, so one borrowed word does not flip a
    // sentence either way.
    ("Ще ти пратя invoice-а утре", .cyrillic),
    ("The Bulgarian for hello is здравей", .latin),

    // Accented Latin is still Latin — the rules and the spellers cope with it.
    ("Voilà, c'est déjà fait", .latin),

    // Neither alphabet, and both refused the same way.
    ("Καλημέρα σε όλους", .other),
    ("これはテストです", .other),

    // Nothing with a letter in it.
    ("", .wordless),
    ("12:30 — 14:00", .wordless),
    ("🎉🎉🎉", .wordless),
  ]

  let words: [(text: String, expected: Bool)] = [
    ("invoice", true),
    ("здравей", false),
    ("invoice-а", false),  // a Cyrillic article stuck on a Latin word

    // Not letters, so they decide nothing. The empty string matters most: a correction that only
    // inserts a comma has no original text, and refusing those would drop half of what is found.
    ("", true),
    ("Wi-Fi 6", true),
    ("£29.99", true),
  ]

  var failures = 0

  for (text, expected) in sentences {
    let got = Script.of(text)
    let ok = got == expected
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL")  \(padded("\(got)", 9)) “\(text)”")
    if !ok { print("        expected \(expected)") }
  }

  print("")

  for (text, expected) in words {
    let got = Script.isEntirelyLatin(text)
    let ok = got == expected
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL")  \(padded(got ? "latin" : "not", 9)) “\(text)”")
    if !ok { print("        expected \(expected ? "latin" : "not")") }
  }

  let total = sentences.count + words.count
  print("")
  print("\(total - failures)/\(total) alphabet cases passed")
  return failures == 0
}
