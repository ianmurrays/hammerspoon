# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Hammerspoon configuration written in Lua. No build step, no tests, no linter. To apply changes, reload the Hammerspoon config (Cmd+Shift+R in Hammerspoon console, or click "Reload Config" in the Hammerspoon menu).

## Architecture

**Entry point:** `init.lua` — requires all modules and calls their `.init(cfg)` methods with configuration.

**Module pattern:** Every module follows the same structure:
```lua
local M = {}
function M.init(cfg) ... return M end
function M.stop() ... end
return M
```

**Modules:**

| Module | Purpose | Hotkey |
|---|---|---|
| `slack_status` | Auto-updates Slack status based on WiFi network; manual overrides and custom status via menu | — |
| `window_manager` | Rectangle-style window tiling with fraction cycling (1/2 → 1/3 → 2/3) | Ctrl+Alt+Cmd + arrows/f/home/end |
| `window_layouts` | Stay-style layouts saved by hand from the unified menu, keyed by the sorted `screen:getUUID()` list of connected displays and stored with `hs.settings`. Each entry is bundle ID, app name, title, screen UUID and a unit rect (`toUnitRect`, stored as a plain table). An `hs.screen.watcher` restores after a 2 s settle; windows match by exact title, then the app's next free entry (`claims` maps entry to window id, freed when the window is gone). An `hs.window.filter` scoped to the saved apps' names places new windows 0.3 s after `windowCreated`. Reload does not move open windows | — |
| `scratchpad` | Encrypted markdown editor synced via iCloud | Ctrl+Alt+S |
| `gif_finder` | GIF search via Klipy API, copies URL to clipboard | Ctrl+Alt+G |
| `hyperduck` | Monitors iCloud file for URLs sent from iPhone, opens them on Mac | — |
| `battery_indicator` | Shows remaining battery time in menu bar | — |
| `screen_blur` | Full-screen blur overlay for privacy (downsample trick via `sips`) | Ctrl+Alt+B |
| `stt` | Local speech-to-text via TCP daemon (auto-managed) with 2 backends: parakeet-mlx (default) or Apple SpeechTranscriber via the `stt-daemon/apple-stt` Swift CLI (`backend = "apple"`, macOS 26+; the daemon streams int16 PCM to its stdin and forwards its `partial` JSON lines, so the pill shows the newest live words that fit its fixed width, and the whole transcript so far is re-polished in a loop (one LLM request in flight) for a panel above the pill, whose result is pasted when it matches the final text; `locales` option: a fn+Shift tap under 250 ms, measured with `event:timestamp()`, switches locale and discards that recording, because the daemon discards a recording when the client disconnects), with audio tones, media pause/resume, and history viewer; a transcript pasted into the same app as the last one gets a leading space unless a key or click landed there in between (`pastedApp`; Electron apps don't expose the cursor through accessibility, so it can't be read); a settings panel (`STT/settings.json` in iCloud, reread at each recording start, seeded once from the old `vocabulary.txt`) holds the vocabulary (appended to the LLM prompt only, since SpeechTranscriber ignores `AnalysisContext` contextual strings; DictationTranscriber honors them), a default style, and per-app styles keyed by the bundle ID of the app frontmost at recording start; the prompt is the fixed `CORE_PROMPT` plus the app's style or the default; at recording start `stt-daemon/window-context` (Swift CLI, run with `hs.task` so the accessibility walk stays off the main thread) prints the frontmost window's text, with on-device OCR as fallback, which goes into the LLM request in `<screen>` tags as a spelling reference only | fn+Space (toggle) / fn+Shift (hold; tap switches locale; Ctrl held at release also presses Return, shown as a ↵ badge) / Ctrl+Alt+H (history) / Ctrl+Alt+W (settings) |
| `stt_review` | Weekly AI review of `STT/history.txt`: an hourly `hs.timer` checks whether 7 days passed since `stt.lastReview` (`hs.settings`, the timestamp of the newest reviewed entry) and there are 10 or more new entries, then pipes them plus `settings.json` to `claude -p --model sonnet --tools ""` (`hs.task`) and writes `STT/reviews/<date>.md`. Suggest-only; a failed run leaves `stt.lastReview` so the next check retries. `hammerspoon://stt-review` runs it now | — |
| `clipboard_history` | Clipboard history with search, auto-skips password manager entries, 30-day retention | Ctrl+Alt+V |
| `mouse_grid` | Keyboard-driven mouse (Mouseless-style): full-screen hint grid + in-cell subgrid for click/right/double click, drag & drop, scroll mode, hold-final-key nudges; hints mode (Shortcat-style: async `hs.axuielement` scan of the focused window, prefix-free typed labels, Space → text search with Tab/Enter selection, temporary AXEnhancedUserInterface/AXManualAccessibility fixup for Chromium/Electron); free mode (hjkl relative movement, timer-driven, idle auto-exit, screen-edge glow indicator); context hint toast in all modes; canvas cached per screen, modal eventtaps while active | Tap left Cmd (grid) / Double-tap left Cmd (hints) / Tap left Alt (free) |
| `unified_menu` | Combines slack_status, hyperduck, scratchpad, screen_blur, clipboard_history, keyboard_lock, and window_layouts into a single menubar item | — |
| `eject_lock` | Eject key gestures via a `systemDefined` eventtap + `systemKey()`: double-tap locks the screen, 4s hold runs the "Eject TimeMachine Disk" Shortcut, with a toast counting down from the press (`/usr/bin/shortcuts run`); modifier combos pass through | Double-tap Eject / Hold Eject 4s |
| `whatcable` | Menubar view of USB-C/Thunderbolt port data via the `whatcable` CLI (`hs.task` + `--json`); refreshes on USB/battery/screen watcher events (2s debounce) plus 60s fallback timer | — |
| `keyboard_lock` | Keyboard clean mode: full-screen `hs.canvas` overlay plus an eventtap that swallows keyDown/keyUp/flagsChanged/systemDefined; tap is created at lock time so head-insertion puts it ahead of the `stt`/`eject_lock` taps; unlock by holding Esc or the mouse button 3s and releasing (mouse is deliberately not blocked; a short click does nothing), or the 5-minute cap | Ctrl+Alt+K |
| `voice_mode` | Claude Code voice conversations, driven by the `voice-mode` skill and `~/.claude/hooks/voice-mode.py` through `hammerspoon://voice-mode|voice-batch|voice-turn` URL events. The owner session is in `~/.claude/voice-mode-session` (removed on init, off, and shutdown); `stt` calls `claimRecording()` through its `on_record_start` option when a recording starts, which stops speech, mutes it until the next `UserPromptSubmit`, and returns the function that submits the transcript. Sends run one at a time. With an Orca handle or iTerm session (skill passes `$ORCA_TERMINAL_HANDLE`, `$ITERM_SESSION_ID`) it writes into that terminal without focus (`orca terminal send`, or `/usr/bin/osascript` via `hs.task` doing a bracketed paste then `\r`; Esc first if Claude is busy, never Orca's `--interrupt`, which is Ctrl+C); a failed send only copies and toasts, never falls back to the window. Otherwise: focus the saved window, Esc if busy, paste, Return, focus back; every step checks the window still has focus and the activation token still matches. A send with no `UserPromptSubmit` within 1.5 s counts as failed. MessageDisplay batches are spoken in index order, one line per utterance, skipping code fences and tables. While on, it keeps the stt pill up through `stt.setIdlePill` (`voice-idle`/`voice-thinking`/`voice-speaking`; stt's `hideOverlay` falls back to it), and with `auto_listen` it calls `stt.listen()` 1 s after the turn ends and speech stops: a recording that stops itself `auto_stop_seconds` after the last new partial (countdown in the stop button) or is discarded after `auto_stop_no_speech` with no words | fn+Space / fn+Shift (while on) |
| `pilot` | Voice control of the Mac. Haiku runs a tool loop over `hs.http` (`TOOLS` in `pilot.lua`); `ask_opus` streams Opus through `curl` (key and body on stdin) and either speaks the answer or pastes it into the focused field, and Haiku only gets a word count back. stt's `on_record_start` tries `pilot.claimRecording()` before `voice_mode`'s; the two modes exclude each other. `stt-daemon/pilot-ax <pid>` (Swift CLI) lists the focused window's text and controls as JSON; `press` finds the control again right before clicking. `session` and `gen` counters invalidate callbacks after off or an interruption: tools must check `alive()` before every side effect and call `done` once. Confirmations (`confirm`) are enforced in Lua, never in the prompt. Tool inputs are checked by `badInput`, not the API's `strict` mode (18 s on first use). Mail replies are pasted, because setting `content` of a reply through AppleScript does nothing. `pilot_test.lua` (run with `luajit`) checks the pure safety rules | Ctrl+Alt+P / Ctrl+Alt+Shift+P (hands-free) |
| `pilot_memory` | What Pilot learns, as files in iCloud `Pilot/` (`SOUL.md`, `MEMORY.md`, `skills/`, `suggestions.json`, `ideas.md`). No hotkey and no UI: `pilot.lua` calls it. `prompt()` is added to the system prompt once per session, so the prompt cache holds. `memoryChange`/`skillChange` return something to confirm; every save goes through `confirm` in `pilot.lua`, because a line planted by an email would steer later sessions, and the size limits keep the whole text visible on the card. The weekly review runs through Pilot's `opus()` while Pilot is off and only fills `suggestions.json`; `pilot.lastReview` (`hs.settings`) is the newest reviewed log line, and stays when the request fails. `hammerspoon://pilot-review` runs it now. Opus gets the memory for spoken answers, never for drafts | — |
| `notify` | Sticky notifications for Claude Code via `hammerspoon://notify?title=&body=&id=&tint=&iterm=&orca=` (sent by `~/.claude/skills/notify/notify`, which passes `$CLAUDE_CODE_SESSION_ID` as `id`): one row per `id` (a repeat `id` replaces title/body and shows an "N updates" badge) in a panel styled like the stt pill that hangs from the top edge of every screen; rows start below the notch, read from `NSScreen.safeAreaInsets` via JXA (`osascript -l JavaScript`) at init and on `hs.screen.watcher`. One canvas per screen, rebuilt on every change. `~/.claude/hooks/notify.py` (UserPromptSubmit, Stop, Notification) sends `turn=start` (dismisses the session's row, starts timing), `turn=end` (shown only for turns of `MIN_TURN` = 30 s or more) and Notification messages (not the idle reminder). Nothing shows while the target is in front: iTerm frontmost on that session (AppleScript), or Orca frontmost with that terminal active (`orca terminal show --json` without a handle). Click focuses the iTerm session (AppleScript `select`) or Orca terminal (`orca terminal switch`, then activate Orca) and dismisses; × only dismisses. `clickActivating(false)` keeps the click from activating Hammerspoon | — |
| `ntfy` | ntfy.sh subscriber: topics come from the Keychain entry `ntfy-topics` (comma-separated; the repo is public and a topic name works as its password). One `hs.task` runs `curl -sN https://ntfy.sh/a,b/json?since=<id>`; each `message` event becomes an `hs.notify` notification (`withdrawAfter = 0`, click opens `msg.click`, sound at priority 5). curl restarts 5 s after it exits, resuming from the last message id; a 60 s watchdog kills it after 120 s without output (ntfy keepalives come every 45 s) | — |
| `stall_log` | Diagnoses keyboard delays: a 0.25s `hs.timer` records main-thread stalls over 0.5s (with the console tail, for attribution) to `~/Library/Logs/hammerspoon-stall.log`; `stt`'s tap calls `log()` when a keyDown/flagsChanged event arrives over 150 ms late (`hs.timer.absoluteTime() - event:timestamp()`). Initialized last in `init.lua`, because the config load blocks the main thread | — |

**Unified menu integration:** Modules that appear in the unified menubar expose `getMenuItems()` (returns menu table) and optionally `setUpdateCallback(fn)` so the unified menu can refresh when state changes.

**Webview modules** (`scratchpad`, `gif_finder`, `slack_status` custom status form, `clipboard_history`, `stt` history and settings) use `hs.webview` with embedded HTML/JS, created through `panel.lua` (borderless transparent window, 30px shadow margin, `panel.show` remembers the frontmost app, `panel.hide(wv, restoreFocus)`, `focusChange` blur callback). `html_loader` prepends `html/panel.css` (shared `.panel`, `.panel-search`, `.panel-footer`, `.kbd` classes) to each module's CSS. `toast.lua` (`toast.show{icon, title, detail, tint, seconds, segments, active, replace}`, `toast.hide(c)`) replaces `hs.alert` in modules; `init.lua` keeps `hs.alert` for the startup keychain error. Communication between Lua and JS uses `hs.webview.usercontent` message handlers (`window.webkit.messageHandlers.<name>.postMessage(...)`).

## Secrets

All secrets are stored in macOS Keychain, never in code. Retrieved via `security find-generic-password`:
- `slack-status-token` — Slack API token (xoxp-...)
- `klipy-api-key` — Klipy GIF search API key
- `anthropic-api-key` — STT polish with Claude Haiku (falls back to `mistral-api-key`)
- `mistral-api-key` — STT polish with Mistral Small when there is no Anthropic key
- `scratchpad-encryption-key` — AES-256-CBC key for scratchpad encryption

## Workflow

- After completing a task, update `README.md` if the changes affect user-facing behavior, setup instructions, hotkeys, or module descriptions.

## Key Conventions

- **Lua scoping:** `local` forward declarations must appear *above* any function that references them (closures capture locals by position). If a function calls a forward-declared local, the `local foo` line must precede the function definition in the source file — not just precede the assignment `foo = function(...)`.
- Webview CSS: scope styles to specific containers (e.g. `.buttons button` not `button`) to avoid bleeding into other elements like emoji grids or custom widgets
- Modules use `hs.http.asyncGet`/`asyncPost` for network calls (non-blocking)
- Window animations are disabled (`hs.window.animationDuration = 0`) for instant snapping
- iCloud paths use `~/Library/Mobile Documents/com~apple~CloudDocs/`
- Slack status uses exponential backoff retry (`retryBaseDelay * 2^retryCount`) and debounced WiFi change handling
- STT media pause/resume uses `media-control` CLI (`brew tap ungive/media-control && brew install media-control`) for app-agnostic playback state detection on macOS 15.4+
