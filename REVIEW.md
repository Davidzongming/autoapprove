# Code review, December 24, 2026

Work is on branch `claude/hopeful-lovelace-stggkd`, starting from `main` at 0.7.2 (build 22). Nothing was merged, and the version number was not changed. [docs/OVERVIEW.md](docs/OVERVIEW.md) explains the app and the terms used here.

**Before you use this build:** none of it has run on a Mac. Run `bash build.sh` and `bash check.sh`, then leave dry run on for a while, because the red line and Always allow rules are now stricter and some cards you are used to seeing approved may stay pending.

## How it was done

Three read-only reviewers each took one area: card rules, live Accessibility code with the press gate, and app state with scripts. Their findings were merged, checked again and ranked. Each confirmed bug then got a failing check, a fix, a run of all checks that work on Linux, and its own commit. Exceptions are marked in the table. A fourth reviewer who had not seen the earlier findings then read the whole diff.

## Bugs fixed

Critical means a wrong press on a sensitive card, high a wrong standing grant or lost protection, medium a card or run that gets stuck or lost data, low the rest.

| # | Severity | What went wrong | Commit |
| --- | --- | --- | --- |
| 1 | Critical | Ordinary wording for sending, paying, unsubscribing and production passed the red line ("email the landlord", 发一封邮件, 转账) | `4b6d40d` |
| 2 | High | Always allow was possible on requests with write verbs the list did not know | `ef4a52f` |
| 3 | High | Computer control cards in other wordings, or with invisible characters around the names, were not recognised and could get Always allow | `a0c31cd` |
| 4 | High | When only one copy of a request showed the write wording, the other copy could still get Always allow | `67af986` |
| 5 | High | A read verb in the task description or connector name ("Google Search") was enough for Always allow | `88916ea` |
| 6 | High | Opening a card's details gave it a new identity, which dropped its hold, its quarantine and its click budget | `7afc9ee` |
| 7 | Medium | A card that was gone stayed in the gate while any other card was pending, so the same request later could be held back | `86cc2f2` |
| 8 | Medium | Harmless words blocked cards ("reproduction", 开发给) | `ea55598` |
| 9 | Medium | Always allow audit lines were missing from the main log when the run ended during the press | `612a5ae` |
| 10 | Medium | The warning that the app had paused itself disappeared too early | `e9a9a58` |
| 11 | Medium | The task description was missing from logged card summaries | `503295c` |
| 12 | Medium | A pressed card was logged as gone when its details had only been opened | `1e617c3` |
| 13 | Medium | The chosen target was erased when Muse was missing at launch | `7dc9f4d` |
| 14 | Low | Dry run wrote a log line about every 1.7 seconds with two cards waiting | `b6dbc48` |
| 15 | Medium | Muse quitting just as a scan started paused the app for good | `e29f470` |
| 16 | Medium | A corrupt or missing `state.json` turned Launch at Login back on and was overwritten | `20478ce` |
| 17 | Medium | A failed copy of the old Muse Clicker data was never tried again | `79949be` |
| 18 | Medium | "SMTPSend", invisible characters inside a word and full-width letters passed the red line | `2660d45` |
| 19 | Low | Copies that differ only in invisible characters counted as two requests | `29eed62` |
| 20 | Low | Four pauses during a re-check put a card on a 600-second cooldown | `a65b99f` |
| 21 | Low | Dropdown samples cut short by the time limit looked complete | `bd42a1d` |
| 22 | Low | A button labelled only by its help text was found but never pressed. **No failing check:** needs macOS | `80ef9de` |
| 23 | Medium | An interrupted `build.sh` could delete the published app | `a553091` |
| 24 | Low | The Accessibility indicator stayed green after the permission was revoked. **No failing check:** needs macOS | `02071ec` |
| 25 | Low | `check.sh` never compiled `App.swift`, skipped the package checks silently and resolved image paths wrongly. Checked by hand with stand-in tools | `c11ef4c` |

## Independent review of the diff

In progress. Its results will be added here.

