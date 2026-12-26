# AutoApprove: overview

Written from the source of 0.7.3 (build 25), which includes the fixes listed in `REVIEW.md`. The README has the release history, live results and disclaimers. This file explains how the code works and how to run it.

## What the app does

AutoApprove is a native macOS menu bar app, written in Swift with AppKit and no package dependencies. It watches one other app, **Muse** (bundle ID `com.meta.endo`). When Muse's assistant asks for permission to do something, Muse shows an approval card with Allow and Deny buttons. AutoApprove reads those cards through the macOS Accessibility (AX) API and presses Allow for you.

It is not a code review, pull request or workflow approval tool, whatever the name suggests.

For each card it decides one of these things:

| Decision | When |
| --- | --- |
| Leave it alone (red line) | The card text mentions payment, sending or replying (also "message Anna"), unsubscribing, or production. No setting changes this. It works from word lists, so it can miss wording: so unfamiliar wording waits as well, see below. A red line on one copy of a request covers its other copies. The only exceptions are two exact forms about replies, see "Replies" below |
| Leave it alone (strict category) | The card publishes, posts or shares something, names a person next to a message, or clearly only reads about payments or production, and that category is strict (the default) |
| Leave it alone (incomplete) | Buttons are missing, duplicated or unreadable |
| Press **Always allow** | The card has that button, the question starts with a read verb, nothing on any copy mentions writing or goes beyond one plain read ("and" followed by an unknown word counts), it is not a Computer control card, and it does not ask for access unless access requests are relaxed. The only other way is the setting for Computer control, see below |
| Press the ordinary **Allow** | Everything else |

**Strengths.** Each of five categories is strict (default) or relaxed. The button 类别强度 in the window shows and changes them; a change stops the run.

| Category | Strict | Relaxed |
| --- | --- | --- |
| 发布与张贴: publishing, posting, sharing | Not pressed | Ordinary Allow |
| 提到某人的消息: a message next to a person's name | Not pressed | Ordinary Allow if every sentence on the card is a plain read. "Message Anna" is sending and stays blocked |
| 只查看付款或生产信息: payment records, pay stubs, production logs | Not pressed | Ordinary Allow if every sentence on the card is a plain read ("View payment history from last month") |
| 访问请求: "Allow access to …", 访问 | Ordinary Allow | Always allow if everything else on the card is read-only |
| 措辞未识别: a sentence or a row of the details no rule can place, a write on something that is not known to be harmless, a write under a question that only reads, or a task on a Computer control card | Not pressed | Ordinary Allow |

**Computer control** (`ScreenControl`). A setting beside the strengths, off by default, lets a card of the connector "Computer control" get Always allow when every sentence on it fits a closed list of ways to ask for control of the computer. Any other card of that connector counts as unfamiliar wording while the setting is on. Red lines, the user's own rules and the switch that turns Always allow off come first; other connectors are not affected.

**Unfamiliar wording.** The full text of such a card is saved once in a local file, whether it is pressed or not, with the unfamiliar sentences marked, so the rules can be improved from real cards. `replay-cards.sh` shows what the current rules say about the saved cards. The app does not learn from the file by itself.

**Ordinary writes.** `OrdinaryWrites` lists which verbs may go with which objects, in which apps: "create a draft", "add a label to 3 emails", "delete the event". Any other write, such as "delete my account" or "create a GitHub issue", is unfamiliar wording. Names of API methods and other rows of the details come from closed lists as well.

**Replies.** `ReplyRules` is the only way past a red line, under every setting and only to the ordinary Allow: asking whether somebody replied under a question that only reads, or drafting a reply under a question that asks to create a draft. Every sentence and every row of the card has to fit; otherwise it counts as a send.

**Other languages.** A word that mixes alphabets, or text that is mainly neither English nor Simplified Chinese, is left alone under every setting.

**The user's own rules** (`OwnRules`) can only take presses away: own red-line words, a limit per connector (ordinary Allow only, or never), and a switch that turns Always allow off altogether.

**Waiting cards.** The menu bar shows how many requests wait for the user. Each is announced once, after ten seconds, in a notification that names the connector and the reason but not the text of the card.

It makes no network calls. The interface and logs are in Chinese; it recognises cards in Chinese and English.

