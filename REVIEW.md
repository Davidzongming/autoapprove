# Code review, December 24, 2026

Work is on branch `claude/hopeful-lovelace-stggkd`, starting from `main` at 0.7.2 (build 22). Branch `build-23` was merged into it afterwards, see [Build 23 merged and re-reviewed](#build-23-merged-and-re-reviewed). Nothing was merged to `main`, and the build number is now 24, at the owner's request. [docs/OVERVIEW.md](docs/OVERVIEW.md) explains the app and the terms used here.

**Before you use this build:** the checks pass on a Mac at GitHub, but nobody has run the app itself yet, and nothing has been tried with the real Muse. Run `bash build.sh` and `bash check.sh`, then leave dry run on for a while, because the rules are now stricter and some cards you are used to seeing approved will stay pending. See [Strength options](#strength-options-implemented) for what changes with the default settings.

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
| M9 | Low, suspected | If Muse drops cards outside the window from its tree, scrolling to one card could make the app think another is gone and release its hold | Fixed for scrolls by the app in `4fcbeab` and `297f79f`, see [below](#second-review-of-the-merge-fixes). Whether Muse drops such cards at all is unknown |

The same reviewer then checked these fixes and found no new way to press anything wrongly. Four small points came up, all fixed:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| F1 | Low to medium | The fix for M3 could scroll while another card was only seconds from its retry, and move that card out of the window | Fixed `35df516` |
| F2 | Low | Scroll attempts that sent nothing were counted against later cards with the same question | Fixed `35df516` |
| F3 | Low | After Muse restarted, the reason for not scrolling could be missing from the log | Fixed `35df516`, type-checked only |
| F4 | Low | The `check.sh` guard did not notice a press added in a new helper function | Fixed `edeff36` and `2ea4c66` |

These four fixes have now had a second review, see [below](#second-review-of-the-merge-fixes).

### Choices made in the merge

- A used-up scroll is forgotten after a press once the card is gone, or after the request has been gone for 10 minutes. Build 23's own rule stays: disappearing briefly, or pausing and starting again, does not earn a second scroll.
- An attempt that sent nothing, for example because the mouse was touched, is given back twice. The third one counts as used until that card is gone.
- One of build 23's checks was changed: after a press, a card now counts as gone after two complete reads without it instead of one, as everywhere else in the app.
- The build number is 24, so the logs can tell this source from the earlier build 23. The version is still 0.7.2.

### Still to test on a Mac

Everything listed under "Not tested", and for this merge in particular: whether Muse supports `AXScrollToVisible` on the Allow button, what it scrolls, the idle time reading, and the Accessibility permission after the new build is installed.

## Strength options, implemented

Built on top of `a900293`, following the [design note](#design-note-strength-options) and the owner's rulings. The build number is still 24, because no build 24 has been made yet.

| Category | Strict (default) | Relaxed |
| --- | --- | --- |
| Publishing, posting, sharing (发布与张贴) | Not pressed | Ordinary Allow, never Always allow |
| A message next to a person's name (提到某人的消息) | Not pressed | Ordinary Allow, only if every sentence on the card is a plain read ("Read messages Anna wrote") |
| Only reading about payments or production (只查看付款或生产信息) | Not pressed | Ordinary Allow, only if every sentence on the card is a plain read ("View payment history from last month") |
| Access requests (访问请求) | Ordinary Allow, never Always allow | Always allow, if everything else on the card is read-only |

- **Real actions have no setting.** Sending, paying, unsubscribing and changing production are checked before the categories, and neither the window nor the settings file offers a way to allow them. What counts as one is still decided from the wording on the card, see [known limits](#known-limits).
- **Always allow needs plain reads only,** also with everything strict. Every sentence on the card must start with a read verb or be a known row of the details, and anything unknown after "and", a comma or "to" rules it out. This goes beyond the design note. It was needed because "view logs and restart the server" could get a standing grant.
- **Strict in doubt.** A missing, unknown or damaged value loads as strict and leaves the other settings alone. The strictest match wins, across categories and across copies of a request.
- **One set of strengths per press.** The scan, a scroll and the press use the same values. Changing a strength stops the run.
- **Where to find it.** The button 类别强度 in the main window shows what is relaxed and opens a menu with the categories. The log records each change, the strengths at the start of a run, and for a card that was held back the category, the strength and the matched word.

| Commit | What |
| --- | --- |
| `166c00a` | Save a strength per category |
| `21a8290` | Treat messages to a named person and posted messages as sending |
| `7f65429` | Decide per category |
| `3f8587d` | Use the strengths in the scan, the press and the window |
| `4fcbeab` | Resolve the suspected finding M9 |
| `a8be84d` to `188c3f0` | Fixes from the reviews, see below |

### One difference from the design note

The note said that relaxing "Writing to a named person" would ignore names, as before. That would have let "message Anna" through, which is a real send. The rule that no setting may allow a real send wins: "message Anna", "email my boss" and "post a message in Slack" are now always blocked. Relaxing the category only allows cards that read messages next to a name.

### Independent review

A fresh reviewer read the whole change, and then my fixes, in four rounds. The first round had a critical finding that my own checks had missed, because they only tried action words that were already on the lists.

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| S1 | Critical | With reading relaxed, "View payment history and Venmo Bob $20" and "View production logs and terminate the pods" were pressed. The rule looked for forbidden words, so unknown verbs passed | Fixed in two steps, `a8be84d` and `30a556b` |
| S2 | High | A read verb before a comma covered a payment after it (查看账单，支付明细中的金额) | Fixed `a8be84d` |
| S3 | High | The same hole with messages to a named person relaxed | Fixed `a8be84d` |
| S4 | High, mostly older than this change | Some real actions passed even in strict: "Allow Yo to email summary to Anna?" got Always allow; 付费, 充值, "wire $500 to Bob", "opt out of the newsletter" and "roll back the live site" got the ordinary Allow | Fixed `af13b9c` |
| S5 | Medium | Harmless cards were blocked with no way to release them: iMessage, "Message Date", `emailQuery` | Fixed `af13b9c` |
| S6 | Medium | SharePoint, "this LinkedIn post" and 共享文件夹 counted as publishing, and one card held back by a strict category stopped scrolling for all others | Fixed `c749607` |
| S7 | Low | Two rules could be removed without a check failing | Checks added in `a8be84d` |

The later rounds checked those fixes and found more:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| S8 | Critical | Relaxed, "View payment reminders and message Bob" was pressed: the name was removed before the rule looked for a recipient. I found this at the same time as the reviewer | Fixed `71ec13e` |
| S9 | Critical | Relaxed, harmless words still added up to actions: "View payment history and request 500 from Bob" | Fixed `30a556b`. Relaxed reading now needs a sentence of the form read verb, record, where or when |
| S10 | High, older than this change | Always allow in strict for "view logs and restart the server", 查看文件并通知王芳 | Fixed `30a556b` |
| S11 | High, older than this change | Always allow in strict when the action stood in its own label ("Call Anna") or before the read verb (允许Yo发钱后查看余额) | Fixed `9202f33` |
| S12 | High | The fix for S5 released "Read notes and email group" | Fixed `30a556b` |
| S13 | Medium | The fix for S6 released publishing when the connector was called Share or 发布 | Fixed `30a556b` |
| S14 | Low to medium | Very long texts could stall a scan for many seconds | Fixed `30a556b` and `9202f33`. Over 4,000 characters no Always allow and no relaxed reading; a card over 20,000 is not pressed |
| S15 | High, from the fix for S11 | A link with seven parameters held up a scan for several seconds | Fixed `4f473b4`. A stress test with 3,364 repeated fragments found nothing slower than 0.25 seconds |
| S16 | Medium, older than this change | Always allow in strict for "find and contact Anna", 查看账单还款500元, or a details row such as `charges.capture` | Fixed `4f473b4` for all texts the reviewer listed |

`4f473b4` and `188c3f0` were read later, see [Cards in unknown wording](#cards-in-unknown-wording). `188c3f0` repairs a check that `4f473b4` broke; I had pushed that commit before looking at the result.

### Second review of the merge fixes

The same reviewer read F1 to F4 again, and the fix for M9.

| # | Result |
| --- | --- |
| F1, F2, F3 | Sound. F3 was read and type-checked only |
| F4 | Only partly closed: a press helper in `RunState.swift` or a `CGEvent` click in `App.swift` still passed. Fixed `2ea4c66` and `073a205`; `check.sh` now looks at every source file |
| M9, main case | `4fcbeab` missed one path: two scans of an empty chat still released a held card. Fixed `297f79f` |
| M9, late update | If Muse updated its tree late, one more sighting ended the protection. For five seconds after a scroll a sighting no longer does. Fixed `297f79f` |
| M9, repeated scrolls | Each scroll extended the protection. Fixed `297f79f` |
| M9, left as is | After a scroll, a new card with the same question as an answered one can stay on hold for up to 600 seconds, and the log can call a card gone that only left the window. Both are safe: the app presses less, not more |

### How it was tested

| Check | Result |
| --- | --- |
| The eight check programs that run on Linux, the build script check, type-check against stand-ins | Pass on the final code |
| `StrengthChecks` (new) | 14,467 checks at that point: every category in both strengths, in Chinese and English, and 67 real actions under all sixteen settings, as question, as description, next to wording of every category and on either copy |
| `MuseCardsChecks` | 1,141 checks at that point, 832 of them before the review |
| Old and damaged settings files | Load with every category strict; the other settings are kept |
| Old rules (`a900293`) against new ones, 63,548 generated texts | With everything strict, nothing that was blocked is pressed, and nothing gets Always allow that did not have it. With everything relaxed, 393 blocked texts get the ordinary Allow; the ones I looked at are plain reads such as "Find pay stubs" and 查看转账记录 |
| Removing safeguards one by one | Each category rule, the scroll fix and the main new rules make a check fail. Three removals changed nothing that a check could see: two in the settings, where a second safeguard catches the same case, and the length limit for relaxed reading, which only saves time |
| `check.sh` | Its flow passes with stand-in tools; added presses in other files are caught |
| Speed | About 5 to 11 ms for a normal card on this machine |

`App.swift` and `MuseMainAX.swift` are only type-checked, so the button, the menu and handing the strengths from the scan to the press have not been run. If a strength were lost on the way, the card would be judged as strict.

### Known limits

- **The red line works from word lists, in every setting.** A real action in words that no list knows still gets the ordinary Allow, as before ("Call Anna", 扩容集群). On an unseen list of everyday wording it caught about half, see [How good is the red line?](#how-good-is-the-red-line-a-measurement) Always allow is much narrower now, but unusual phrasing, especially Chinese without a joining word, could still slip through. Computer control cards often say nothing about the next step. Such cards are now recorded, see [Cards in unknown wording](#cards-in-unknown-wording).
- "comment on …" is not treated as sending or publishing.
- Relaxed reading is narrow on purpose. An unusual but harmless word next to a payment record keeps the card blocked.
- Fewer cards get Always allow than before. Descriptions with an unusual word get the ordinary Allow, for example "Yo wants to look for flight confirmations and hotel bookings".
- Some harmless cards are blocked with no way to release them: a quoted title such as "Message Anna", 查看生产部署, or a details row such as "Query: refund $20".
- Relaxed reading allows one name after "from", "in" or "for", whatever the name is.

## 0.7.3: Always allow for Computer control, off by default

Asked for by the owner. Branch `claude/autoapprove-0.7.3-screen-control`, from `main` at `b3b8a66`. Not merged and not released.

**The rule**

| Card | Setting off (default) | Setting on |
| --- | --- | --- |
| Connector "Computer control", every sentence only asks for control of the computer | As in 0.7.2, never Always allow | Always allow; the ordinary Allow if that is the only button |
| Connector "Computer control", but a task is named, other text is shown or the wording is not on the list | As in 0.7.2 | Unfamiliar wording: waits, or the ordinary Allow if 措辞未识别 is relaxed |
| Connector "Computer control", judged by another category (access, publishing, a name, records) | As in 0.7.2 | As in 0.7.2 |
| Any other connector, also when the text mentions Computer control | As in 0.7.2 | As in 0.7.2 |
| A send, payment, unsubscribe or production change in the text | Never pressed | Never pressed |

- The code is `ScreenControl` in `Sources/StrengthRules.swift`. It is a closed list, not a search for words: one text that does not fit, on either copy of the request, and there is no Always allow.
- The name of the Mac can be anything, so it is skipped only where Muse marks it as a name with invisible isolates.
- It is not a sixth category. The five strengths do not switch it on, and it relaxes none of them.
- On is stored as one exact word. A missing or damaged value is off.

**Checked on an Intel Mac**

| What | Checks | Failed |
| --- | --- | --- |
| Off: as in 0.7.2 | 3,224 | 0 |
| On: only clear Computer control cards gain | 6,948 | 0 |
| On: real actions are never pressed, all 32 strengths, alone, beside a clear question and on either copy | 8,192 | 0 |

- For the first row the expected decisions were also run against the source of 0.7.2. In addition, 6,000 random cards with random settings gave the same decisions, log notes and records in both versions.
- `FuzzChecks` has six new rules for the setting, `SettingsChangeChecks` covers saving, loading and damage.
- The log of one Mac holds 1,122 Computer control cards in 379 wordings. With the setting on, 350 wordings (1,093 cards) count as clear. The other 29 say that something will be viewed or checked, or are worded unusually, and wait.

**Risks that stay**

1. **A standing grant hides later cards.** After one press Muse may use the screen without asking. A send or payment made there shows no card, so no red line can stop it. The confirmation says so. The setting cannot take the grant back.
2. **It may have no effect.** None of those 1,122 presses came with a note about an Always allow button, so Muse does not seem to offer one on these cards. What Muse grants when it does is not known.
3. **Only wordings seen so far.** The English frame around the name of the Mac has never been seen, so in an English Muse most cards may wait while the setting is on.
4. **Not tried:** the menu entry, the confirmation and a press on a real card.

**Found on the way, not changed:** 0.7.2 already lets more Computer control cards wait than the README says. "to complete the requested task" counts as a task, and so does the dash after a Mac whose name ends in "Mac", as in "Office-Mac — Yo wants to …". With such a name and the default settings all 1,122 cards would wait; with another name 354 would. Changing it would break "off is exactly 0.7.2", so it needs a decision.

## Cards in unknown wording

**Changed since:** with O1 such cards wait by default; the ordinary Allow described here applies when 措辞未识别 is relaxed. The record stays the same.

**Where it landed: collecting is feasible, and it is built** (`c285f04`, improved in `b399143`). The app already reads the full text of every card, and the rule for Always allow already knows which sentence it could not place.

| | |
| --- | --- |
| What counts as unknown | A card that is not blocked and has a sentence no rule can place: not a plain read and not an ordinary write such as "create a draft". What follows a known word counts too ("create an invoice **and issue it to Acme**"), and so does what a Computer control card says it will do |
| What the app does with it | Ordinary Allow, never Always allow, as before. Red lines and strict categories are not affected |
| What is saved | Time, app version, connector, question, all text on the card, and the sentences no rule could place |
| Where | `~/Library/Application Support/AutoApprove/unknown-cards.jsonl`, one card per line, readable only by the user. Nothing is sent anywhere |
| How often | Once per question and unknown sentence; numbers do not matter. Also in dry run |
| Limits | Recording stops at 5 MB. If the file is full or cannot be written, the main log says so, and the card is handled as usual |

**The app does not learn by itself.** It never reads the file back to decide about a card. "Judging from the data" is a step for a person or a later session: read the marked sentences, add the wording to the red line or to the known reads, and add the card as a check. Letting the app change its own rules would mean that a wrong guess could release a real send or payment.

**Until the rules are improved, the gap stays open:** a real action in unknown wording is still pressed once per card, and the record shows it afterwards.

**What to do with it.** After a week or so of use, open the folder:

```bash
open "$HOME/Library/Application Support/AutoApprove"
```

The file can contain names and message text, so remove private parts before you share it.

**Not recorded:** cards the app blocked (ruling 5 is still feature 1 below), text that Muse shows only after the details are opened, and cards that get Always allow, because the app takes their wording for a plain read. Those are in the audit log.

**Expect some harmless entries,** such as "Allow Yo to use Gmail" or a card saved twice while its text was still arriving. They are useful too: they show which plain wording the rules should learn.

**Checks.** `MuseCardsChecks` now has 1,220 checks and `StrengthChecks` 17,987. Safeguards were removed one at a time, 14 in all, and each removal made a check fail. The comparison over 63,548 texts was repeated: with everything strict, nothing is looser than `a900293`.

**Review.** The same reviewer read this and the two commits that were still unread (`4f473b4`, `188c3f0`). Recording cannot change what is pressed, and no blocked card was recorded in 16,722 tries.

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| U1 | High, older than this branch | Cancelling a subscription got the ordinary Allow under every setting ("Allow Yo to cancel my subscription?", 取消会员). So did "move $500 to savings", "delete the cluster", 修改生产配置 and "write to Anna" | Fixed `f21bcc3`, checked under all sixteen settings |
| U2 | High for the record | One known word hid the rest of the sentence, and most Computer control tasks were not recorded | Fixed `b399143` |
| U3 | Medium | Search values, times and typed text filled the record | Fixed `b399143` |
| U4 | Low | The file: slow when enlarged by hand, never retried after an error, unreadable after damage, and an existing file kept its permissions | Fixed `b399143` |
| U5 | Low, older than this branch | Always allow for a few Chinese texts without a joining word (查看账单还花呗) | The common ones fixed `b399143`; others can still slip through |

**`f21bcc3` and `b399143` have not been read by the reviewer.** All checks pass on them. They also block a few harmless cards for good, such as "restart the dev server", "delete the server logs" and "search for how to cancel a subscription".

## Machine tests and improvement audit

A round of random and adversarial testing on top of `4d57b91`, on Linux only. Nothing was merged to `main`.

### Results from a clean state

Fresh clone, empty build caches, same commit as pushed.

| Program | Before this round (`4d57b91`) | Now (`1ed27aa`) | Failed now |
| --- | --- | --- | --- |
| `RulesChecks` | 321 | 321 | 0 |
| `WorkflowChecks` | 78 | 78 | 0 |
| `SettingsChangeChecks` | 28 printed, 54 real | 55 | 0 |
| `CrossSpaceChecks` | 8 | 8 | 0 |
| `RunStateChecks` | 60 printed, 61 real | 67 | 0 |
| `RecoveryChecks` | 97 | 97 | 0 |
| `MuseCardsChecks` | 1,220 | 1,397 | 0 |
| `StrengthChecks` | 17,987 | 17,987 | 0 |
| `FuzzChecks` (new) | – | 84,248, 53 rules | 0 |
| **Total** | **19,826** | **104,258** | **0** |
| `BuildScriptCheck.sh` | 4 | 4 | 0 |
| Type-check of the app against stand-ins | Passes | Passes | |
| `check.sh` flow with stand-in tools | Passes | Passes | |
| `CaptureChecks` | **Not run,** needs macOS | **Not run** here; passes on GitHub since O2 | |

- Before this round nothing failed either. Three programs printed a fixed number instead of counting, so my earlier totals were slightly wrong. They now count; `CaptureChecks` still prints fixed numbers.
- Old rules (`a900293`) against new ones over 63,548 texts: with everything strict, nothing is looser.
- The clean run found one mistake of mine: `0046228` had been pushed with a failing `StrengthChecks`. `1ed27aa` repairs it.

### What the new tests do

`Checks/FuzzChecks.swift` runs with `check.sh`. It invents cards and events and checks 53 rules that must always hold. A failure prints its seed, and the same seed repeats the run exactly:

```bash
FUZZ_SEED=7 FUZZ_ROUNDS=2000 bash check.sh
```

| Area | Rules, in short |
| --- | --- |
| Real actions | Never pressed under any setting, in nine disguises: invisible marks, full-width letters, capitals, line breaks and so on, also two at once |
| All sixteen settings | Relaxing a category never presses less. Only access requests can gain Always allow. More text on a card never leads to more pressing |
| Unknown wording | Never Always allow. Always recorded, in one readable line, once, also with damaged or deleted files and parallel scans |
| 147 action verbs | Never Always allow, before, after or beside a read |
| Holds and scrolling | At most six presses, 25 seconds and 600 seconds respected, one scroll per request, never while the Mac is in use, a new card is always reached |
| Pausing and logging | Nothing runs while asleep or paused, nothing is sent after a pause, damaged settings never relax a category or start pressing, every log entry is one line |

Larger runs with three other seeds, about 200,000 checks each, pass on the final code. To see whether the tests notice anything, I planted 13 bugs one at a time: 11 were caught. For the other two another safeguard takes over.

### Bugs found and fixed

| # | Severity | Bug | Fix |
| --- | --- | --- | --- |
| T1 | High | One damaged byte in a key of `state.json` ended the app at once, so it would have crashed at every launch. Seen with Linux's JSON decoder; Apple's may do the same | `98690f9` |
| T2 | High | The red line caught only 46 of 116 real actions in everyday words. 通知王芳 and similar were seen only as the first text of a card, and a card starts with its label | `0d42f60`; see the measurement below |
| T3 | High | With no joining word, 80 of 81 Chinese and 107 of 156 English actions got Always allow (允许Yo查看列表发货) | `0046228`, `1ed27aa` |
| T4 | Medium | "Notify 王芳", full-width amounts and amounts in invisible marks passed the red line | `17f07fc` |
| T5 | Medium | "Find the latest emails" was held back, because the button text 查看详情 behind it read as a person's name | `0d42f60` |
| T6 | Low | Unicode line separators in a card or a setting split a log entry in two | `a169448` |
| T7 | Low | A sentence broken over two lines in the middle of a phrase passed the red line | `0841a19` |

The new red-line wording has not been read by an independent reviewer.

### How good is the red line? A measurement

I wrote real sends, payments, unsubscribes and production changes in everyday English and Chinese without looking at the rules.

| List | Caught when first tried | Caught now |
| --- | --- | --- |
| First, 116 texts | 46 (40%) | 104 |
| Second, 71 new texts, after the first fixes | **37 (52%)** | 48 |

**52% is the honest figure,** because the rules had not been adjusted to that list. The "now" column only shows that listed gaps were closed. Adding words helps slowly; the next unseen list would again show gaps. What still protects you:

- None of the missed actions gets Always allow in these lists.
- **All 35 actions that still pass were recorded** in `unknown-cards.jsonl`.

On the other side, 64 everyday harmless cards: 30 get Always allow, 30 the ordinary Allow, 4 are blocked without need. All four mention a reply ("Check whether Anna replied", "draft a reply").

### Obvious problems to fix now

Fixed in this round: T1 to T7. These remain, because they need a Mac or change code that cannot be run here:

| # | Problem | Why it matters | Next step |
| --- | --- | --- | --- |
| N1 | Build 24 has never been built or run. *Since then GitHub compiles it and runs all checks on a Mac; the app itself still has to be run* | Everything that touches Muse is unproven | Run `build.sh` and `check.sh` on a Mac, then dry run for some days |
| N2 | An ordinary Allow is logged only after the press | If the app stops in that moment, no trace is left. Always allow already logs before | Write one line before the press, small |
| N3 | If Muse nests one request in another, red-line words on the outer one are ignored | A real action could be pressed. Not seen in Muse so far | Let the outer text count for the inner request, small |
| N4 | `AutoApprove.log` grows without limit and holds card text | Disk space and private text | Start a new file at a size limit and keep one old one, small |
| N5 | `CaptureChecks` prints fixed numbers | Its result cannot be trusted as a count | Count like the other programs, once a Mac is at hand |

### Optional improvements for the owner to decide

**All are built now,** see [Improvements O1 to O9](#improvements-o1-to-o9). The table is the proposal as it was. Ranked by value.

| # | Proposal | Value | Cost and catch |
| --- | --- | --- | --- |
| O1 | **A fifth strength, "unknown wording": wait or ordinary Allow.** This reopens question 7 with better numbers | In the lists above it would have stopped all 35 real actions that still pass | Small. About 10 of the 64 everyday cards would wait. This corrects my earlier statement that every harmless write would wait: 20 of the 30 ordinary cards are known wording |
| O2 | Run the checks on a Mac for every push (GitHub Actions) | Finds what cannot be tested here | Small to medium, signing needs a test mode |
| O3 | A notification when a card waits | More cards wait than before, and nobody may notice | Small |
| O4 | Move the scan loop out of `App.swift` into plain code | The loop that joins scan, hold, press and pause is only type-checked today; the fuzz tests could then drive it whole | Medium |
| O5 | Leave cards alone that mix alphabets, or are neither English nor Simplified Chinese | "Sеnd" with a Cyrillic letter, 發送草稿 and "Enviar el borrador" all pass the red line now | Small. Cards in other languages would wait. O1 covers this too |
| O6 | A small tool that runs the saved cards through new rules | Turns the record into better rules quickly and shows false blocks | Small to medium |
| O7 | Tell drafting and reading a reply from sending one | Frees the 4 needless blocks | Small, but it loosens the red line, so it needs your word |
| O8 | A switch that turns Always allow off altogether | A standing grant is the costliest mistake, and the app cannot take it back | Small. More cards to press |
| O9 | Own red-line words and a choice per connector | You could close a gap without a new build | Medium |

My advice: N1 first, then O1 with "wait" as the default, then O3.

### What still cannot be tested without a real Mac

- Building, signing and the Accessibility permission after an update; `CaptureChecks`.
- Reading and pressing the real Muse window, and whether Muse's cards have the shape and wording assumed here.
- Whether scrolling to a card works, what it moves, and whether Muse drops cards outside the window from its tree.
- The window itself: the button 类别强度, its menu, the menu bar and the pause shortcut.
- The scan loop as a whole, with its timers, sleep and wake, App Nap and real delays.
- Whether Apple's JSON decoder and text patterns behave like those on Linux.
- How often everyday cards wait or get recorded in real use.

## Improvements O1 to O9

The owner approved the optional improvements from the audit in their ranked order, starting with O1 and O3. All nine are built. O7 lets something past a red line, so it was built only after a separate decision by the owner, see [below](#o7-drafting-or-asking-about-a-reply). N2 to N5 stay open and were not touched.

| # | What | Commit |
| --- | --- | --- |
| O1 | **Unfamiliar wording waits by default.** A fifth category, 措辞未识别. It covers a sentence no rule can place, a write under a question that only reads ("Allow Yo to search Gmail?" beside "Transfer my savings"), and every task described on a Computer control card. Relaxed, such a card gets the ordinary Allow as before. The text is recorded either way | `afc0ceb` |
| O3 | **Notification and count.** The menu bar shows how many requests wait. Each is announced once, after ten seconds, at most one notification in half a minute. It names the connector and the reason, never the text of the card, because it can show on a locked screen. macOS asks for permission when the first card waits | `0a21d38` |
| O2 | **Checks on a Mac for every push.** `.github/workflows/check.yml` (Intel) and `check-apple-silicon.yml` run `check.sh` and a test build on GitHub's macOS. `build.sh --test` signs ad hoc, needs no personal certificate and never touches the published app. Nothing is published and no secrets are used | `070a308` |
| O4 | **The scan loop is plain code.** `ScanLoop` decides everything between reading Muse and pressing or scrolling; `App.swift` only carries it out. Texts and order of the log are unchanged | `4dfec7e` |
| O5 | **Other alphabets and languages.** Look-alike letters ("Sеnd" with a Cyrillic letter), Traditional Chinese and spelled-out words ("S e n d") are also read in their usual form, only to find more red lines. A word that mixes alphabets, or text mainly in another language, waits under every setting | `8665cca` |
| O6 | **Replay tool.** `bash replay-cards.sh` shows what the current rules say about every saved card. It changes and sends nothing | `a939679` |
| O8 | **Switch for Always allow.** In the strengths menu. On, plain reads get the ordinary Allow too | `2562ed0` |
| O9 | **Own rules.** Own red-line words, and per connector "ordinary Allow only" or "never". They can only take presses away. If they are damaged on disk, the app starts paused instead of losing them silently | `0615e32` |

O1 to O6, O8 and O9 weakened no red-line rule. O7 does, for two exact forms. With everything strict, nothing is pressed that `a900293` blocked, over 63,548 texts.

### How it was verified

| Check, on `d69ed7d`, before O7 | Linux | Mac, on GitHub: Apple silicon, macOS 15.8 |
| --- | --- | --- |
| `RulesChecks` / `WorkflowChecks` / `RecoveryChecks` / `CrossSpaceChecks` | 321 / 78 / 97 / 8 | the same |
| `SettingsChangeChecks` | 92 | 92 |
| `RunStateChecks` | 67 | 67 |
| `MuseCardsChecks` | 1,679 | 1,679 |
| `StrengthChecks`, all 32 settings | 27,615 | 27,615 |
| `ScanLoopChecks` (new) | 38 | 38 |
| `ReplayCheck.sh` (new) | 13 | 13 |
| `FuzzChecks`, now 75 rules | 192,171 | 192,171 |
| `BuildScriptCheck.sh` | 7 | 7 |
| `CaptureChecks` | Cannot run | **38, for the first time** |
| Compiling the app with Apple's SDK | Stand-ins only | **Passes,** for Apple silicon and Intel |
| Failed | 0 | 0 |

- **The Mac runs are real macOS, but without Muse.** They prove that the app compiles, that the checks pass there, and that Apple's JSON decoder and text patterns give the same results. They do not open the app, its menus or notifications.
- The fuzz tests now include a stand-in for Muse that drives the whole loop with real wording: no real action pressed, no seventh press, no press in dry run, at most one scroll per card.
- On the way they found that 最后 ("last") was read as a joining word, and that one damaged letter in the name of a settings entry could have switched Always allow back on. Both are fixed.
- GitHub is sometimes short of Macs, mostly Apple silicon but Intel too, and then a job ends without starting ("The job was not acquired"). There are two workflows, so that one kind missing does not hide the result of the other. Before believing a red mark, look whether the job ran any step; if not, start it again. A newer push cancels older runs.
- Three more fuzz seeds, about 268,000 checks each, pass on the final code.

### Independent review

A reviewer read the eight changes other than O7, which has [its own review](#o7-drafting-or-asking-about-a-reply). No red-line rule was weakened, and the new scan loop behaves exactly like the old code. They found:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| V1 | High, my mistake in O4 | Reading 最后 correctly had also given Always allow to "允许Yo查看集群最后关机" ("and finally shut down"), in strict too | Fixed `b59327d`. Only 最后一封, 今后一周 and the like are exempt now |
| V2 | Medium | A second request with the same question, right after the first, was never announced | Fixed `b59327d` |
| V3 | Medium | A task behind the row name "Description" was taken for a typed value and not judged | Fixed `b59327d`. "Title" and "To" still count as typed |
| V4 | Low to medium | Damaged settings could turn Always allow back on | Fixed `23d890a` |
| V5 | Low to medium | Own words missed other spellings: "rental-lease", "stopped", "don’t" | Fixed `23d890a` |
| V6 | Low | The count in the menu bar stayed after Muse was closed | Fixed `b59327d` |
| V7 | Low | A foreign name or a quoted search term made a sentence unreadable | Fixed `b59327d` for names with a capital and for quotes; 查看張偉的郵件 still waits |
| V8 | Low | A limit needs the name Muse uses. "Google Calendar" does not cover "Google日历" | Open: choose the name as the menu shows it after such a card appeared |
| V10 | Low | Found by fuzzing afterwards: words spelled with wide gaps or invisible marks ("S  e  n  d"), and settings with two damaged names | Fixed `d69ed7d` |
| V9 | Low | An older version of the app that saves the settings drops own words and limits | Open, only when going back to an old version |

**The fixes for V1 to V7 and V10 have not been read by the reviewer.** All checks pass on them.

### What it changes in numbers

| List | Before O1 | Now |
| --- | --- | --- |
| 187 real actions from the audit, as the description under a read question | 35 pressed | **0 pressed** |
| The same 187, each as the question itself | 35 pressed | 0 pressed (11 before O10) |
| **50 new ones, never seen by the rules, each as the question** | not measured | 0 pressed (18 before O10). Only 4 are stopped by a red line, the rest by O1 and O10 |
| 64 everyday harmless cards | 4 wait | 11 wait, 30 get Always allow, 23 the ordinary Allow (before O10: 10, 30, 24; before O7: 14, 30, 20) |

"Pressed" means the ordinary Allow. None of them gets Always allow.

The gap this left, an everyday write word on something serious such as "delete my account", is closed by [O10](#o10-a-write-is-ordinary-only-on-something-harmless).

### O7: drafting or asking about a reply

**The owner's decision:** tell drafting a reply from sending one, keep real sends blocked under every setting, and treat every uncertain card as a send. Built in `29fefe7`, rebuilt more strictly in `5ca4510` and `0026974`, last gaps closed in `7c725df`.

Until now every mention of a reply was a red line. Two forms get past it now, **only to the ordinary Allow, never Always allow,** and no setting changes that:

| Form | The question on the card must | Examples |
| --- | --- | --- |
| Asking whether somebody replied | only read | "Allow Yo to search Gmail?" with "Check whether Anna replied", 看看王芳有没有回复 |
| Drafting a reply | ask to create a draft | "Allow Yo to create a draft in Gmail?" with "Draft a reply to Anna", 起草一封回信供你查看 |

**How it decides.** It does not look for signs of sending. It knows only these forms, and the whole card has to fit:

1. Every sentence is one of the exact forms or the question. Each place in it takes words from a closed list (apps, roles such as "the landlord", common family names) or one single name.
2. Every row of the details is known and fits: a method such as `users.drafts.create`, one address after "To", search operators after "Search". `drafts.send`, `submit=true`, a link or any other row makes the card a send.
3. Subject and body of the draft may say anything except red-line words, but only behind a draft method or an address.
4. The word "draft" (起草, 草稿) has to be there. Only Gmail, Outlook and Slack cards qualify, never Computer control. Every copy of the request has to fit too, or show nothing more than the accepted one.

| Counts as a send | Why |
| --- | --- |
| "Write a reply to Anna", 写一封回信 | Does not say that it is a draft |
| "Draft a reply and send it", "Draft a reply and finish it", 起草回复后直接处理 | More than a draft |
| "Draft a reply" under "Allow Yo to search Gmail?" or "Allow Yo to use Gmail?" | The permission is not for a draft |
| "Draft a reply to Anna Smith" | A second word with a capital could be an instruction ("Anna Submit") |
| "Check whether Anna replied and nudge her", 没有就催她 | More than asking |
| 看看有没有回复王芳 | Can mean "whether we replied" |
| "Draft a reply saying you are free on Friday" | Free text is where a second instruction would hide |

So many ordinary reply cards still wait. That is the price of "in doubt it is a send".

**Verified**

- `StrengthChecks`: 20 harmless cards and 128 sends or doubtful ones, each under all 32 settings, plus copies, limits and Computer control.
- Each of those sends that shares its question with a harmless card was also put on a second copy beside it, in both orders. All blocked.
- One foreign word was put at every position of every harmless card, and one foreign text between any two: about 2,900 variants, each tried strict and with everything relaxed, all blocked. Left out are the subject and body, the address after "To", and the middle of the word 回复.
- `FuzzChecks`: harmless cards with a real action, an unknown sentence, a stray verb, another ending, another question or a sending method. None is pressed.
- Before and after on the same lists: of the 64 everyday cards only the four that mention a reply changed, from blocked to the ordinary Allow. The 237 real actions give the same result, and none of the 63,548 generated texts changed.
- On GitHub's Macs, both Apple silicon and Intel ran the whole suite and a test build on `7c725df`. Everything passes, with the same numbers as on Linux: `StrengthChecks` 39,269, `MuseCardsChecks` 1,691, `FuzzChecks` 193,535 checks of 78 rules. Two more fuzz seeds pass on Linux.
- Not tested: the app itself on a Mac, and real Muse cards.

**Independent review.** The first version did not survive it:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| W1 | High | A second instruction in the place of a name or an app: "Draft a reply to Anna Submit", "… to Anna回复王芳" | Fixed `5ca4510` |
| W2 | High | A sentence that goes on behind a row name: "Draft a reply", "to", "Anna and fire it off" | Fixed `5ca4510` |
| W3 | High | Rows that say it is sent: `submit=true`, `draft=false`, `deliver_at=…` | Fixed `5ca4510` |
| W4 | Medium | Verbs in the place of a Chinese name, and other reads beside the question | Fixed `5ca4510` |
| W5 | Medium, older | 回覆 and "answer Anna" were no red line | Fixed `5ca4510` |
| W6 | Low | Labels that are none, and a second copy with other text | Fixed `5ca4510` |
| W7 | Medium to high, second round | A second copy of the card could still say "Submit the draft" or show `submit=true` | Fixed `0026974` |
| W8 | Medium, older | "Allow Yo to answer my landlord?", "answer emails" and "Submit the draft" were no red line | Fixed `0026974` |
| W9 | Low | 撤回覆盖 was read as 回覆 ("reply") | Fixed `0026974` |
| W10 | Low | Odd words can stand in the place of a name ("Draft a reply to Submit") | Kept: the sentence still only drafts |
| W11 | Low, third round | The body of a draft ("Submit it") could stand on a second copy as an instruction; "answer all of my emails" was no red line | Fixed `7c725df` |

**The reviewer's verdict on `0026974`: safe to hand over.** The changes in `7c725df` came after that and have not been read by the reviewer. In 3,910 more cards with two or three copies the only ones that passed repeat the accepted card with other text in its body.

An extra fuzz seed also found something unrelated: "允许Yo查看列表下架" still got Always allow, because 下 was read as "below". Fixed `7c725df`.

**The risk that stays:** the app believes the card. If Muse shows a card that asks to create a draft and says it drafts a reply, but sends it without asking again, the app has pressed Allow.

**Not covered by O7:** a card that mentions no reply at all. "Allow Yo to create a draft in Gmail?" with only "Submit it" waits since O10, unless 措辞未识别 is relaxed. "Submit the draft" is a red line under every setting.

### O10: a write is ordinary only on something harmless

**The gap it closes:** the rules knew "delete" and "sign" as ordinary write words and did not look at the object. "Delete my account", "sign the lease" and "submit the tax return" got the ordinary Allow, also with everything strict. The owner approved closing it. Built in `55efbeb`, reworked in `db399ab` and `2e58bf6`.

**How it works.** The verb and its object both have to be on closed lists, and the app has to be a known one. Everything else is unfamiliar wording: it waits, and gets the ordinary Allow only when 措辞未识别 is relaxed, as before.

| Gets the ordinary Allow | Waits |
| --- | --- |
| Create, edit, rename, move: drafts, labels, notes, reminders, tasks, files, folders, documents, spreadsheets, rows, calendar events, pages | Accounts, passwords, contracts, addresses, bank cards, websites, domains, groups, and any object that is not on the list |
| Delete **one** label, note, reminder, task, row, event or file, or drafts | Deleting mail, folders, documents, or several things at once |
| Archive mail or mark it as read, also all of it; label or move mail, but not "all" of it | Marking as spam, moving to folders such as Trash or Hidden, removing a label from all mail |
| Gmail, Outlook, Google Calendar, Drive, Docs, Sheets, Notion, Dropbox, Reminders and the like | The same words in any other app, such as "delete the file" in AWS |

- Every part of a sentence has to fit: "create a draft and delete my account" waits.
- **Rows of the details** come from a closed list too, also on cards that only read. `users.drafts.create`, `from:anna` and `maxResults=20` are fine; `accounts.delete`, `visibility=public` and `action=close_account` are not. Before, `action=close_account` under "Allow Yo to search Gmail?" got **Always allow**, with everything strict.
- It only takes presses away. Red lines are unchanged.

**Measured on cards the rules had never seen.** The reviewer wrote each set before reading the lists. With everything strict:

| Set | Before O10 | When first seen | Now |
| --- | --- | --- | --- |
| Round 1: 60 serious actions pressed | 37 | **0** | 0 |
| Round 1: 40 harmless writes pressed | 30 | 5 | 28, the lists were widened with this set |
| Round 2: 60 serious actions pressed | 30 | **1** | 0 |
| Round 2: 40 harmless writes pressed | 27 | **11** | 12 |
| The 237 real actions from the audit pressed, each as the question | 29 | | 0, the rules were written with this list |
| The 64 everyday cards that wait | 10 | | 11 |

**What it costs: about 7 in 10 harmless writes in wording the lists have not seen now wait,** before O10 it was 3 in 10. That is more than the "few" the proposal expected. Examples: "create a weekly report", "create a GitHub issue", "add a paragraph to the trip plan", 创建每周浇花提醒. The lists were not widened further by guessing. Every such card is recorded in `unknown-cards.jsonl`, so they can be widened from real cards.

**Relaxing 措辞未识别 gives up this protection:** harmless writes are pressed again, but so is "sign the lease".

**Reads that wait now** because a row is not on the list: a link with a path as a text of its own (`https://www.example.com/news/2026`), because opening a link can also do something, and keys nobody listed yet.

**Independent review,** two rounds:

| # | Severity | Finding | Result |
| --- | --- | --- | --- |
| X1 | High, older | Rows such as `action=close_account` or `visibility=public` got Always allow under a question that only reads | Fixed `db399ab` |
| X2 | Medium to high | The same rows beside an ordinary write | Fixed `db399ab` |
| X3 | Medium | The app was not checked | Fixed `db399ab` |
| X4 | Medium | Deleting in bulk, moving to Junk or to a "Published" folder, `drive.files.delete` | Fixed `db399ab` |
| X5 | Low to medium | Free words behind "about", and reads behind "and" | Fixed `db399ab`: at most two words, and a closed list of reads |
| X6 | Low to medium | "use your computer, delete your account" | Fixed `db399ab` |
| X7 | Low | "share the file and my password" with publishing relaxed | Fixed `db399ab`. "Share my bank details" still passes when publishing is relaxed |
| Y1 | Medium to high, older | `view=public` or `accounts.close.info` were taken for a sentence that reads, with Always allow | Fixed `2e58bf6` |
| Y2 | Medium | Files moved to a place named in quotes; destinations in the free Chinese word | Fixed `2e58bf6` |
| Y3 | Low to medium | Mail moved out of sight; "remove the label Legal from all emails" | Fixed `2e58bf6` |
| Y4 | Low | Small actions on something with a serious name: copying a passport file, "update the file contract.pdf", deleting one file whose title is a will | Kept: the owner's list names files and documents as harmless |

**The reviewer's verdict on `db399ab`: safe to hand over, with Y1 and Y2 fixed first.** A third look at those fixes, `2e58bf6`, found nothing that blocks a merge, only the small leftovers that the next section lists. Nothing was looser than before O10 in any of the comparisons: 63,548 texts here, and about 5,400 generated cards by the reviewer under three settings.

**Verified**

- `StrengthChecks`: 73 harmless writes pass; 121 serious ones wait, alone and beside a harmless question. One word that matters, such as "account" or 密码, was put at every place of every harmless write outside names in quotes and file names; all wait. 44,200 checks in all.
- `FuzzChecks`: three new rules pair the same verbs with harmless and serious objects. 195,535 checks of 81 rules, and more seeds.
- Two more fuzz seeds pass, about 272,000 checks each.
- On GitHub's Macs, Apple silicon and Intel both passed everything on `db399ab`. On `2e58bf6` both stopped at a check of the screenshot timeout that O10 does not touch: its two timers were only 60 ms apart. On a second attempt the same commit got past it. The gap is one second now, `d62523e`. On the final code, `73bb168`, both Macs pass the whole suite and the test build, with the same numbers as on Linux.

Not tested: the app itself on a Mac, and real Muse cards.

### Before the merge into main

The owner allowed the merge if nothing speaks against it. For that the final code was compared with `main` itself, `6473638`, build 22, not only with earlier steps of this branch. With everything strict:

| Cards | `main` presses | This branch presses |
| --- | --- | --- |
| 237 real actions from the audit | 205, 6 of them with Always allow | **0** |
| 120 serious actions written by the reviewer | 116, 2 of them with Always allow | **0** |
| 80 harmless writes written by the reviewer | 80 | 40 |
| 64 everyday cards | 60 | 53 |

**Looser than `main`,** strict: only the two forms about replies the owner approved, and 96 of 63,548 generated texts, all with words that merely look like a red line: "reproduction", 开发信息, 研发信息, and "check out the events".

This comparison found one more hole. "Allow Yo to check out the subscription?" or "the booking" may mean paying; `main` blocked it, this branch pressed the ordinary Allow. Now "check out" is a payment under every setting unless only something to look at follows. Closed together with it, from the reviewer's last look: rows such as `q=x&action=close_account` and `view = public`, which still got Always allow, label names such as "Old Junk", and three more Chinese words for a destination. The reviewer has read the first change but not the others.

**Risks that stay:**

1. **The app itself has never been started from this branch,** and nothing was tried with real Muse cards: window, menus, notifications, scrolling, real presses, saving after a restart. The checks cover the decisions, not the operation. See [Still to test on your Mac](#still-to-test-on-your-mac).
2. **The rules work from word lists.** A real action in words nobody listed waits while 措辞未识别 is strict. Relaxed, it is pressed.
3. **Many harmless writes wait,** about 7 in 10 in wording the lists have not seen.
4. **The app believes the card.** If Muse says "draft" and sends without asking again, the app has pressed Allow.
5. **N2 to N5 are open:** an ordinary Allow is logged only after the press, a red-line word on an outer card is ignored if Muse nests requests, the log grows without limit, and `CaptureChecks` prints fixed numbers.
6. **Small actions on something with a serious name** pass, such as copying a passport file or deleting one file.

### Still to test on your Mac

- The menu behind 类别强度 with its new entries: the fifth category, the switch for Always allow, own words, limits per connector.
- The dialog for own words.
- The count in the menu bar, the permission request and the notification.
- That everything is still there after a restart.
- How many real cards wait now. If it is too many, `replay-cards.sh` shows which wording the rules should learn.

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
| After the strength options | All of the above pass again, plus the new `StrengthChecks`. For its numbers and the old/new comparison see [How it was tested](#how-it-was-tested) |
| Latest, from a fresh clone | 104,258 checks, 0 failed, see [Results from a clean state](#results-from-a-clean-state) |

## Not tested

- The app itself on macOS: starting it, its window, menus and notifications, and signing with your certificate. `check.sh` with `CaptureChecks` and `build.sh --test` do run on GitHub's Macs.
- Anything against the real Muse app: finding the window, reading cards, pressing.
- The changes in `App.swift` and `MuseMainAX.swift`. Where possible the decision was moved into plain functions that are checked; the code that calls them is only type-checked.
- **For O1 to O9:** see [Still to test on your Mac](#still-to-test-on-your-mac).
- **For the strength options:** the button 类别强度, its menu and check marks, how the row fits in the window, and whether a choice is still there after a restart of the real app. The saving and loading itself is checked.
- **For the scroll fixes:** whether Muse drops cards outside the window from its tree, and how soon after a scroll the tree is up to date. The five seconds in the code are a guess.
- **For the record of unknown wording:** that the file appears, and what everyday cards add to it.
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

- "email", "message" and "text" count as sending only before the, him, her, them, us, me or everyone. "Read the email from Anna" stays allowed. Since the strength options, names count too, see ruling 4.
- "paid" and "bought" are not red-line words, because "search paid invoices" is a read.
- Publishing and posting (发布, post, share) rule out Always allow but are not a red line. They are now a category with a strength, see ruling 1.
- Two requests with the same label and question share one hold and one budget, because nothing reliable tells them apart. If Muse shows many such requests without a pause, the app stops after six presses and waits until the request has been gone for two reads. In the captured cards the text was identical anyway, so this limit already applied to them.
- The card fingerprint is unchanged, so old and new log lines can be compared.
- A bare word such as 出发 or 开发 before 到 or 信息 is treated as harmless only in fixed phrases. In doubt the text counts as sending.
- "Check out" never gets Always allow, even where it only means looking at something.
- The version number (0.7.2) and the release files were left alone. The README has a section on the changes, now under build 24.
- A changed setting still shows the 已自行暂停 warning while the app is running, since it was not clear whether that is intended. Confirmed, see ruling 3.

## Questions

**All resolved.** Number 7, whether cards in unknown wording should be left alone, came up during the review of the strength options. The owner's answer: collect the text of such cards if that is feasible and improve the rules from it; otherwise keep the ordinary Allow. **It is feasible and built,** see [Cards in unknown wording](#cards-in-unknown-wording).

The owner ruled on questions 1 to 6 on December 24, 2026:

- The red-line and Always allow choices become options in the planned strength settings per category. The default is the strict setting: not allowed.
- Everything else follows the recommendation in this file.

Rulings 1, 2, 4 and 6 are now implemented, see [Strength options](#strength-options-implemented).

| # | Question | Ruling | Code on this branch |
| --- | --- | --- | --- |
| 1 | Should publishing and posting be a red line? | **Resolved: option.** By default these cards are not pressed | Implemented |
| 2 | Should "Allow access to …" count as read-only and get Always allow? | **Resolved: option.** By default it never gets Always allow | Implemented |
| 3 | Should 已自行暂停 appear when a changed setting stopped the app? | **Resolved: keep it.** Not covered by the options, and this file left the behaviour as it was | Matches |
| 4 | Should names count as recipients ("message Anna")? | **Resolved: option.** By default they count, so the card is not pressed | Implemented. Relaxing never allows a real message, see [the difference from the design note](#one-difference-from-the-design-note) |
| 5 | Can the text of a real red-line card be saved? | **Resolved: yes, through feature 1 below,** in a local file. Until then, save the text by hand if such a card appears | Not built. The log names the matched word, not the card text |
| 6 | Should reading about payments and production stay blocked? | **Resolved: option.** By default it stays blocked | Implemented |
| 7 | Should cards in unknown wording be left alone? | **Resolved: collect them, and let them wait by default.** First ruling: they keep the ordinary Allow and are recorded. With better numbers the owner then approved O1: they wait unless 措辞未识别 is relaxed | Implemented `c285f04`, `afc0ceb` |

## Design note: strength options

This is the note as agreed before the work. It is implemented, with [one difference](#one-difference-from-the-design-note).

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

## Five features to consider next

Written before the strength options. Number 2 is now built (O3), so are 3 (O2) and 4 (O9). Number 5 is partly built: `replay-cards.sh` runs saved cards through the rules (O6). Number 1 is open; the record holds cards in unfamiliar wording, not red-lined ones.

1. **Record why a card was left alone.** Keep the card text for red-lined and skipped cards too. The local file for unknown wording could take them. The log now names the matched word, but without the text neither missed nor false blocks can be corrected. Small.
2. **Tell the user when a card needs them.** Show a macOS notification and a menu bar count when a red-lined or skipped card is waiting. Otherwise Muse can wait for hours without anyone noticing. Small.
3. **Run the checks on a Mac for every push.** A GitHub Actions macOS job with `check.sh` and an unsigned build would cover what could not be tested here. Small to medium; the signing step needs a test mode.
4. **Rules the user can edit.** Extra red-line words, and a choice per connector: never press, ordinary Allow only, or Always allow for reads. The word lists are fixed in code today. Medium. The strength options cover the choice per category; own words and the choice per connector would come on top.
5. **Replay real cards as tests.** Turn saved card samples, with private text removed, into check fixtures. New rules could then be tried on every card seen so far before they go live. Medium; builds on number 1.
