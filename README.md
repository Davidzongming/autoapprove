# AutoApprove

AutoApprove is a native macOS menu bar utility that handles ordinary pending approvals visible in the Muse main chat or its approvals panel. The released version, 0.7.1, uses local macOS Accessibility. It leaves the selected conversation and the user's input focus alone. It makes no network or model calls.

AutoApprove was called Muse Clicker up to release 0.7.1. The source is at [github.com/Davidzongming/autoapprove](https://github.com/Davidzongming/autoapprove); links to the former repository name redirect there. On first launch under the new name it copies the saved settings and dropdown samples from `~/Library/Application Support/MuseClicker/` and leaves the old files in place. Logs start fresh as `~/Library/Logs/AutoApprove.log`.

> **Status, December 23, 2026.** This repository contains the source of 0.7.2 (build 24), which has not been built or run on a Mac yet. There is no 0.7.2 download yet: the latest release is still 0.7.1. Build 22 has pressed the ordinary Allow on real Computer control cards, but its newest limits have only been checked offline, and the cause of an unwanted email send on December 21, 2026 is not confirmed. See [Live results and verification limits](#live-results-and-verification-limits).
>
> **Disclaimer.** AutoApprove is an independent personal project and is **not affiliated with, endorsed by, or sponsored by Meta**. "Muse" is a product name of Meta; it is used here only to describe what this utility works with.
>
> **The red-line filter is not a safety guarantee.** It reads only the text shown on the approval card. A generic Computer control card does not say that the next step sends an email or makes a payment, so the filter cannot catch it, and AutoApprove presses the ordinary Allow on it. The filter is covered by offline checks only and has never been verified against real payment, messaging, or production approval cards. Do not rely on it to stop a sensitive approval: pause AutoApprove (**Control + Option + Command + P**) before a task that could send, pay or publish.
>
> **Terms risk is yours.** Automatically approving prompts may conflict with the terms of the service you use it with. Read those terms yourself and use this utility at your own risk.

## What it does

- Recognizes the text and ordinary Allow and Deny controls inside each named pending request. The red-line filter applies to the text of the request itself. A payment, messaging or production request that the filter recognises from that text stays pending.
- Requires two stable observations and re-reads the target app, main chat, request content and control before sending `AXPress`. The current card can use one initial attempt and five re-clicks. Backoff, cooldown and an incomplete AX read do not replenish that budget.
- Logs each dispatched action with a sequence number, time, request summary, fingerprint and AX result. A follow-up log records whether the same fingerprint was absent in two complete reads of the same window. AX success alone does not establish that a real card was dismissed.
- First launch starts paused with dry run selected. In dry run, the app reports candidates and sends no input. Press **Control + Option + Command + P** to pause. The existing saved setting for Launch at Login and arming is restored when the target and permissions still validate.

## Install (unsigned build)

The release build is ad-hoc signed, not notarized, and not signed with an Apple Developer ID.

1. Download `MuseClicker-0.7.1.zip` from the [GitHub Releases page](https://github.com/Davidzongming/autoapprove/releases) and unzip it. Move `Muse Clicker.app` to `/Applications`. Release 0.7.1 was published under the former name, so the file and the app in it are still called Muse Clicker.
2. On macOS 15 (Sequoia) and later, right-click → Open no longer bypasses Gatekeeper. Try to open the app once so that macOS blocks it. Then open **System Settings → Privacy & Security**, scroll down to **Security**, click **Open Anyway**, and confirm with your login password. The button is available for about an hour after the blocked launch ([Apple's instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac), checked December 22, 2026).
3. Grant **Accessibility** (System Settings → Privacy & Security → Accessibility). This is the only permission AutoApprove needs. It takes no screenshots, so it does not need Screen Recording.
4. Because the build is ad-hoc signed, **every update resets the Accessibility grant**. After updating, remove the app from the Accessibility list and add it again, or toggle it off and back on, before relying on it.
5. Version 0.7.2 has a new name and a new bundle identifier, so macOS treats it as a different app from Muse Clicker 0.7.1. Quit Muse Clicker and turn off its Launch at Login first, because the two apps do not detect each other. Then grant Accessibility to AutoApprove.

## Build and run

Requires macOS 15.2 or later and Apple Command Line Tools. The build produces a locally signed universal application and a ZIP in `dist/`.

```sh
bash signing/setup-signing.sh
bash build.sh
bash check.sh
```

Use the same local signing identity and application path across builds to retain the macOS Accessibility grant. The build and checks leave the running app alone.

1. Launch the authorized build, select Muse, and confirm Accessibility is enabled.
2. Leave Muse on its main chat and turn on its Approvals panel if needed. Use dry run to verify what AutoApprove sees.
3. To arm automatic handling, turn off dry run and start. The menu bar item and pause shortcut stop sending actions.

## 0.7.2 (build 24)

Build 24 is build 23 plus the changes below. It has not been built or run on a Mac yet. The changes are covered by offline checks only; [REVIEW.md](REVIEW.md) lists each one with its commit, and what could not be tested.

- **Red line.** It also recognises ordinary wording for sending (发一封邮件, "email the landlord"), paying (下单, 转账, "buy", "place an order"), unsubscribing and production, and send verbs hidden behind an acronym, invisible characters or full-width letters. Words that only look like red-line terms ("reproduction", 开发信息) no longer block a card.
- **Always allow.** The question on the card must itself contain a read verb; a verb in the task description or the connector name is not enough. It must also start by reading, and nothing unknown may follow "and", a comma or "to"; otherwise the card gets the ordinary Allow. More write verbs and more Computer control wordings rule it out, and a reason found on one copy of a request applies to every copy.
- **Strength per category.** Four kinds of cards that can be harmless have a setting, strict by default: publishing, posting and sharing; reading a message next to a person's name; only reading about payments or production; and access requests. Strict means AutoApprove does not press the card, or, for access requests, presses only the ordinary Allow. The button 类别强度 in the window shows what is relaxed. **No setting allows a real send, payment, unsubscribe or production change.** They are recognised from the wording on the card, so the warning at the top still applies. With the defaults, more cards wait for you than before: "Allow access to …" cards no longer get Always allow, and publishing cards are not pressed.
- **Messages to people.** "Message Anna", "email my boss" and "post a message in Slack" are sending, and therefore a red line. So are more words for paying (付费, "wire $500"), unsubscribing ("opt out") and production ("deploy the app", 上线).
- **Record of unknown wording.** The rules work from word lists. A card with a sentence they cannot place still gets the ordinary Allow, but its full text is now saved once in `~/Library/Application Support/AutoApprove/unknown-cards.jsonl`, with that sentence marked, so the rules can be improved later. This also happens in dry run. The file stays on your Mac, only your user account can read it, and it stops growing at 5 MB. It can contain names and message text: read it before you share it, and delete it whenever you like.
- **Holds and budget.** The 25-second hold, the 600-second quarantine and the click budget belong to the request (its label and question) instead of its exact text, so opening the card's details no longer resets them. A card that is gone is released even while other cards are waiting.
- **Pausing.** Muse quitting while a scan starts no longer pauses the app, a pause in the middle of a re-check no longer counts as a failed press, and the menu bar warning about a pause the app decided on itself stays until scanning starts again.
- **Saved data.** An unreadable `state.json` is kept as `state.json.bad`. Launch at Login defaults to on only at the first launch. A failed copy of the old Muse Clicker data is retried at the next launch. The chosen target is kept when Muse is missing at launch.
- **Logs.** Always allow audit lines reach the main log even when the run ends during the press, card summaries include the task description, and dry run logs each waiting card once.

## 0.7.2 (build 23)

Version 0.7.2 lets AutoApprove press a direct **Always allow** button on read-only requests. This replaces the earlier rule that AutoApprove never presses Always Allow. Build 19 went into service on December 13, 2026 at 14:58 New York time. The latest GitHub release is still 0.7.1; 0.7.2 is available as source only.

- **Priority.** When a pending card in the Muse main chat has its own `Always allow` / `Always Allow` / `始终允许` button that is enabled and exposes `AXPress`, and the request is read-only (see below), AutoApprove presses it. Otherwise it presses the ordinary Allow button as before. Labels match exactly after case and whitespace normalization, so a broader label such as "Always allow for all apps" is ignored. Two Always buttons in one card make the card ambiguous and it is skipped.
- **Unchanged guards.** The red-line filter runs first and still blocks the whole card. An Always press goes through the same checks as an ordinary Allow: two stable observations, a fresh re-read of the window, the same card fingerprint, ownership proof, main-chat URL, and the click budget. Only `AXPress` is used. No key or pointer events are sent.
- **Audit record.** Every Always press writes an intent line before the press and a result line after it, to both `~/Library/Logs/AutoApprove.log` and the append-only `~/Library/Logs/AutoApprove-always-allow.log`. Each line starts with `[ALWAYS-ALLOW]` and records an ISO-8601 timestamp with time zone, the route, the exact button label, the `AXPress` result code, the PID, the fingerprint prefix, the app version and the card summary. If the intent line cannot be written to the dedicated file, AutoApprove does not press Always allow.
- **Fallback.** If the Always `AXPress` does not return success, or the audit write fails, that card is downgraded for the rest of the process and later rounds plan the ordinary Allow. After a press with an unconfirmed result the existing 600-second quarantine still applies before the card is touched again. AutoApprove never presses twice within one attempt.
- **Dry run.** Dry run presses nothing, writes no audit lines and logs `会点：始终允许`.
- **Read-only requests only.** Always allow is a standing grant, so AutoApprove presses it only when the card is positively recognised as a read request (for example searching or viewing mail) and mentions no writing, sending, deleting, managing or sensitive-site wording. Anything else gets the ordinary Allow, with the reason logged once. Unknown wording counts as not eligible.
- **Computer control never gets Always allow (build 22).** Builds 18 to 21 also allowed Always allow on Computer control cards. Those cards carry generic wording, so a standing grant would cover anything the assistant does on screen later, including sending. From build 22 a Computer control card gets the ordinary per-task Allow only, even when its task text sounds read-only. If such a card offers Always allow but no ordinary Allow, AutoApprove does not press it.
- **Red line additions.** The hard block now also covers the wording Muse itself uses, such as 发邮件, 退订, "send mail" and "unsubscribe". A red-lined card is never pressed at all.
- **Any send wording is a red line (build 21).** Up to build 20 the red line knew fixed phrases such as 发送邮件 and "send email". A card worded differently, for example 发送草稿 or "Send the draft", was treated as an ordinary write request and got the ordinary Allow. On December 21, 2026 a drafted email was sent after an automatic Allow press. This gap is the likely cause, but the wording of that card has not been confirmed. From build 21 a send, reply or forward verb anywhere on the card (question, task description or API method such as `users.drafts.send`) blocks the whole card, in Chinese and English. This is covered by offline checks only. It cannot help when the card itself shows no send wording, for example a generic Computer control card for a task that clicks Send in a browser.
- **One request, one candidate.** Muse can show the same request twice: inline in the main chat with three buttons, and in the approvals sidebar with 此任务内允许, a 更多允许选项 dropdown and 拒绝. Both copies share one identity, so earlier builds alternated between them and never reached two stable observations. AutoApprove now keeps one copy per request: the one with a usable direct Always allow button if there is one, otherwise the first with an ordinary Allow. A red line on either copy blocks both.
- **Dropdown samples (build 20).** When a request shows a dropdown opener, AutoApprove saves one read-only structure sample of that request (every displayed copy, plus any menu that happens to be open) to `~/Library/Application Support/AutoApprove/captures/`, one file per card fingerprint, at most 200 files, readable only by the user. Capturing presses nothing and does not change what is clicked. The files contain the text of the approval card and stay on this Mac.
- **Cards outside the window (build 23, not tried on a real card yet).** A pending card whose Allow button lies outside the Muse window used to be left alone. From build 23 AutoApprove may ask Muse to scroll that one button into view (`AXScrollToVisible`), and then runs every normal check again before pressing. It does not activate Muse, switch chats or search for cards. Each card is scrolled at most once, and only after 30 seconds without keyboard or pointer input. Cards with the same label and question count as one card; after a press, or once the card has been gone for 10 minutes, a card with the same question is new again. A card that is on hold, cooling down or out of presses is not scrolled. Red-lined cards are neither scrolled nor pressed. Muse shows no creation time on a card, so AutoApprove only knows how long ago it first saw one: cards already present when scanning starts, or first seen more than 30 minutes ago, are not scrolled. This starts over when Muse restarts. An old card that Muse loads later can still look new.
- **Pause reasons (build 23).** When a scan pauses the run by itself, the log now names the cause: Accessibility not granted, or a different bundle ID or path. A Muse process that is missing, has ended or can no longer be read is named in the log too, but the app then waits for Muse instead of pausing.
- **Main chat only.** Cards on other pages, such as a side chat under `/thread/…`, are still not handled.
- **No dropdown on real cards.** Live accessibility dumps from December 13, 2026 show the Gmail approval card with three plain buttons: 此任务内允许, 始终允许 and 拒绝. No dropdown was observed. AutoApprove still detects a dropdown opener (`AXPopUpButton`, `AXMenuButton`, or any element whose `AXHasPopup` is set) and logs it, but never expands one. The expand → verify → press → collapse sequence remains offline-checked logic that is not wired to the live app.

Offline checks cover label variants, broader labels, ambiguity, red-line precedence, read/write eligibility, fixtures copied from the live Gmail and Computer control cards, fingerprint parity with 0.7.1, plan priority, the downgrade store, the audit line format, the audit-failure gate and every branch of the dropdown sequence. 

### Live results and verification limits

On December 13, 2026 at 15:14:32 New York time, build 19 pressed Always allow on one live Gmail search card that Muse showed twice, inline in the main chat and in the approvals sidebar. The log recorded one plan line, the duplicate-request note, one `AXPress` that returned success, and the intent and result lines in both log files. Two follow-up reads no longer found the card. Ordinary Computer control cards kept receiving the per-task Allow.

On December 23, 2026, between 02:08 and 02:42 New York time, build 22 pressed 17 live approval cards on one Intel Mac. All were Computer control cards and all got the ordinary per-task Allow. Each `AXPress` returned success, and two follow-up reads no longer found the card.

What this does not show:

- The log recorded no Always allow button on any of those 17 cards. The build 22 rule that leaves Always allow alone when a Computer control card offers it is covered by offline checks only.
- Build 22 has not met a red-lined card yet. On December 22, 2026 build 21 left two live cards unpressed because of the red line, but the log does not keep the text of such cards, so it is not known whether the wording added in build 21 was what matched.
- The cause of the December 21 send is not confirmed. The build 21 change closes the likely gap, but it has not been shown to stop that same card.

The rule that keeps Always allow off write-type cards is also covered by offline checks only. The dropdown path has not been exercised live. A card that appears only in the sidebar receives the ordinary Allow.

## 0.7.1 (build 17)

Version 0.7.1 went into service on December 10, 2026 at 17:14 New York time. It recovers Muse accessibility window discovery across Spaces: when the Muse window lives on another Space, 0.7.0 could fail to discover it and stop scanning; 0.7.1 enumerates the windows reliably regardless of which Space is active. No matching, budget, or red-line behavior changed from 0.7.0. Version 0.7.0 (build 16) remains the rollback build.

## 0.7.0 (build 16)

Version 0.7.0 went into service on December 6, 2026 at 20:52 New York time (PID 33960).

The 0.6.0 logs recorded several pre-input failures on December 6, including 11:43:44, 11:54:33 and 18:23:03. The button's `AXWindow` attribute returned an `AXApplication` while the verified native window was an `AXWindow`. The comparison was between AX elements. The CG window number 47787 was diagnostic only. These failures happened before `AXPress` was called. Version 0.7.0 verifies ownership with the freshly enumerated native window → main Muse document → pending request → Allow child path and verifies the control's PID. The application-element fallback is accepted with that proof. A known contradictory window owner is still rejected.

The legacy matcher also combined the entire window's text and controls. Captured wording such as “wants to operate your computer” was outside its default context list. Two matching buttons vetoed the window. Applying the redline matcher to the transcript could block an unrelated ordinary request. Version 0.7.0 applies the unchanged redline matcher on each pending request subtree and queues the separate eligible cards independently. It does not require request IDs, infer their originating chat or treat historical rows as pending.

Version 0.7.0 scans the native main chat and visible approvals sidebar using only AX. There is no chat patrol, activation, OCR or click fallback from screen coordinates in the shipping path. Existing settings files remain valid. The former whole-window and OCR matching paths are retained for offline regression checks.

### Live results and verification limits

On December 6, 2026, AutoApprove sent `AXPress` for two ordinary live approval cards from separate disposable chats, one opened in native Muse and one in Chrome. The logs recorded action `#285` at 20:56:46 and `#446` at 20:59:02 (New York time). Both cards disappeared. Two follow-up reads of the same main-chat window found neither card's respective fingerprint (`dbb44aca1c59` and `62887fc643ed`).

The unchanged payment, messaging and production redline filter is covered by offline checks. Live red-line verification is still outstanding. Muse rendered generic Computer control wording on the live test card and did not expose the supplied red-line label on the card itself.

The card text did not contain the test markers. The two results establish those specific main-chat approvals. Coverage across Spaces and across all chats remains unverified.

## Historical 0.6.0 (build 15) recovery notes

The 2026-12-06 incident is consistent with a pre-input AX ownership failure being incorrectly quarantined. The 10:24:13 “AX 控件不再属于目标窗口” check precedes `AXUIElementPerformAction`, so that error proves no primary action was sent. Previously every non-global `ApprovalFailure` became `skipCard`, whose `wasSkipped` hold never took the ordinary 25-second timeout path. The 10:24:25 “等待 AX 命中” line can then alternate with a silently skipped candidate; log silence alone does not prove the timer stopped. Read-only process sampling during diagnosis found `tick → Detector.inspect → AXReader.snapshot`, with the main run loop alive. No application restart was used for diagnosis.

`AppDelegate.tick` is driven by a 0.85-second common-run-loop timer, not AX notifications. Window references are rediscovered each scan. This rules out a missed AX notification or a single permanently cached window reference as the scan driver's failure mechanism. A missing screenshot completion or a stalled asynchronous scan could previously retain `busy` indefinitely; that was a separate exposed risk, not established as the cause of this particular log gap.

The Dec 5 pause/start evidence also matches the old `stop()` clearing `DetectionGate`: after a pause at 15:44:48 and restart at 15:44:56, the same card received another batch (lifetime counts 7–12) and reached its cap again at 15:47:34. In this release, stopping runtime work and resetting stable observations no longer destroys card holds, skipped markers or click histories. Manual pause/resume and genuine settings changes preserve them for the current process lifetime; sleep/session suspension retains its existing semantics. State is not newly persisted across application termination.

- **Pre-input recovery (A):** `PreInputFailure` and known-unsent scan failures refund only the current reserved attempt. Three retries wait **2, 5, 15 seconds**, each requiring two new stable observations and the full original pre-input checks. A fourth failure cools for **600 seconds**, after which another bounded validation series is possible. An action already sent or with an uncertain result remains quarantined for **600 seconds**; it is never immediately retried.
- **Ownership evidence (B):** the original AX window `CFEqual` comparison remains intact. A mismatch logs both objects' role/subrole, AX hash, PID, bounds, the candidate CG window ID and any uniquely matching on-screen CG ID. An unavailable CG ID is explicitly unknown, particularly off-Space. No identity evidence yet justifies weakening this comparison, substituting PID equality, or changing its treatment of a different native window.
- **Click budget and recovery (C/R2):** a continuous card/window retains a maximum of **one initial attempt plus five re-clicks**. Observation gaps, content/geometry drift, pause/resume, settings changes, quarantine expiry and cooldown never replenish that budget. Confirmed disappearance uses the existing two complete empty observations; a distinct known window has its own history. Capped cards become eligible for a **verification-only probe every 600 seconds** and continue supplying disappearance evidence, but receive **zero further clicks** until disappearance is confirmed. The cap notice appears once per retained history. Cooldown releases validation eligibility, not a new batch of six; this reconciles recovery with the hard cap. Without a trustworthy card/session ID, focus changes alone cannot establish a new card.
- **Scan health (D):** `ScanHealth` tracks generation, sequence, phase, start and finish; whole rounds expire after **30 seconds**, screenshot callbacks after **3 seconds**. Cancellation/deadline permits are checked before input, record possible dispatch before an AX/event call, and fence off late results. Each round has its own detector actor so a stalled old actor cannot serialize subsequent rounds. Health summaries plus sampled round start/end messages appear every **300 seconds**; timeouts/cancellations and transitions between blocked, absent, found and all-candidates-held states are logged immediately. Identical waiting states are deduplicated. AX attribute/action requests also have bounded messaging timeouts; the existing elevated discovery retry is preserved.
- **Exposed chat windows:** eligible native windows receive two consecutive samples before rotation; large scans rotate their starting window every two rounds and never claim unvisited windows are empty. This covers ordinary matching Allow cards from a main or side chat **when Muse actually exposes them in an inspectable native AX window**. It does not switch chats, activate windows or navigate Spaces. Existing computer-control context, exact Allow/Deny matching, menu verification and ambiguity checks remain; a conservative runtime filter also refuses detected payment, messaging or production-related content.

Full all-chat coverage is **conditional, not established**. AX describes rendered UI, not a pending-approval service. The available evidence does not show whether unopened side chats or scheduled jobs have AX elements. Multiple cards in one shared window still fail closed because there is no verified card container/request ID; selecting chat rows speculatively would disturb user work, mix contexts and miss short-lived cards anyway. Supporting those cases requires verified enumeration of pending chat requests and stable per-card identity, or a supported application interface; no blind chat polling is implemented.

Offline checks exercise pre-input ownership recovery, bounded backoff, preserved budgets across pause/observation gaps, repeated cap cooldowns with no extra clicks, skipped-card recovery, visible flicker/isolation transitions, window scheduling, callback/round deadlines, generation fencing and sensitive-request rejection, alongside all existing word-list positive/negative, geometry, workflow, state and packaging checks. These checks use synthetic data and in-memory images, not live approvals.

The 0.6.0 rollout checklist called for verifying the reported version/build, existing Accessibility/Screen Recording status, target path, rule text, dry-run/arming mode and login preference. It also called for ordinary live tests of foreground, covered-window and Space changes, finite pre-input retry logs (including both window identities), continued five-minute health logs, pause/resume budget retention and the first-plus-five cap. The checklist included testing another exposed side-chat window while one was cooling, with unopened chats and same-window multi-card cases unverified for 0.6.0. Live test actions should have no payment, messaging or production effects.
