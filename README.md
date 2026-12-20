# Élan 🇨🇦: French for the TCF Canada / TEF Canada (goal: CLB 7)

A free, open-source iPhone app for spaced repetition, built for one goal: getting to **CLB 7 / NCLC 7** in French with as little friction as possible.

* **2,414 cards** ready inside the app: grammar, connectors, oral and written exam phrases, 15 vocabulary topics, false friends, Québec French and production sentences. Each card has an example, a translation, usage notes and a memory trick.
* **FSRS-5 scheduling.** This is the modern algorithm Anki also offers. It shows each card right before you would forget it.
* **Built for procrastinators:**
  * The app opens straight into your cards.
  * Tapping a reminder starts a session.
  * A "Juste 10 cartes (2 min)" button is always there.
  * The red badge on the icon shows how many cards are waiting.
  * Swipe right if you knew it, left if you forgot.
  * By default there are 2 buttons.
* **French audio** on every card, using the best voice installed on your iPhone (fr-CA or fr-FR).
* **Exam tab:**
  * Every oral and written task of the TCF Canada and TEF Canada.
  * An official-length timer and random topics.
  * A voice recorder so you can listen back to yourself.
  * A live word counter with each task's limits, plus a review checklist.
* **Progress tab:** your streak, a 7-day forecast, your success rate, progress per deck, the cards that keep slipping away, and a countdown to your exam.
* **No account, no ads, no server.** Everything stays on your iPhone. You can back up and restore with a JSON file.

## Install (free, no Mac needed)

See **[INSTALL.md](INSTALL.md)**. In short, GitHub's free Mac machines build `Elan.ipa`, and AltStore installs it.

## Add or fix cards

All cards live in plain text files in `content/` (one card per line, the format is explained in `tools/build_cards.py`). To edit one:

1. Edit a file directly on GitHub (pencil icon).
2. Commit the change.
3. A new `Elan.ipa` appears in **Releases** a few minutes later.

## Project layout

| Path | What it is |
|---|---|
| `Sources/` | SwiftUI app (iOS 16+) |
| `Resources/` | `cards.json` (generated), grammar diagrams, app icon |
| `content/` | Human-editable card files (source of truth) |
| `tools/build_cards.py` | `content/*.txt` → `Resources/cards.json` |
| `project.yml` | XcodeGen project description |
| `.github/workflows/build.yml` | Builds the unsigned `.ipa` and publishes a Release |

Licence: MIT.
