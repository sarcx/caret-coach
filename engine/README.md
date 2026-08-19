# CorrectionEngine — M1

The correction engine on its own, with a fixture harness and no UI. It exists to answer one
question with evidence: what can actually correct this writer's English and explain the rule?

**It has answered.** LanguageTool beats Apple's on-device model on every axis that matters —
17/25 fixtures at 13 ms with correct explanations, against 14/22 at 2449 ms with explanations that
are frequently wrong. The model back ends are kept so the comparison stays reproducible.

## Running it

```sh
swift build
swift run fixtures --languagetool   # the chosen engine
swift run fixtures                  # Apple's model, structured output
swift run fixtures --plain          # Apple's model, plain rewrite
swift run fixtures --schema         # print the JSON schema the model is constrained to
```

All three modes run the same corpus with the same pass conditions, and exit non-zero on failure.

`--languagetool` needs a server on `localhost:8081`:

```sh
brew install languagetool
/opt/homebrew/opt/languagetool/bin/languagetool-server \
  --config /opt/homebrew/etc/languagetool/server.properties --port 8081 --allow-origin
```

The two model modes need Apple Intelligence switched on in System Settings. Full Xcode is not
required for any of them — see below.

## What the harness asserts

Each fixture is a piece of text plus the spans that must be flagged in it. An empty list of spans
means the text is correct as written and *nothing* may be flagged.

Three shapes of input, because corrections arrive while the writer is still typing:

| Shape | What it is | The trap it tests |
| --- | --- | --- |
| `sentence` | A whole sentence | Ordinary proofreading |
| `truncated` | Cut off mid-clause | Inventing an ending, or reporting the missing one as a mistake |
| `fragment` | A bullet, heading, or title | Demanding a subject and a verb from text that is correct as a fragment |

A fixture fails when a required span is missed, when the model quotes text that is not in the
input, or when it flags something extra in a `truncated` or `fragment` input. Extra findings on a
full sentence are printed with a `~` but do not fail — they may well be right.

## Why the schema is written out by hand

`@Generable` would generate `CorrectionReport.schema` for us, but its compiler plugin
(`FoundationModelsMacros`) ships only with full Xcode, not with the Command Line Tools. The
framework itself *is* in the CLT SDK, so building the schema through `DynamicGenerationSchema`
keeps the whole project buildable with no Xcode install. If Xcode arrives later, the macro can
replace `Correction.swift`'s schema block without changing anything else.

## Known cost to revisit

`Corrector.corrections(in:)` creates a new `LanguageModelSession` per call. A session records
every prompt and response in a transcript, so reusing one across hundreds of clauses would walk
into the fixed 4096-token context window. Per-call sessions avoid that but pay a setup cost on
each request; once M1 has real latency numbers, the answer is likely a session that is recycled
after N clauses, with `prewarm()` on the replacement.