**Modes** (`ArmingMode`): `paused`, `dryRun` (report what would be pressed, press nothing) and `automatic`. The first launch is paused with dry run selected. Control + Option + Command + P pauses from anywhere.

## How a scan works

`AppDelegate.tick()` runs every 0.85 seconds. Steps 6, 8 and 9 are decided by `ScanLoop`, which needs no Mac and is tested as a whole.

1. **Preconditions.** The target app still matches the saved path and bundle ID, Accessibility is granted, and no other round is active. A round expires after 30 seconds.
2. **Find the window.** `MuseMainAX.capture` lists Muse's AX windows, with fallbacks for windows on another Space. It needs exactly one window whose web area is at `https://muse.ai/`. Pages under `/thread/…` are ignored.
3. **Read the tree.** `walk` copies the AX tree into plain `MuseCardNode` values. Any unreadable node fails the whole read rather than producing a partial one.
4. **Find cards.** `MuseApprovalPolicy.inspect` finds request groups by label, skips the approvals history, applies the red line and the strengths (`CardRuling.judge`), then requires one Deny button and at most one of each Allow type. Each card gets a SHA-256 fingerprint of its text.
5. **Plan.** `MuseAlwaysEligibility` and `MuseAlwaysPlanner` choose Always allow, Allow or nothing. `MuseRequestDedup` keeps one copy when Muse shows a request both in the chat and in the sidebar.
6. **Gate.** `DetectionGate` needs two identical observations in a row, then allows one press plus at most five re-presses per request. A request is identified by its label and question (`requestKey`), not by its full text, so opening its details does not start a new budget.
7. **Press.** `MuseMainAX.perform` reads everything again, checks the same card, position, owner process, red line and strengths (the ones the plan was made under), then calls `AXPress`. An Always press must first write an audit line; if that fails, it does not press.
8. **Scroll, if no card in the window can be pressed now.** When the only thing wrong with a card is that its Allow button lies outside the window, `MuseScrollPolicy` may let the app ask Muse to scroll it into view (`AXScrollToVisible`): once per request, after 30 seconds without input, only if the gate would allow a press, and never in dry run or while a card with a red line is waiting. A card held back only by a strict category does not stop it. Cards that were already there when scanning or Muse started have an unknown age and are left alone; an old card that Muse loads later can still look new. Later rounds check and press it like any other card. After a scroll, a card handled before that is missing from the window does not count as gone until it is seen again (at least five seconds after the scroll) or 600 seconds have passed.
9. **Follow up.** The result is logged, and later rounds check that the card is gone.

What the gate does after an attempt:

| Outcome | Next step |
| --- | --- |
| Press succeeded | Hold for 25 seconds, then allow a re-press if the card is still there |
| Known not sent | Refund the attempt, retry after 2, 5 and 15 seconds, then wait 600 seconds |
| Sent, result unknown | Quarantine the card for 600 seconds |
| Cancelled before sending (pause, sleep, settings change) | Refund the attempt, no waiting time |
| Six presses used | No more presses until two complete reads show the request gone |

Sleep and fast user switching suspend scanning and resume it afterwards (`RunLifecycle`).

## Structure

| File | Role |
| --- | --- |
| `Sources/App.swift` | App delegate, window, menu bar item, hotkey, timers, notifications, logging, saved settings. It carries out what `ScanLoop` decides |
| `Sources/ScanLoop.swift` | Plain logic: joins one read of Muse, the holds, scrolling, pressing, waiting cards and log lines into a list of effects |
| `Sources/MuseMainAX.swift` | All live AX work for Muse: window discovery, tree walk, planning, pressing, dropdown samples, audit file |
| `Sources/MuseCards.swift` | Pure logic: card recognition, Always eligibility, planning, dedup, audit line format, sample format |
| `Sources/Strength.swift` | The five categories, their saved strengths, and lenient loading: anything unreadable is strict |
| `Sources/OwnRules.swift` | The user's own words and connector limits. Loaded strictly: if they are damaged, the app starts paused |
| `Sources/WaitingCards.swift` | Count and notifications for cards that wait |
| `Sources/StrengthRules.swift` | `CardRuling`: red line first, then the categories; the strictest match wins |
| `Sources/ScanHealth.swift` | Round tracking, deadlines, `RuntimeApprovalPolicy` (the red line), and `Script` (look-alike letters, Traditional Chinese, other languages) |
| `Sources/Rules.swift` | Label matching, `DetectionGate`, `RunPermit` (cancellation), and the older window-wide and OCR planners |
| `Sources/Detector.swift` | AX read helpers, plus the older AX/OCR detector |
| `Sources/RunState.swift` | Saved state, sleep/wake lifecycle, data copy from the old name (Muse Clicker), pause notice |
| `Sources/SettingsChange.swift` | Detects settings edits and debounces their log line |
| `Sources/RuntimeLog.swift` | Append-only log file |
| `Sources/UnknownCards.swift` | The local record of cards with wording no rule knows |
| `Checks/` | Offline test programs, one executable each |
| `Resources/`, `signing/` | Icon and Info.plist; a local code-signing identity |

