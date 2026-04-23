# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Single bash script (`setup-claude-ntfy.sh`) that installs Claude Code hooks for push notifications via ntfy.sh. When a Claude Code session completes a task, needs permission, or is idle waiting for input — and the task has exceeded a configurable duration threshold — a notification is sent to the user's device.

## Usage

```bash
bash setup-claude-ntfy.sh --topic "my-topic" --token "tk_xxx" [--threshold 30] [--server "https://ntfy.sh"] [--idle] [--no-permission] [--no-remind] [--yes]
bash setup-claude-ntfy.sh --uninstall [--yes]    # remove everything the installer wrote
bash setup-claude-ntfy.sh --version
bash setup-claude-ntfy.sh --history
bash setup-claude-ntfy.sh --trim-log [N]         # one-shot: trim ~/.claude/hooks/ntfy-sent.log to last N (default 1000)
```

`--threshold` defaults to 30 seconds; `--server` defaults to `https://ntfy.sh`. `--yes`/`-y` skips interactive prompts (also auto-skipped when stdin is not a TTY — tests, CI, piped installs).

## Files written

| Path | Purpose |
|------|---------|
| `~/.claude/hooks/ntfy-config.env` | Topic, token, threshold, server (chmod 600) |
| `~/.claude/hooks/ntfy-notify.sh` | Hook dispatcher shared by all events |
| `~/.claude/hooks/ntfy-sent.log` | Append-only JSONL of sent notifications |
| `~/.claude/hooks/ntfy-errors.log` | Hook error log |
| `~/.claude/settings.json` | Merged hook entries (existing keys preserved) |
| `~/.claude/CLAUDE.md` | Appended NTFY marker instructions |

## Architecture

The script performs four operations in sequence:

1. **Config generation** — Writes `~/.claude/hooks/ntfy-config.env` (chmod 600) with topic, token, threshold, and server settings.

2. **Hook script generation** — Creates `~/.claude/hooks/ntfy-notify.sh` with a two-layer design:
   - **Bash layer**: Reads JSON from stdin (Claude Code hook input), extracts `transcript_path`, sources config, passes the full JSON input to Python.
   - **Embedded Python layer**: Parses `hook_event_name` from input to branch on event type. Shared logic: parses the JSONL transcript to find the last external user message, calculates task duration, checks against threshold. Per-event logic:
     - **Stop**: Counts tool usage and collects edited file basenames + first Bash command from `tool_use` blocks. Extracts `<!-- NTFY: task | outcome -->` markers. Builds an **outcome-first title** (`Done: {project} - {outcome[:80]}` — ASCII-only because urllib encodes HTTP headers as latin-1) so phone lock screens show what changed, not "Claude done". Drops the `📋 task` body line when its similarity to the user's prompt is ≥ 0.7 (avoids the "the notification just echoes my prompt back" feel). Body is sent UTF-8 in the request data so emojis there are fine.
     - **Notification** (idle_prompt): Sends the `message` field from the hook input as-is.
     - **PermissionRequest**: Sends `tool_name` and description from `tool_input`.
   - On every successful send, appends one JSON line to `~/.claude/hooks/ntfy-sent.log` (append-only — see `--trim-log` below).

3. **Settings integration** — Merges hooks into `~/.claude/settings.json` under `hooks.Stop`, `hooks.Notification` (with `idle_prompt` matcher), `hooks.PermissionRequest`, and `hooks.UserPromptSubmit` (NTFY marker reminder, emitted as `hookSpecificOutput.additionalContext` JSON). Idempotent — updates existing entries or appends new ones, removes disabled events. Hook runs async with 30s timeout.

4. **CLAUDE.md update** — Appends instructions to `~/.claude/CLAUDE.md` telling Claude to include `<!-- NTFY: ... -->` summary markers in responses.

## Key Design Decisions

- Hook always exits 0 on errors to avoid interrupting Claude Code.
- Errors are logged to `~/.claude/hooks/ntfy-errors.log`.
- Sent notifications are logged (one JSON line each) to `~/.claude/hooks/ntfy-sent.log`. Append-only — trim with `bash setup-claude-ntfy.sh --trim-log [N]` (default keeps last 1000) or ask Claude to do it occasionally.
- Timestamps can be ISO strings or Unix epoch (ms or seconds).
- **Outcome-first title**: when an outcome can be derived (from a marker, edited file basenames, or Bash commands), the title is `Done: {project} - {outcome[:80]}` instead of the legacy `Claude done: {project} ({duration})` — the legacy title is kept only when no outcome is derivable.
  - Title is ASCII-only because urllib encodes HTTP headers as latin-1: common punctuation (em/en dashes, smart quotes, ellipsis) is mapped to ASCII equivalents, then anything still outside latin-1 (emojis, ✓, ✅) is stripped (`errors="ignore"`) and whitespace collapsed.
  - Body is sent UTF-8 in the request data so the same characters survive there. Duration moves to the body's tools line.
- **No-marker fallback synthesises outcome from tool usage**. Order of preference:
  1. `Touched N files: a.ts, b.ts, c.ts (+M more)` from `Edit`/`Write`/`NotebookEdit` `file_path` inputs.
  2. `Ran N commands (...)` from `Bash` tool uses.
  3. The last assistant text tail.
  Avoids the "notification just echoes my prompt" failure mode.