## Test results

Run on Linux with Swift 6.0.3 and small stand-ins for three Apple modules (not in the repository).

| Check | Result |
| --- | --- |
| `RulesChecks`, `WorkflowChecks`, `SettingsChangeChecks`, `CrossSpaceChecks`, `RunStateChecks`, `RecoveryChecks`, `MuseCardsChecks` | Pass, before the first change and after every fix |
| `Checks/BuildScriptCheck.sh` (new) | Passes; fails with the old `build.sh` |
| Each new check against the old behaviour | Fails, as it should |
| Type-check of the whole app in release configuration | Passes, but against hand-written stand-ins for AppKit and Accessibility, not Apple's SDK |
| `check.sh` | Its flow was run with stand-in tools only |

## Not tested

- Anything on macOS: `build.sh` and `check.sh` with Apple's compiler, signing, and `CaptureChecks`, which needs ScreenCaptureKit.
- Anything against the real Muse app: finding the window, reading cards, pressing.
- The changes in `App.swift` and `MuseMainAX.swift`. Where possible the decision was moved into plain functions that are checked; the code that calls them is only type-checked.
- Whether real red-line cards use the words that were added. The log does not keep the text of blocked cards, so the word lists are based on ordinary usage.

## Suspected, not fixed

- **A card could change between the last read and the press.** If Muse reuses the same button for a new request within that moment, the press goes to the new request. Reading the text again just before the press would narrow the gap, not close it.
- If Muse nests one request group in another, text on the outer group is ignored, including red-line words.
- Read failures at an exact interval could keep two waiting cards from ever getting two stable reads. Seen only in a simulation.
- macOS may slow the scan timer when the app is in the background (App Nap).
- A Muse window with more than 2,700 elements is never read.
- If the 需要审核 panel stays visible with an empty list, or an answered request stays on screen without buttons, a gone card is not recognised as gone.
- A button label wrapped in invisible characters is not recognised. The card is then left alone, so this is safe.

## Choices made without asking

- "email", "message" and "text" count as sending only before the, him, her, them, us, me or everyone. "Read the email from Anna" stays allowed, but "message Anna" passes the red line.
- "paid" and "bought" are not red-line words, because "search paid invoices" is a read.
- Publishing and posting (发布, post, share) rule out Always allow but are not a red line.
- Two requests with the same label and question share one hold and one budget, because nothing else tells them apart.
- The card fingerprint is unchanged, so old and new log lines can be compared.
- The version number, README release status and release files were left alone. The README has a section on the unreleased changes.
- A changed setting still shows the 已自行暂停 warning while the app is running, since it was not clear whether that is intended.

## Open questions

1. Should publishing and posting be a red line?
2. "Allow access to …" counts as read-only and can get Always allow. Is that what you want?
3. Should the app show 已自行暂停 when it stopped because you changed a setting?
4. Should names count as recipients ("message Anna")? It would also block some harmless cards.
5. Can you save the text of a real red-line card? It would show whether the word lists match what Muse writes.

## Five features to consider next

None of these are built. They are in the order I would do them.

1. **Record why a card was left alone.** Keep the matched word and the card text for red-lined and skipped cards, in a local file only you can read. Today a blocked card leaves almost no trace, so neither missed nor false blocks can be corrected. Small.
2. **Tell the user when a card needs them.** Show a macOS notification and a menu bar count when a red-lined or skipped card is waiting. Otherwise Muse can wait for hours without anyone noticing. Small.
3. **Run the checks on a Mac for every push.** A GitHub Actions macOS job with `check.sh` and an unsigned build would cover what could not be tested here. Small to medium; the signing step needs a test mode.
4. **Rules the user can edit.** Extra red-line words, and a choice per connector: never press, ordinary Allow only, or Always allow for reads. The word lists are fixed in code today. Medium.
5. **Replay real cards as tests.** Turn saved card samples, with private text removed, into check fixtures. New rules could then be tried on every card seen so far before they go live. Medium; builds on number 1.
