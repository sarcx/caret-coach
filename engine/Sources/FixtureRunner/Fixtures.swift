struct Fixture {
  enum Shape: String {
    case sentence
    case truncated
    case fragment
  }

  let text: String
  let shape: Shape

  /// Spans that must be flagged. Empty means the text is correct as written and nothing at all
  /// may be flagged.
  let mustFlag: [String]

  var mustBeClean: Bool { mustFlag.isEmpty }
}

/// Whole sentences, cut off clauses, and deliberate fragments. The writer's own sentences where
/// possible — several are taken verbatim from messages Todor sent while planning this app.
let fixtures: [Fixture] = [

  // --- whole sentences, real ones ---

  Fixture(
    text: "I want macOS app that it uses the apple inteligence that it does grammar and lexical corrections while i'm typing",
    shape: .sentence,
    // The lowercase pronoun is flagged as the single word "i", not as "i'm".
    mustFlag: ["want macOS app", "that it uses", "inteligence", "i"]),

  Fixture(
    text: "350ms latenacy is fine",
    shape: .sentence,
    mustFlag: ["latenacy"]),

  // "whach" is one edit from "which" and two from "watch". LanguageTool's speller therefore never
  // offers the word actually meant, which is why Apple's contextual speller gets a say.
  Fixture(
    text: "whach me as i type",
    shape: .sentence,
    mustFlag: ["whach", "i"]),

  Fixture(
    text: "I have a question about the invoice, can you help me with it?",
    shape: .sentence,
    mustFlag: []),

  Fixture(
    text: "The payment reference was generated twice for the same transaction.",
    shape: .sentence,
    mustFlag: []),

  // --- not English at all ---

  // Every rule, both spellers and the model are English. Handed Bulgarian they do not fall silent,
  // they answer confidently, so the alphabet decides before any of them are asked.
  Fixture(
    text: "Утре ще изпратя фактурата",
    shape: .sentence,
    mustFlag: []),

  // Mixed, and a Cyrillic article stuck onto a Latin word is the case that catches a filter written
  // as "does it contain any Latin letters".
  Fixture(
    text: "Ще ти пратя invoice-а утре",
    shape: .sentence,
    mustFlag: []),

  // The other direction, which the alphabet check must not break: an English sentence stays checked
  // when one Bulgarian word is quoted inside it.
  Fixture(
    text: "The Bulgarian for hello is здравей and i use it daily",
    shape: .sentence,
    mustFlag: ["i"]),

  // --- not prose: URLs, paths, identifiers ---

  Fixture(
    text: "Please open https://github.com/todor/caret-coach and read the notes",
    shape: .sentence,
    mustFlag: []),

  // The case the whole filter exists for. LanguageTool handles the path but still flags the
  // "CaretCoach" inside it, and accepting that suggestion would break the path.
  Fixture(
    text: "Read app/Sources/CaretCoach/Settings.swift before the meeting",
    shape: .sentence,
    mustFlag: []),

  Fixture(
    text: "The userName field is set by the client",
    shape: .sentence,
    mustFlag: []),

  // The other direction: a link in the sentence must not stop the sentence being checked.
  Fixture(
    text: "I sended the link https://dext.com/invoices to you",
    shape: .sentence,
    mustFlag: ["sended"]),

  // --- whole sentences, the patterns a Bulgarian speaker hits most ---

  Fixture(
    text: "I opened pull request yesterday and nobody reviewed it.",
    shape: .sentence,
    mustFlag: ["pull request"]),

  Fixture(
    text: "It depends of the account settings.",
    shape: .sentence,
    mustFlag: ["depends of"]),

  Fixture(
    text: "This is the service that it validates the credentials.",
    shape: .sentence,
    mustFlag: ["that it"]),

  Fixture(
    text: "Yesterday I am fixing the flaky spec for two hours.",
    shape: .sentence,
    mustFlag: ["am fixing"]),

  Fixture(
    text: "Always I forget to run the codegen before committing.",
    shape: .sentence,
    mustFlag: ["Always I"]),

  Fixture(
    text: "I need more informations about the failing job.",
    shape: .sentence,
    mustFlag: ["informations"]),

  Fixture(
    text: "He explained me the difference between the two accounts.",
    shape: .sentence,
    mustFlag: ["explained me"]),

  // --- cut off mid-clause: nothing here is finished, and that is not a mistake ---

  Fixture(
    text: "I want to send the",
    shape: .truncated,
    mustFlag: []),

  Fixture(
    text: "Can you review the pull request when you",
    shape: .truncated,
    mustFlag: []),

  Fixture(
    text: "We should probably deploy this after the",
    shape: .truncated,
    mustFlag: []),

  Fixture(
    text: "The reference is generated in the service, but only when",
    shape: .truncated,
    mustFlag: []),

  // --- cut off mid-clause, with a mistake already visible in what is written ---

  Fixture(
    text: "I want fix this bug",
    shape: .truncated,
    mustFlag: ["want fix"]),

  Fixture(
    text: "She is responsible of the",
    shape: .truncated,
    mustFlag: ["responsible of"]),

  // --- fragments that are correct English as fragments ---

  Fixture(
    text: "Open questions",
    shape: .fragment,
    mustFlag: []),

  Fixture(
    text: "Verification commands",
    shape: .fragment,
    mustFlag: []),

  Fixture(
    text: "Ship the invoice fix",
    shape: .fragment,
    mustFlag: []),

  // "self-assessment" takes a hyphen — this fixture was wrong when first written, and the model
  // was right to change it.
  Fixture(
    text: "Seed self assessment accounts without taxes",
    shape: .fragment,
    mustFlag: ["self assessment"]),

  Fixture(
    text: "Highlight draft invoices catalog in sidebar",
    shape: .fragment,
    mustFlag: []),

  Fixture(
    text: "no cloud fallback, ever",
    shape: .fragment,
    mustFlag: []),

  // --- fragments with a real mistake, which must still be caught ---

  Fixture(
    text: "Recieve the invoices",
    shape: .fragment,
    mustFlag: ["Recieve"]),

  Fixture(
    text: "Validate Qonto credentials befor calling the API",
    shape: .fragment,
    mustFlag: ["befor"]),
]