- **Task-line echo suppression**: if the marker's `task` is similar to the user's prompt (`difflib.SequenceMatcher` ratio ≥ 0.7), the `📋 task` body line is dropped — the body becomes outcome + tools only. In fallback mode the task IS the user prompt, so it's always dropped when an outcome is available.
- Notification titles include the project folder name (from `cwd` in hook input) to identify which Claude session sent the notification.
- Notification (idle_prompt) hook is disabled by default — it fires redundantly after Stop events. Enable with `--idle`.
- UserPromptSubmit reminder hook is enabled by default — injects an NTFY marker reminder via `hookSpecificOutput.additionalContext` JSON (more reliably ingested than plain echo) each turn to prevent Claude from forgetting in long sessions. Disable with `--no-remind`.
- The script is idempotent and safe to run multiple times.
- **Interactive install/re-install flow**: on a fresh install the script prints the four files it will write/modify and asks `Continue? [Y/n]`. On a re-run (detected via presence of `ntfy-config.env`, `ntfy-notify.sh`, an ntfy entry in `settings.json`, or the NTFY block in `CLAUDE.md`) it prompts `[U]pdate / [x] Uninstall / [c] Cancel` instead of silently overwriting. Prompts are skipped when `--yes`/`-y` is passed or when stdin is not a TTY (so test suites and piped installs still work).
- **`--uninstall` flag**: removes `ntfy-config.env`, `ntfy-notify.sh`, `ntfy-sent.log`, `ntfy-errors.log`; strips ntfy hook entries from `settings.json` (reuses the `is_ntfy_hook` sentinel logic so reminder entries are caught too); deletes the `# BEGIN NTFY HOOK` … `# END NTFY HOOK` block from `CLAUDE.md`; attempts to `rmdir` an empty `hooks/` dir. Non-ntfy hooks and unrelated settings are preserved.
- Topic validation rejects short (<10 chars), common/obvious, and low-entropy names with a blocklist + entropy check. Weak-but-long topics get an interactive warning prompt.
- Notification text is auto-capitalized: the first letter of both NTFY marker parts (task and outcome) and fallback user messages are uppercased before sending.

## Security — Sensitive Data Scrubbing

Notifications are sent to an external server, so two layers prevent secret leakage:

1. **CLAUDE.md instructions** — Claude is told never to include passwords, API keys, tokens, secrets, or credentials in `<!-- NTFY: ... -->` markers.

2. **Python `scrub_sensitive()` function** — Defence-in-depth regex filter applied to notification title and body before sending. Catches:
   - Platform-specific token formats (Stripe, GitHub, GitLab, ntfy, Google, AWS, Slack, JWTs, SSH keys)
   - Generic `key=value` / `key: value` patterns where the key name suggests a secret (password, token, api_key, secret, credential, connection_string, etc.)
   - Matched tokens are replaced with `[REDACTED]`; key=value patterns preserve the label (e.g. `password=[REDACTED]`)

## Testing

**Always run both test suites after making changes.** Add or update tests for any new or modified functionality.

```bash
bash test-setup-claude-ntfy.sh    # Integration tests (setup, hooks, Python logic, scrubbing)
bash test-topic-validation.sh     # Topic name validation tests
```

Tests run in a sandboxed `HOME` directory (`mktemp -d`) and never touch the real `~/.claude/` directory.

Manual testing against a real ntfy server:

```bash
# Stop event
echo '{"hook_event_name":"Stop","cwd":"/path/to/project","transcript_path":"/path/to/transcript.jsonl"}' | ~/.claude/hooks/ntfy-notify.sh

# Notification (idle) event
echo '{"hook_event_name":"Notification","message":"Claude is waiting","cwd":"/path/to/project","transcript_path":"/path/to/transcript.jsonl"}' | ~/.claude/hooks/ntfy-notify.sh

# PermissionRequest event
echo '{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"rm -rf node_modules"},"cwd":"/path/to/project","transcript_path":"/path/to/transcript.jsonl"}' | ~/.claude/hooks/ntfy-notify.sh
```

## Workflow

After making changes:
1. **Always run both test suites** — `bash test-setup-claude-ntfy.sh` and `bash test-topic-validation.sh`. All tests must pass.
2. **Update this CLAUDE.md** if the change affects architecture, design decisions, or developer workflow.
3. **Bump version** if the change is functional (see Versioning below).

## Versioning

The script uses semver (`MAJOR.MINOR.PATCH`):
- **PATCH** (1.0.x): Bug fixes, cosmetic tweaks, small behavioural improvements (e.g. capitalization, wording changes, minor format adjustments).
- **MINOR** (1.x.0): New features, new flags, new hook events, or significant behaviour changes.
- **MAJOR** (x.0.0): Breaking changes to config format, hook interface, or CLI arguments.

When making functional changes:
1. Bump `VERSION` near the top of `setup-claude-ntfy.sh`.
2. Add a one-liner to the `HISTORY` heredoc in `setup-claude-ntfy.sh`.

If changes are made shortly after the previous release (same session or same day), fold them into the current version candidate rather than creating a new version number.

## Dependencies

Runtime: `bash`, `python3`. External service: ntfy.sh (or compatible server).
