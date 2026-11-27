# caret-coach

> **Purely vibe-coded.** Every line was written by an AI, and not one of them has been reviewed
> by a human. Read it, run it and borrow from it with that in mind.

A macOS menu-bar app that watches what you type and corrects your English on the spot — using
Apple's on-device model, so nothing you write leaves the Mac. Apple Notes first; other apps
later, if it earns them.

## Problem

Writing in a second language means every Slack message, PR description, and email carries a
small tax: articles you forgot, prepositions that don't collocate, phrasing that is
understandable but not what a native speaker would write. macOS already flags misspellings,
and Writing Tools can rewrite a whole selection on request, but neither catches "I want fix
this" as you type, and neither tells you *which rule* you broke. Cloud grammar tools do, at
the cost of shipping everything you write to someone else's server.

## What it does

- Watches the text you are typing and marks grammar and word-choice problems as you type — a
  fraction of a second after you pause, not at the end of the sentence.
- Leaves the word still under the caret alone; half a word is not a mistake yet.
- Checks short fragments too — bullets, headings, note titles — without insisting they turn
  into full sentences.
- Offers the correction inline; one keystroke applies it. It never rewrites anything on its own.
- Explains each change and the rule behind it, in a panel you can collapse when you just want
  the fix.
- Keeps a private, local history of your corrections so the mistakes you repeat become visible.
- Runs entirely on-device via Apple Intelligence's Foundation Models framework — no network
  calls, no accounts.

## Out of scope (for now)

- Any cloud model, including as a fallback or behind an opt-in. The built app links no
  networking framework at all.
- Apps other than Notes, to begin with. Mail and TextEdit are cheap to add later; Slack and
  Chrome need a second way of reaching their text and are a separate decision.
- Languages other than English.
- Tone, style, and length rewriting — Apple's own Writing Tools already do that on demand.
- iOS / iPadOS.
- Mac App Store distribution: an app that reads other apps' text needs the Accessibility
  permission, which the store does not allow.
- Terminals, code editors, and anything that isn't prose.

## Stack

Proposed, not decided: Swift 6 + AppKit menu-bar app (non-sandboxed, locally signed), the
Accessibility API for reading and replacing text in other apps' fields, and the
FoundationModels framework with guided generation for the corrections themselves. AppKit
rather than pure SwiftUI because the caret-anchored overlay and global hotkey live in
`NSPanel`/`NSEvent` territory.

Decided, not proposed: on-device only. Everything typed into a text field is exactly the data
you don't want leaving the machine, so there is no cloud path — if the system model turns out
not to be good enough, the fallback is a larger local model, not a remote one. This is a
personal tool, so it is built and installed for one Mac.

## Status

Idea stage. Nothing built yet. Execution plan: https://claude.ai/code/artifact/2f626fe9-030a-4039-84b5-c662ed73f396
