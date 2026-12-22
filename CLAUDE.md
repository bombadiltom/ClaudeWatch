# ClaudeWatch

A macOS 14+ menu bar app (SwiftUI `MenuBarExtra`, `.window` style, Swift 6, `LSUIElement`). It shows Claude
plan limits and the usage and cost of Claude Code sessions, read from local files only. The README describes
the features and the data sources. This file covers what you need to change the app safely.

## Build and test

- The Xcode project is generated: edit `project.yml`, never `ClaudeWatch.xcodeproj` (it's git-ignored). Run
  `xcodegen generate` after adding, removing or renaming files.
- Tests: `xcodebuild -project ClaudeWatch.xcodeproj -scheme ClaudeWatch -derivedDataPath build test`.
- To see the UI without clicking the menu bar, render it with your real data to PNGs (menu per period, menu bar
  label, Settings):
  `TEST_RUNNER_CLAUDEWATCH_SNAPSHOT_DIR=<dir> xcodebuild … test -only-testing:ClaudeWatchTests/SnapshotTests`.
  Look at the images before calling a UI change done. Scrollers and hover states don't show in them.
- Tests that need a `UsageStore` must pass `UsageStore(defaults: UserDefaults(suiteName: …))`. The test host is
  the app itself, so `.standard` is the user's real settings. For the same reason, anything the app does at
  launch to real files (like `LegacyMigration`) must skip itself under XCTest.

## Where the data comes from

| Data | Source | Code |
|---|---|---|
| Tokens, cost per request | `~/.claude/projects/**/*.jsonl` (Claude Code and Desktop Code sessions) | `TranscriptScanner` |
| Side requests (classifier, titles) | `cost-state` records in the same files | `SideRequests` |
| Live sessions, names | `~/.claude/sessions/<pid>.json` | `SessionDirectory` |
| Desktop session titles | `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json` | `SessionDirectory` |
| Plan limits (5-hour, weekly) | `~/Library/Application Support/Claude/plan-usage-history.json` | `PlanUsageReader` |
| Live plan limits, exact resets | `~/Library/Caches/de.idiotentruppe.claudewatch/rate-limits/<session>.json`, written by the plugin `plugin/claudewatch` (every session, Desktop's Code tab included) or `scripts/claudewatch-statusline.sh` (terminal sessions) | `LiveLimitsReader` |
| Limit reached, reset time | `quotaLimits` of the `<synthetic>` 429 error records in the transcripts | `TranscriptScanner` |

- None of these formats are documented. Parse loosely and degrade quietly: return nil or skip the record,
  never crash.
- **Deduplication:** by message id, keeping the earliest copy. Claude Code writes one line per content block,
  and forks copy earlier messages.
- **Backend:** taken from the message id prefix. `msg_bdrk_` is Bedrock (AWS cost), `msg_vrtx_` is Vertex, and
  anything else counts against the plan (plan tokens, valued at API list price).
- **Bedrock regional premium:** transcripts don't record which inference profile a session used. Geographic
  and in-region profiles cost 10% more than global ones, which is the user-set "Bedrock surcharge".
- **Plan limits:** Desktop saves a sample only every 15 minutes, and only while it runs. `PlanEstimator` adds
  the plan usage since the last sample, at a %-per-dollar rate learned from Desktop's own samples. It also
  infers the 5-hour reset from the first plan request after the previous window ended. Claude Code's
  readings (`LimitReading`) are account-wide and exact, so the newest of them and Desktop's sample is the
  base, and their reset time anchors the window. Cowork runs Claude Code inside a VM, so its transcripts
  aren't readable from the Mac: only Desktop samples and Claude Code readings see Cowork usage. Don't read
  Desktop's cookies or Claude Code's keychain login to get live numbers.
- **Status line setup:** the script ships in the app bundle (a resource in `project.yml`). `StatusLineSetup`
  edits `~/.claude/settings.json` only when the user clicks Set Up or Remove, and only its `statusLine` entry.
  It edits the text (`JSONText`) instead of re-encoding, so the user's file keeps its order and formatting,
  and it writes only if the result parses to exactly the intended settings. A user's own status line is
  kept by wrapping its command, never replaced.
- **Plugin setup:** `plugin/claudewatch` is a Claude Code plugin (a mod: `hooks/register.ts`, tests with
  `claude plugin test plugin/claudewatch`). The repo root's `.claude-plugin/marketplace.json` makes the repo
  a marketplace for installing by hand. The app bundles the folder and `PluginSetup` copies it into a
  marketplace of its own in `~/.claude/claudewatch-plugin/`, then installs it with the `claude` command
  (never by editing Claude Code's plugin files), only on a click. It updates the installed copy at launch
  when the bundled version differs, so **bump `version` in its `plugin.json` with every change**, or
  Claude Code keeps the cached copy. `testWithRealClaudeCode` is opt-in because it changes `~/.claude`.
- **Starting pinned sessions:** `SessionLauncher` writes a `.command` script to the cache folder's `launch/`
  and hands it to Terminal (`NSWorkspace.open`, no permission needed) or iTerm (AppleScript, which needs the
  `com.apple.security.automation.apple-events` entitlement and `NSAppleEventsUsageDescription`). The script
  runs the pin's environment lines in the user's login shell; ClaudeWatch never runs or reads them itself.
  New `PinnedSession` fields must be optional, for the same reason as `FileState`'s.
- **Desktop accounts:** `DesktopLauncher` starts Claude Desktop as a new process, for another account with
  Chromium's `--user-data-dir` (Desktop ignores its own `CLAUDE_USER_DATA_DIR` in signed builds). Desktop
  allows one instance per data folder, so starting a running one brings it forward.
- **Several plans:** `PlanAccounts` makes one plan per organization from each Desktop folder's samples (their
  `org`), so folders logged in to the same organization share one. A Claude Code reading or plan request
  counts for the plan whose Desktop folder lists its session (`claude-code-sessions`); all others count for
  the organization Claude Code is logged in to (`oauthAccount.organizationUuid` in `~/.claude.json`, only
  that id), else the usual Desktop's. Never mix them into one plan. The menu bar follows the Desktop window
  last active (`DesktopProcess` reads its `--user-data-dir`) unless Settings picks a plan. `UsageReport.accounts`
  splits the totals by the same rule; the summary shows each plan's tokens and value.
- **Desktop pausing its samples:** Desktop samples only while its menu bar icon was opened within the last
  day, and says so in `~/Library/Logs/Claude/main.log` (`DesktopSampling`). All Desktop accounts write to that
  one log, so a pause line doesn't say whose it is: the reminder goes to the plans of Desktops that were
  running then and have no recent reading.
- **Deleted transcripts:** Claude Code deletes transcripts after `cleanupPeriodDays`. The scanner keeps entries
  of files that disappeared, so totals don't shrink.
- **Scanner cache:** the scanner reads incrementally (byte offset and inode per file) and caches its state in
  `~/Library/Caches/de.idiotentruppe.claudewatch/`. If you change what it stores per entry, bump
  `Cache.currentVersion` so old caches are discarded. A new `FileState` field must be optional instead:
  Swift's synthesized `Decodable` doesn't use default values, so a non-optional one would fail to decode the
  old cache, and with it the usage of deleted transcripts.
- **Bundle id:** `de.idiotentruppe.claudewatch` since 1.7; up to 1.6 it was `de.lorenz-unna.claudewatch`.
  `LegacyMigration` copies the old settings and moves the old cache once at launch. Never drop the cache: it
  holds the usage of deleted transcripts.

## Prices

`Pricing.swift` holds Anthropic list prices per bare model id; `normalize()` strips region prefixes and date
suffixes. An unknown model counts as "unpriced"; never guess its price. When adding a model, take the
prices from the claude-api skill or Anthropic's pricing page, and add a test case if it has a special tier.

## UI rules learned the hard way

- **Menu bar label:** it's drawn as one fixed-width `NSImage` (`MenuBarImage`). The popover hangs under the
  status item, so any width change moves the whole menu sideways. Keep every slot as wide as its widest
  possible text.
- **Period picker:** it's a custom fixed-width control (`PeriodPicker`). The native segmented `Picker`
  overflowed its frame and resized its segments when the selection changed.
- **Scroll view:** it spans the full popover width, and the content is inset inside it, so the scroller sits
  at the edge instead of over the numbers.
- **Bindings in `ForEach`:** use id-based bindings (`SettingsView.binding`). Reading a binding inside a closure
  that mutates the same array crashes with an exclusivity violation.
- **Time-relative text:** wrap it in `TimelineView`. Otherwise it freezes until the data changes.

## Privacy

The repo is public. Test fixtures and docs use placeholders (acme, globex, made-up UUIDs), never real
customer names, session ids, paths or emails. Release scripts keep `<apple-id>` placeholders.

## Releasing

Commit and push to `main`, then `scripts/release.sh <version>`. It tags `v<version>`, and the Release action
builds, signs, notarizes, publishes the GitHub release and updates `Casks/claudewatch.rb` in
`bombadiltom/homebrew-tap`. After it finishes:

- Download the zip and check it with `spctl -a -vv`.
- Compare its sha256 with the cask.
- Upgrade with `brew upgrade --cask claudewatch`.

Git and GitHub details:

- Use the SSH remote. The `bombadiltom` gh token can't push changes to `.github/workflows` over HTTPS.
- For `gh`, use `GH_TOKEN=$(gh auth token --user bombadiltom)`. The default gh account is a different one.
- Local releases (`--build-only`, `--publish-existing-tag`) clone the tap into `build/tap`, so commits use this
  repo's git identity. Keep it there, not in a temp folder.