**Shipping code and legacy code.** `build.sh` defines `MUSE_MAIN_RELEASE`, which removes the screenshot, OCR and mouse-click detector from the app. `ApprovalWorkflow`, `PromptPlanner`, `OCRMatcher` and the button and context text settings belong to that older path and are kept for regression checks. `MuseDropdownWorkflow` is tested but not connected to the live app.

**Files on the user's Mac**

| Path | Content |
| --- | --- |
| `~/Library/Application Support/AutoApprove/state.json` | Settings including the strengths, arming mode and login preference. An unreadable file is kept as `state.json.bad` |
| `~/Library/Application Support/AutoApprove/captures/` | Up to 200 read-only samples of cards with a dropdown |
| `~/Library/Application Support/AutoApprove/unknown-cards.jsonl` | Full text of cards with wording no rule knows, up to 5 MB. Private: it can contain names and message text |
| `~/Library/Logs/AutoApprove.log` | Main log |
| `~/Library/Logs/AutoApprove-always-allow.log` | Audit log for Always allow presses |

## Run it

Needs macOS 15.2 or later, Apple Command Line Tools, and the Muse app.

```sh
bash signing/setup-signing.sh   # once: creates a local signing identity in the login keychain
bash build.sh                   # universal app and ZIP in dist/
open dist/AutoApprove.app
```

Then grant Accessibility, choose Muse as the target, and leave dry run on until the log shows what you expect.

## Test it

```sh
bash check.sh
```

This compiles and runs twelve check programs, type-checks the app in its release configuration, confirms that the sample-capture code contains no AX action or attribute write, lints `Info.plist`, and verifies the signature of `dist/AutoApprove.app` (it prints `SKIP` if there is none). A failed check stops with a `precondition` message. `bash check.sh /path/to/image.png` also runs the OCR matcher on an image.

| Program | Covers |
| --- | --- |
| `RulesChecks` | Labels, OCR geometry, `DetectionGate` holds and budgets |
| `WorkflowChecks` | Older planner and dropdown transaction |
| `CaptureChecks` | Screenshot callbacks, AX retry budgets, window recovery |
| `SettingsChangeChecks` | Settings edits and debounce |
| `CrossSpaceChecks` | Windows on another Space, log appending |
| `RunStateChecks` | Saved state, sleep/wake, migration, pause notice |
| `RecoveryChecks` | Backoff, deadlines, permits, red-line words |
| `MuseCardsChecks` | Cards, red line, Always eligibility, dedup, audit, dropdown |
| `StrengthChecks` | The five categories in both strengths, own rules, and real actions under all 32 settings |
| `ScreenControlChecks` | The setting for Computer control: off as in 0.7.2, on only for clear cards, real actions never |
| `ScanLoopChecks` | The loop from reading to pressing, step by step, with a stand-in for Muse |
| `ReplayCheck.sh` | The tool behind `replay-cards.sh`, on a sample |
| `FuzzChecks` | Rules that must hold for any card, with random and disguised wording, all 32 settings, the whole loop with a stand-in for Muse, holds, scrolling, pausing and logging. `FUZZ_SEED` repeats a run, `FUZZ_ROUNDS` makes it larger |
| `BuildScriptCheck.sh` | A failed or interrupted `build.sh` keeps the published app (stand-in tools, runs on any system) |

There is no CI and no Swift package. All programs except `CaptureChecks` use only Foundation-level code. They also run on Linux with Swift 6 if you supply small stand-in modules for `CoreGraphics`, `CryptoKit` and `Darwin`.

`App.swift` and the live AX calls in `MuseMainAX.swift` have no automated tests. They need a Mac with Muse and a real card.
