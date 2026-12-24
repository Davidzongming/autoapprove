# Code review, December 24, 2026

Work is on branch `claude/hopeful-lovelace-stggkd`, starting from `main` at 0.7.2 (build 22). Branch `build-23` was merged into it afterwards, see [Build 23 merged and re-reviewed](#build-23-merged-and-re-reviewed). Nothing was merged to `main`, and I did not change the version number. [docs/OVERVIEW.md](docs/OVERVIEW.md) explains the app and the terms used here.

**Before you use this build:** none of it has run on a Mac. Run `bash build.sh` and `bash check.sh`, then leave dry run on for a while, because the red line and Always allow rules are now stricter and some cards you are used to seeing approved may stay pending.

## How it was done

Three read-only reviewers each took one area: card rules, live Accessibility code with the press gate, and app state with scripts. Their findings were merged, checked again and ranked. Each confirmed bug then got a failing check, a fix, a run of all checks that work on Linux, and its own commit. Exceptions are marked in the table. A fourth reviewer who had not seen the earlier findings then read the whole diff, and I fixed what they confirmed.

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
| 8 | Medium | Harmless words blocked cards ("reproduction", 开发信息) | `ea55598` |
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

The fourth reviewer compared the old and new code on the same inputs and found 11 problems. Two were serious: fixes 1 and 8 above had opened holes that the original code did not have.

| # | Severity | What the review found | Result |
| --- | --- | --- | --- |
| R1 | Critical | 市场调研发给客户 and 分开发给… were no longer red-lined | Fixed `2b65926` |
| R2 | Critical | "Proceed to check out" was no longer red-lined and could get Always allow | Fixed `e877a71` |
| R3 | High | "Read your email?" followed by a label starting with "The" was red-lined | Fixed `f958696` |
| R4 | Medium | 从北京出发到上海 was red-lined as sending | Fixed with R1 |
| R5 | Medium | Best Buy and 生产库存 were red-lined. So are "pay stubs", 转账记录 and "prod-dashboard" | First two fixed `0285f63`; the rest stays blocked, see ruling 6 |
| R6 | Medium | Back-to-back requests with the same question but different text share one budget of six presses | Kept, see choices |
| R7 | Low to medium | An invisible character between two words hid the second one from the Always allow check | Fixed `94974e6` |
| R8 | Low to medium | Fix 5 missed the connector name when it was spelled with invisible characters | Fixed `1cd6b84` |
| R9 | Low | One unreadable dropdown sample stopped the old settings from being imported | Fixed `d7b0d62` |
| R10 | Low | A failed Always press was forgotten once the details were opened | Fixed `e675f30` |
| R11 | Low | "recreation" and "remarks" counted as write verbs | Fixed with R5 |

Each of these fixes also has a check that fails without it. I then compared the old and new red-line rules on about 45,000 generated texts. That found one more hole, "preproduction", fixed in `c15989d`. What the new rules allow and the old ones did not is now limited to "check out the/this/what …" without a cart or order, "reproduction", 开发信息 and similar fixed phrases, and unnatural spellings such as "recheck out". None of the texts gained Always allow. These last fixes had no second independent review.

## Build 23 merged and re-reviewed

Branch `build-23` (two commits on top of `main`: `b7f323e` named pause reasons, `e55d86b` scrolling a card into view) is merged into this branch in `25ec4d3`. `main` and `build-23` are unchanged.

### Conflicts

Five files had text conflicts: `Sources/App.swift`, `Sources/MuseMainAX.swift`, `README.md`, `Checks/MuseCardsChecks.swift` and `Checks/RunStateChecks.swift`. In most places both sides had only added lines next to each other, and both were kept. Two were real differences in behaviour:

| Topic | Build 23 | Audited code | Merged |
| --- | --- | --- | --- |
| Muse quits as a scan starts | Names the cause and pauses | Waits, without a cause | Names the cause and waits, also when Muse can no longer be read. A lost permission or a different app still pauses |
| What counts as the same card for scrolling | The fingerprint | The request (label and question) | The request. Opening the details changes the fingerprint, so a left-over card would look new and a scrolled card would earn another scroll |

A line-by-line comparison with both parents found nothing else missing. The merge itself did not touch the red-line or Always allow rules.

### Outcome of the re-review

A fresh reviewer read the combined code and both parents. **No critical or high findings, and no way in which scrolling leads to a red-lined press, a wrong Always allow, a press over the budget or a press without the full checks.** The findings were about the scroll feature itself:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| M1 | Medium | All Computer control cards can share one question, so one used-up scroll switched the feature off for every later card, even if nothing had been sent | Fixed `44c83c3` |
| M2 | Medium to low | Cards in quarantine, backing off or out of presses were scrolled for nothing | Fixed `f85e75b` |
| M3 | Medium to low | A held card inside the window kept all cards outside it waiting, and the log said they had no Allow button | Fixed `f85e75b` |
| M4 | Low to medium | After a press that did not remove the card, it counted as new and could be scrolled again | Fixed `46baf49` and `44c83c3` |
| M5 | Low | Scroll log lines could be missing or wrong after a timeout, a pause or an uncertain result | Fixed `44c83c3` |
| M6 | Low | The new pause names almost never appeared, because an earlier check in each scan still used the old texts | Fixed `e54f7bb` |
| M7 | Low | The guard in `check.sh` missed most ways to add a press to the scroll code | Fixed `755bfc0`; with `edeff36`, all seven kinds of added press or renaming that I tried are caught |
| M8 | Low | Old cards could look new after Muse restarts | Fixed for a restart `e54f7bb`. If Muse first shows an empty page and then loads old cards, they still look new |
| M9 | Low, suspected | If Muse drops cards outside the window from its tree, scrolling to one card could make the app think another is gone and release its hold | Not fixed. Scrolling by hand has the same effect today |

The same reviewer then checked these fixes and found no new way to press anything wrongly. Four small points came up, all fixed:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| F1 | Low to medium | The fix for M3 could scroll while another card was only seconds from its retry, and move that card out of the window | Fixed `35df516` |
| F2 | Low | Scroll attempts that sent nothing were counted against later cards with the same question | Fixed `35df516` |
| F3 | Low | After Muse restarted, the reason for not scrolling could be missing from the log | Fixed `35df516`, type-checked only |
| F4 | Low | The `check.sh` guard did not notice a press added in a new helper function | Fixed `edeff36` |

These last four fixes have not been read by a second reviewer.


### Choices made in the merge

- A used-up scroll is forgotten after a press once the card is gone, or after the request has been gone for 10 minutes. Build 23's own rule stays: disappearing briefly, or pausing and starting again, does not earn a second scroll.
- An attempt that sent nothing, for example because the mouse was touched, is given back twice. The third one counts as used until that card is gone.
- One of build 23's checks was changed: after a press, a card now counts as gone after two complete reads without it instead of one, as everywhere else in the app.
- **The build number still says 23.** Raise it, for example to 24, before building this source, or the logs cannot tell it from the earlier build 23.

### Still to test on a Mac

Everything listed under "Not tested", and for this merge in particular: whether Muse supports `AXScrollToVisible` on the Allow button, what it scrolls, the idle time reading, and the Accessibility permission after the new build is installed.

## Test results

Run on Linux with Swift 6.0.3 and small stand-ins for three Apple modules (not in the repository).

| Check | Result |
| --- | --- |
| `RulesChecks`, `WorkflowChecks`, `SettingsChangeChecks`, `CrossSpaceChecks`, `RunStateChecks`, `RecoveryChecks`, `MuseCardsChecks` | Pass, before the first change and after every fix |
| `Checks/BuildScriptCheck.sh` (new) | Passes; fails with the old `build.sh` |
| Each new check against the old behaviour | Fails, as it should |
| Type-check of the whole app in release configuration | Passes, but against hand-written stand-ins for AppKit and Accessibility, not Apple's SDK |
| `check.sh` | Its flow was run with stand-in tools only |
| After the merge with build 23 | All of the above pass again on the combined code |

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

- "email", "message" and "text" count as sending only before the, him, her, them, us, me or everyone. "Read the email from Anna" stays allowed, but "message Anna" passes the red line. Changes in the next build, see ruling 4.
- "paid" and "bought" are not red-line words, because "search paid invoices" is a read.
- Publishing and posting (发布, post, share) rule out Always allow but are not a red line. Changes in the next build, see ruling 1.
- Two requests with the same label and question share one hold and one budget, because nothing reliable tells them apart. If Muse shows many such requests without a pause, the app stops after six presses and waits until the request has been gone for two reads. In the captured cards the text was identical anyway, so this limit already applied to them.
- The card fingerprint is unchanged, so old and new log lines can be compared.
- A bare word such as 出发 or 开发 before 到 or 信息 is treated as harmless only in fixed phrases. In doubt the text counts as sending.
- "Check out" never gets Always allow, even where it only means looking at something.
- The version number, README release status and release files were left alone. The README has a section on the unreleased changes.
- A changed setting still shows the 已自行暂停 warning while the app is running, since it was not clear whether that is intended. Confirmed, see ruling 3.

## Questions, all resolved

The owner ruled on all six on December 24, 2026:

- The red-line and Always allow choices become options in the planned strength settings per category. The default is the strict setting: not allowed.
- Everything else follows the recommendation in this file.

**Nothing in this section is implemented on this branch.** The last column shows where today's code differs.

| # | Question | Ruling | Code on this branch |
| --- | --- | --- | --- |
| 1 | Should publishing and posting be a red line? | **Resolved: option.** By default these cards are not pressed | **Looser than the ruling:** gets the ordinary Allow, never Always allow |
| 2 | Should "Allow access to …" count as read-only and get Always allow? | **Resolved: option.** By default it never gets Always allow | **Looser than the ruling:** can get Always allow |
| 3 | Should 已自行暂停 appear when a changed setting stopped the app? | **Resolved: keep it.** Not covered by the options, and this file left the behaviour as it was | Matches |
| 4 | Should names count as recipients ("message Anna")? | **Resolved: option.** By default they count, so the card is not pressed | **Looser than the ruling:** passes the red line |
| 5 | Can the text of a real red-line card be saved? | **Resolved: yes, through feature 1 below,** in a local file. Until then, save the text by hand if such a card appears | Not recorded |
| 6 | Should reading about payments and production stay blocked? | **Resolved: option.** By default it stays blocked | Matches |

## Design note: strength options in the next build

**What an option does.** Each category gets a strength, which sets the most the app may press on a matching card. Strict is the default; relaxed applies only after the user has chosen it.

| Category | Strict (default) | Relaxed |
| --- | --- | --- |
| Publishing and posting (发布, post, share) | Nothing | Ordinary Allow, never Always allow |
| Writing to a named person ("message Anna") | Nothing | Names are ignored, as today. "message the landlord" stays blocked |
| Only reading about payments or production ("pay stubs", 转账记录) | Nothing | Ordinary Allow, never Always allow |
| Access requests ("Allow access to …", 访问) | Ordinary Allow, never Always allow | Always allow, if everything else on the card is read-only |

**Confirmed by the owner, no questions left**

- **Real actions are always blocked.** Sending, paying, unsubscribing and changing production stay hard red lines under every setting. No strength may ever allow them, and the settings must not offer one.
- **Access requests:** "not allowed" means no Always allow. A plain one-time Allow is still fine.

**Rules the build must keep**

1. **Strict whenever in doubt.** A missing, unknown or unreadable value means strict. Settings saved by an older version have no strengths; they must still load, with every category strict.
2. **The strictest match wins,** across all categories and all copies of a request. A relaxed category never lifts another block, and never the hard red line on real actions. If the text does not clearly only read about payments or production, it counts as a real action. Computer control still never gets Always allow.
3. **One set of strengths per press.** The scan and the check right before the press use the same values. Changing a strength stops the run, like any other setting, so an old plan cannot be pressed.
4. **Visible and logged.** The window shows which categories are relaxed. The log names the category, the strength and the matched word (feature 1).
5. **Tested before use.** Every category needs checks in Chinese and English for both strengths, for real actions staying blocked with every category relaxed, and for old and damaged settings files. Compare old and new rules over generated texts again: with everything strict, nothing may be allowed that this branch blocks.

**What the user will notice.** With the defaults, more cards wait than on this branch: publishing and posting, and messages to named people. Access requests get asked again instead of a standing grant. The notification in feature 2 therefore becomes more useful. Recognising names may also block harmless cards such as "read message Anna wrote"; those need their own checks.

**Order.** Build 23 is combined with this branch and reviewed, see above. Next, add the options as a separate change, using the category names from the planned settings. That plan is not in this repository, so the names above are placeholders.

## Five features to consider next

None of these are built. They are in the order I would do them. The strength options were decided later and are described in the design note above.

1. **Record why a card was left alone.** Keep the matched word and the card text for red-lined and skipped cards, in a local file only you can read. Today a blocked card leaves almost no trace, so neither missed nor false blocks can be corrected. Small.
2. **Tell the user when a card needs them.** Show a macOS notification and a menu bar count when a red-lined or skipped card is waiting. Otherwise Muse can wait for hours without anyone noticing. Small.
3. **Run the checks on a Mac for every push.** A GitHub Actions macOS job with `check.sh` and an unsigned build would cover what could not be tested here. Small to medium; the signing step needs a test mode.
4. **Rules the user can edit.** Extra red-line words, and a choice per connector: never press, ordinary Allow only, or Always allow for reads. The word lists are fixed in code today. Medium. The strength options in the design note cover the choice per category; own words and the choice per connector would come on top.
5. **Replay real cards as tests.** Turn saved card samples, with private text removed, into check fixtures. New rules could then be tried on every card seen so far before they go live. Medium; builds on number 1.
