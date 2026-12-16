# Wend

A macOS link router: the default browser on paper, it sends every clicked
link to the right browser, browser profile or native app by a config file,
and asks with a keyboard picker when unsure. Swift 6, SwiftUI + AppKit,
SwiftPM, macOS 14+. No Xcode project, no dependencies.

Read in this order before touching code: [PRODUCT.md](PRODUCT.md) (why),
[docs/SPEC.md](docs/SPEC.md) (what, with the hard rules), then the plan you
are executing in [docs/plans/](docs/plans/). Once Task 10 of plan 1 is done,
the approved screens are in `mockups/`.

## Working through a plan

- Do the tasks in order. Tick each `- [ ]` step in the plan file as you
  finish it; the plan file is the progress record.
- Test first: write the test, see it fail, implement, see it pass.
- Do not add features, options or abstractions the plan does not name.
- If a step is wrong or impossible (an API differs, a format changed), stop,
  write what you found under that step, and ask the owner. Do not improvise
  around the spec's hard rules.
- When something does not work, first check you are testing what you think:
  the right build, the right directory, the right fixture.

## Tests and build

    swift build
    swift test
    swift run wend test https://example.com
    Scripts/bundle.sh [--install]

Tests use swift-testing (`import Testing`). They never read the owner's
`~/Library/Application Support`, never launch a browser or app, and never
change the default browser.

## Privacy in this repository

Fixtures, examples and docs use made-up clients, workspaces and people
(Acme, Northwind, Kate). Never commit a real profile name, Slack team id,
email or URL from the owner's machine.

## Commits

- Commit to `main` after each task.
- Message: short, lowercase first word, no trailers, no tool mentions.

## Codex review gates

Plans mark **Codex review gate** points. At each gate, before the next task:

1. Ask Codex for a review (T3 `delegate_task` with the Codex provider) with
   this prompt, filling the brackets:

   > Review only: do not edit or create files. Repository: [absolute
   > path of this checkout]. Read AGENTS.md, docs/SPEC.md and
   > [plan file], then the changes of [tasks N–M] (`git diff [base]..HEAD`).
   > Report, most severe first, with file:line: (1) violations of the spec's
   > hard rules; (2) inputs from the plan's Review focus list, or any other
   > realistic input, that crash the program, lose a link or open it in the
   > wrong place; (3) behaviour without a test. Maximum 400 words. No praise.

2. Fix every finding you agree with, test first.
3. Write `docs/reviews/gate-<n>.md`: each finding in one line, and for each
   either "fixed" or the one-line reason it was rejected.
4. If Codex is unavailable, say so to the owner and continue; do not skip
   silently and do not replace it with your own review.

If you are Codex and were asked for this review: you edit nothing.
