#!/usr/bin/env bash
set -euo pipefail

# setup-claude-ntfy.sh — Install Claude Code ntfy.sh notification hook
# Usage: bash ~/setup-claude-ntfy.sh --topic "my-topic" --token "tk_xxx" [--threshold 30] [--server "https://ntfy.sh"]

VERSION="1.4.0"

HISTORY="$(cat << 'HISTEOF'
1.4.0  2026-04-23  --uninstall flag + interactive install/re-install prompts
  - New --uninstall flag: removes config, hook script, logs, strips ntfy entries
    from ~/.claude/settings.json, and deletes the BEGIN/END block from
    ~/.claude/CLAUDE.md. Previously users had to clean up by hand.
  - Fresh install now shows a short "this script will do X / continue?" summary
    before writing anything
  - Re-running the installer on an existing install now prompts: update /
    uninstall / cancel, instead of silently overwriting
  - New --yes / -y flag skips all interactive prompts (needed for CI and tests)
  - Prompts are auto-skipped when stdin is not a TTY (piped installs, CI)
  - Fix: CLAUDE.md rstrip one-liner evaluated open(p,'w') (truncating) before
    open(p).read(), so re-running the installer against a CLAUDE.md with a
    pre-existing NTFY block would wipe the user's own content. Now the content
    is read first, then written back.
1.3.1  2026-04-19  Marker instructions ask for issue/bug ID + title when applicable
  - CLAUDE.md NTFY block gains a new rule: when work ties to a JIRA/GitHub/GitLab
    ticket, the task part should lead with the ID plus a short title from the
    ticket, so the phone-lock notification shows "which bug?" at a glance
    instead of just the technical diff summary
  - Added 6 new Good examples (JIRA, GH, #123, BUG-, PR review, multi-ticket,
    investigation-only) and one new Bad example (bare ID with no title)
1.3.0  2026-04-17  Fix reminder-hook duplication + harden marker regex
  - Reminder hooks now carry a `# claude-ntfy-reminder` sentinel comment so
    is_ntfy_hook() can find/replace/remove them — fixes re-run duplication and
    makes --no-remind actually remove the reminder entry
  - One-time migration on setup: any UserPromptSubmit hook whose command
    contains the v1.1 pattern `End response with: <!-- NTFY:` is removed so
    existing installs get cleaned up automatically
  - Marker-extraction regex rejects template/placeholder captures
    (`task | outcome`, `3-6 word task | concrete outcome`, etc.) so quoting the
    marker format in assistant text no longer poisons the notification
1.2.1  2026-04-15  Cleaner title sanitisation
  - Non-latin-1 chars in title (✓, ✅, emojis) are now STRIPPED rather than
    replaced with '?' — no more "Verified ? hook handles" lock-screen noise
  - Em/en dashes, smart quotes, and ellipsis in title mapped to ASCII equivalents
  - Whitespace collapsed after stripping so no double-spaces remain
1.2.0  2026-04-15  Less generic notifications + sent-log
  - Stop-event title now leads with the outcome (not "Claude done: project")
    Format: "Done: {project} - {outcome[:80]}" (ASCII-safe — urllib uses latin-1
    for HTTP header values, so non-ASCII characters in the title would crash)
  - Body drops the task line when it just echoes the user prompt (similarity >= 0.7)
  - Fallback (no NTFY marker) synthesises outcome from edited files / Bash commands
    instead of echoing the user prompt as the task
  - Append-only ~/.claude/hooks/ntfy-sent.log of every notification sent
  - New --trim-log [N] flag (default 1000) to trim the log on demand
  - UserPromptSubmit reminder switched to JSON additionalContext with anti-pattern
  - CLAUDE.md instruction strengthened with bad/good marker examples
  - Defensive latin-1 sanitiser on title (replaces stray emojis/unicode with '?')
1.1.0  2026-04-07  Smarter fallback + prompt reminder for NTFY markers
  - Fallback notification now extracts last assistant text as outcome summary
  - New UserPromptSubmit hook reminds Claude to include NTFY markers each turn
  - New --no-remind flag to disable the prompt reminder
  - Shorter CLAUDE.md instruction block (survives context compression better)
1.0.1  2026-02-20  Auto-capitalize notification text
  - First letter of task/outcome in NTFY markers is uppercased
  - Fallback (raw user message) text is also capitalized
  - CLAUDE.md instructions updated to request capitalized markers
1.0.0  2026-02-20  Initial versioned release
  - Compact notification format (tool + hostname on one line)
  - Added --version and --history flags
  - Topic validation (length, entropy, blocklist)
  - Sensitive data scrubbing (tokens, key=value patterns)
  - Three hook events: Stop, PermissionRequest, Notification
  - Idempotent installation with settings merge
HISTEOF
)"

# ── Help ────────────────────────────────────────────────────────────
usage() {
  cat << EOF
setup-claude-ntfy.sh — Install Claude Code ntfy.sh notification hook

Get push notifications on your phone when Claude Code finishes a task.

Usage:
  bash $0 --topic TOPIC --token TOKEN [options]

Required:
  --topic TOPIC       ntfy.sh topic name — must be unique and hard to guess
                      (min 10 chars, e.g. "yourname-claude-x7f9q2")
  --token TOKEN       ntfy.sh access token (e.g. "tk_xxx...")

Options:
  --threshold SECS    Minimum task duration to trigger a notification (default: 30)
  --server URL        ntfy-compatible server URL (default: https://ntfy.sh)
  --idle              Enable Notification hook (idle/waiting-for-input alerts, off by default)
  --no-permission     Disable PermissionRequest hook (tool permission alerts)
  --no-remind         Disable UserPromptSubmit reminder (NTFY marker reminder each turn)
  --trim-log [N]      Trim ~/.claude/hooks/ntfy-sent.log to last N lines (default 1000) and exit.
                      Does not require --topic/--token. Use this occasionally if the log gets large.
  --uninstall         Remove all installed files, hook entries in settings.json, and the
                      NTFY block in CLAUDE.md. Does not require --topic/--token.
  --yes, -y           Skip all interactive confirmation prompts (install/re-install/uninstall).
                      Prompts are also skipped automatically when stdin is not a TTY.
  --help              Show this help message
  --version           Show version number
  --history           Show full release history

Hook events (all respect --threshold):
  Stop                Always enabled. Fires when Claude finishes a task.
  Notification        Fires when Claude is idle/waiting for input (enable: --idle)
  PermissionRequest   Fires when Claude needs tool permission (disable: --no-permission)

What it installs:
  ~/.claude/hooks/ntfy-config.env   Notification settings (chmod 600)
  ~/.claude/hooks/ntfy-notify.sh    Hook script (shared by all hook events)
  ~/.claude/settings.json           Registers hooks (merged, not overwritten)
  ~/.claude/CLAUDE.md               Adds NTFY summary marker instructions

The script is idempotent — safe to run multiple times to update settings.

Examples:
  bash $0 --topic my-alerts --token tk_abc123
  bash $0 --topic my-alerts --token tk_abc123 --threshold 60
  bash $0 --topic my-alerts --token tk_abc123 --no-idle --no-permission
  bash $0 --topic my-alerts --token tk_abc123 --server https://ntfy.example.com
  bash $0 --uninstall
  bash $0 --uninstall --yes
EOF
}

# ── Parse arguments ──────────────────────────────────────────────────
TOPIC=""
TOKEN=""
THRESHOLD=30
SERVER="https://ntfy.sh"
NOTIFY_IDLE=false
NOTIFY_PERMISSION=true
NOTIFY_REMIND=true
TRIM_LOG=""   # if non-empty, run trim-log mode and exit (value is N, lines to keep)
UNINSTALL=false
ASSUME_YES=false

require_value() { if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)   usage; exit 0 ;;
    --version)   echo "$VERSION"; exit 0 ;;
    --history)   echo "setup-claude-ntfy.sh release history"; echo ""; echo "$HISTORY"; exit 0 ;;
    --topic)     require_value "$@"; TOPIC="$2";     shift 2 ;;
    --token)     require_value "$@"; TOKEN="$2";     shift 2 ;;
    --threshold) require_value "$@"; THRESHOLD="$2"; shift 2 ;;
    --server)    require_value "$@"; SERVER="$2";    shift 2 ;;
    --idle)          NOTIFY_IDLE=true;     shift ;;
    --no-idle)       NOTIFY_IDLE=false;    shift ;;
    --no-permission) NOTIFY_PERMISSION=false; shift ;;
    --no-remind)     NOTIFY_REMIND=false;     shift ;;
    --trim-log)
      # Optional numeric argument; default 1000
      if [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]]; then
        TRIM_LOG="$2"; shift 2
      else
        TRIM_LOG="1000"; shift
      fi
      ;;
    --uninstall)    UNINSTALL=true;   shift ;;
    --yes|-y)       ASSUME_YES=true;  shift ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Run '$0 --help' for usage." >&2
      exit 1
      ;;
  esac
done

# ── Shared paths (used by both install and uninstall) ──────────────
HOOKS_DIR="$HOME/.claude/hooks"
CLAUDE_DIR="$HOME/.claude"
CONFIG_FILE="$HOOKS_DIR/ntfy-config.env"
HOOK_SCRIPT="$HOOKS_DIR/ntfy-notify.sh"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
SENT_LOG="$HOOKS_DIR/ntfy-sent.log"
ERR_LOG="$HOOKS_DIR/ntfy-errors.log"
NTFY_BEGIN='# BEGIN NTFY HOOK'
NTFY_END='# END NTFY HOOK'

# Prompts are skipped when --yes/-y is set OR when stdin is not a TTY
# (piped installs, CI, test suites that don't pass --yes).
should_prompt() {
  [[ "$ASSUME_YES" != "true" && -t 0 ]]
}

# Detect an existing install by looking for any artifact we would have written.
is_installed() {
  [[ -f "$CONFIG_FILE" ]] && return 0
  [[ -f "$HOOK_SCRIPT" ]] && return 0
  if [[ -f "$SETTINGS_FILE" ]] && grep -qF "ntfy-notify.sh" "$SETTINGS_FILE"; then
    return 0
  fi
  if [[ -f "$CLAUDE_MD" ]] && grep -qF "$NTFY_BEGIN" "$CLAUDE_MD"; then
    return 0
  fi
  return 1
}

# ── Uninstall routine ──────────────────────────────────────────────
run_uninstall() {
  echo "This will remove the claude-ntfy installation:"
  echo "  • $CONFIG_FILE"
  echo "  • $HOOK_SCRIPT"
  echo "  • $SENT_LOG"
  echo "  • $ERR_LOG"
  echo "  • ntfy hook entries in $SETTINGS_FILE (other hooks preserved)"
  echo "  • NTFY block in $CLAUDE_MD (rest of the file preserved)"
  echo ""
  if should_prompt; then
    read -r -p "Continue? [y/N] " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
      echo "Aborted."
      exit 1
    fi
  fi

  local removed_any=false
  for f in "$CONFIG_FILE" "$HOOK_SCRIPT" "$SENT_LOG" "$ERR_LOG"; do
    if [[ -f "$f" ]]; then
      rm -f "$f" && echo "✓ Removed $f"
      removed_any=true
    fi
  done

  # Strip ntfy hook entries from settings.json (reuses is_ntfy_hook logic)
  if [[ -f "$SETTINGS_FILE" ]]; then
    python3 - "$SETTINGS_FILE" << 'PYEOF'
import json, os, sys

settings_file = sys.argv[1]
try:
    with open(settings_file, "r") as f:
        settings = json.load(f)
except (json.JSONDecodeError, OSError):
    sys.exit(0)

NTFY_REMINDER_SENTINEL = "claude-ntfy-reminder"
NTFY_V1_REMINDER_MARKER = "End response with: <!-- NTFY:"
NTFY_V12_REMINDER_MARKER = "Reminder for the notification hook"

def is_ntfy(entry):
    for h in entry.get("hooks", []):
        cmd = h.get("command", "")
        if cmd.endswith("ntfy-notify.sh"):
            return True
        if (NTFY_REMINDER_SENTINEL in cmd
            or NTFY_V1_REMINDER_MARKER in cmd
            or NTFY_V12_REMINDER_MARKER in cmd):
            return True
    return False

hooks = settings.get("hooks", {})
changed = False
for event in list(hooks.keys()):
    before = len(hooks[event])
    hooks[event] = [e for e in hooks[event] if not is_ntfy(e)]
    if len(hooks[event]) != before:
        changed = True
    if not hooks[event]:
        del hooks[event]

if not hooks and "hooks" in settings:
    del settings["hooks"]
    changed = True

if changed:
    with open(settings_file, "w") as f:
        json.dump(settings, f, indent=2)
        f.write("\n")
    print(f"✓ Stripped ntfy hook entries from {settings_file}")
PYEOF
    removed_any=true
  fi

  # Remove NTFY block from CLAUDE.md
  if [[ -f "$CLAUDE_MD" ]] && grep -qF "$NTFY_BEGIN" "$CLAUDE_MD"; then
    if grep -qF "$NTFY_END" "$CLAUDE_MD"; then
      sed "/$NTFY_BEGIN/,/$NTFY_END/d" "$CLAUDE_MD" > "$CLAUDE_MD.tmp" && mv "$CLAUDE_MD.tmp" "$CLAUDE_MD"
    else
      grep -vF "$NTFY_BEGIN" "$CLAUDE_MD" > "$CLAUDE_MD.tmp" && mv "$CLAUDE_MD.tmp" "$CLAUDE_MD"
    fi
    # Trim trailing blank lines left behind by the removal
    python3 -c "import sys;p=sys.argv[1];c=open(p).read();open(p,'w').write(c.rstrip()+'\n')" "$CLAUDE_MD"
    echo "✓ Removed NTFY block from $CLAUDE_MD"
    removed_any=true
  fi

  # Best-effort cleanup of empty hooks dir
  rmdir "$HOOKS_DIR" 2>/dev/null && echo "✓ Removed empty $HOOKS_DIR"

  if [[ "$removed_any" == "true" ]]; then
    echo ""
    echo "Uninstall complete."
  else
    echo "Nothing to remove — claude-ntfy is not installed."
  fi
}

# ── --uninstall mode (early exit, no --topic/--token required) ─────
if [[ "$UNINSTALL" == "true" ]]; then
  run_uninstall
  exit 0
fi

# ── --trim-log mode (early exit, no setup required) ────────────────
if [[ -n "$TRIM_LOG" ]]; then
  LOG_PATH="$HOME/.claude/hooks/ntfy-sent.log"
  if [[ ! -f "$LOG_PATH" ]]; then
    echo "No log file at $LOG_PATH — nothing to trim."
    exit 0
  fi
  BEFORE=$(wc -l < "$LOG_PATH" | tr -d ' ')
  TMP="${LOG_PATH}.trim.tmp"
  tail -n "$TRIM_LOG" "$LOG_PATH" > "$TMP" && mv "$TMP" "$LOG_PATH"
  AFTER=$(wc -l < "$LOG_PATH" | tr -d ' ')
  echo "✓ Trimmed $LOG_PATH: $BEFORE → $AFTER lines (kept last $TRIM_LOG)"
  exit 0
fi

if [[ -z "$TOPIC" ]]; then
  echo "Error: --topic is required" >&2
  exit 1
fi
if [[ -z "$TOKEN" ]]; then
  echo "Error: --token is required" >&2
  exit 1
fi

# ── Validate topic uniqueness / complexity ──────────────────────────
# Anyone who knows the topic name can subscribe and read notifications,
# so it must be hard to guess.
TOPIC_LEN=${#TOPIC}

# Reject topics shorter than 10 characters
if (( TOPIC_LEN < 10 )); then
  echo "Error: --topic is too short ($TOPIC_LEN chars). Use at least 10 characters to prevent others from guessing it." >&2
  exit 1
fi

# Reject common/obvious topic names
TOPIC_LOWER=$(echo "$TOPIC" | tr '[:upper:]' '[:lower:]')
WEAK_TOPICS="test testing notifications notify alerts claude claude-code claude-notify claude-notifications my-topic my-notifications topic mytopic"
for weak in $WEAK_TOPICS; do
  if [[ "$TOPIC_LOWER" == "$weak" ]]; then
    echo "Error: --topic '$TOPIC' is too common and easy to guess. Use a unique, personal topic name (e.g. 'yourname-claude-x7f9q2')." >&2
    exit 1
  fi
done

# Check that the topic contains at least one digit or mixed separators (some entropy).
# Weak-topic is a security concern — the default when we can't ask the user (non-TTY,
# no --yes) is to ABORT, not silently proceed. Only --yes or an interactive "y" answer
# allows a weak topic to pass through.
if ! [[ "$TOPIC" =~ [0-9] ]] && ! [[ "$TOPIC" =~ [-_].+[-_] ]]; then
  echo "Warning: Your topic '$TOPIC' contains no digits and looks simple." >&2
  echo "         Anyone who guesses it can read your notifications." >&2
  if [[ "$ASSUME_YES" == "true" ]]; then
    : # explicit opt-in — proceed
  elif [[ -t 0 ]]; then
    read -r -p "         Continue anyway? [y/N] " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
      echo "Aborted. Choose a harder-to-guess topic (e.g. add random characters)." >&2
      exit 1
    fi
  else
    echo "Aborted. Pass --yes to override, or choose a harder-to-guess topic." >&2
    exit 1
  fi
fi

# ── Install / re-install prompt ────────────────────────────────────
# Fresh install: show a short "here's what I'll do" summary.
# Existing install: ask the user whether to update, uninstall, or cancel.
if should_prompt; then
  if is_installed; then
    echo "claude-ntfy appears to be already installed in $CLAUDE_DIR."
    echo ""
    echo "What would you like to do?"
    echo "  [U]pdate     Re-run installer with new settings (default)"
    echo "  [x] Uninstall  Remove all files and hook entries"
    echo "  [c] Cancel     Do nothing"
    read -r -p "Choice [U/x/c]: " choice
    case "$choice" in
      x|X)         run_uninstall; exit 0 ;;
      c|C)         echo "Aborted."; exit 0 ;;
      u|U|"")      ;;  # proceed with update
      *)           echo "Unrecognised choice '$choice' — aborting." >&2; exit 1 ;;
    esac
  else
    echo "This installer will:"
    echo "  1. Write $CONFIG_FILE (chmod 600, holds your topic + token)"
    echo "  2. Write $HOOK_SCRIPT (the notification dispatcher)"
    echo "  3. Merge hook entries into $SETTINGS_FILE (preserves existing hooks)"
    echo "  4. Append NTFY marker instructions to $CLAUDE_MD"
    echo ""
    read -r -p "Continue? [Y/n] " confirm
    if [[ "$confirm" =~ ^[Nn]$ ]]; then
      echo "Aborted."
      exit 0
    fi
  fi
fi

mkdir -p "$HOOKS_DIR"

# ── 1. Write config env file ────────────────────────────────────────
# Use printf %q to safely quote values — prevents code execution when sourced
printf 'NTFY_TOPIC=%q\n' "$TOPIC" > "$CONFIG_FILE"
printf 'NTFY_TOKEN=%q\n' "$TOKEN" >> "$CONFIG_FILE"
printf 'NTFY_THRESHOLD=%q\n' "$THRESHOLD" >> "$CONFIG_FILE"
printf 'NTFY_SERVER=%q\n' "$SERVER" >> "$CONFIG_FILE"
chmod 600 "$CONFIG_FILE"
echo "✓ Wrote $CONFIG_FILE"

# ── 2. Write hook script ────────────────────────────────────────────
cat > "$HOOK_SCRIPT" << 'HOOKEOF'
#!/usr/bin/env bash
# ntfy-notify.sh — Claude Code notification hook (Stop, Notification, PermissionRequest)
# Receives JSON on stdin with transcript_path + event info, parses it, sends ntfy notification

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/ntfy-config.env"
LOG_FILE="$SCRIPT_DIR/ntfy-errors.log"

log_error() {
  echo "$(date '+%Y-%m-%dT%H:%M:%S%z') $*" >> "$LOG_FILE"
}

if [[ ! -f "$CONFIG_FILE" ]]; then
  log_error "Config file not found: $CONFIG_FILE"
  exit 0
fi
source "$CONFIG_FILE"

# Read stdin (JSON from Claude Code hook)
INPUT=$(cat)

# Extract transcript_path from the hook input
TRANSCRIPT_PATH=$(echo "$INPUT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('transcript_path',''))" 2>/dev/null)

if [[ -z "$TRANSCRIPT_PATH" || ! -f "$TRANSCRIPT_PATH" ]]; then
  log_error "No valid transcript_path in input: $INPUT"
  exit 0
fi

# Parse transcript and decide whether to notify
python3 - "$TRANSCRIPT_PATH" "$NTFY_TOPIC" "$NTFY_TOKEN" "$NTFY_THRESHOLD" "$NTFY_SERVER" "$INPUT" << 'PYEOF'
import sys
import json
import socket
import os
import re
import difflib
import urllib.request
from datetime import datetime, timezone

transcript_path = sys.argv[1]
topic = sys.argv[2]
token = sys.argv[3]
threshold = int(sys.argv[4])
server = sys.argv[5]
hook_input = json.loads(sys.argv[6]) if len(sys.argv) > 6 else {}
hook_event = hook_input.get("hook_event_name", "Stop")
log_file = os.path.join(os.path.dirname(os.path.abspath(sys.argv[0])) if sys.argv[0] != '' else '.', '')
log_file = os.path.expanduser("~/.claude/hooks/ntfy-errors.log")

def log_error(msg):
    with open(log_file, "a") as f:
        f.write(f"{datetime.now().isoformat()} {msg}\n")

def scrub_sensitive(text):
    """Remove likely secrets/credentials from notification text."""
    # Token patterns — entire match replaced with [REDACTED]
    token_patterns = [
        r'\b(sk[_-]live[_-][\w-]{8,})',                          # Stripe live keys
        r'\b(sk[_-]test[_-][\w-]{8,})',                          # Stripe test keys
        r'\b(ghp_[a-zA-Z0-9]{36,})',                             # GitHub PATs
        r'\b(github_pat_[a-zA-Z0-9_]{20,})',                     # GitHub fine-grained PATs
        r'\b(gho_[a-zA-Z0-9]{36,})',                             # GitHub OAuth tokens
        r'\b(glpat-[a-zA-Z0-9_-]{20,})',                         # GitLab PATs
        r'\b(tk_[a-zA-Z0-9]{8,})',                               # ntfy tokens
        r'\b(AIza[a-zA-Z0-9_-]{30,})',                           # Google API keys
        r'\b(ya29\.[a-zA-Z0-9_-]{50,})',                         # Google OAuth tokens
        r'\b(AKIA[A-Z0-9]{16})',                                 # AWS access key IDs
        r'\b(xox[bpsar]-[a-zA-Z0-9-]{10,})',                    # Slack tokens
        r'(ssh-(?:rsa|ed25519|ecdsa)\s+[A-Za-z0-9+/=]{20,})',   # SSH public keys
        r'\b(eyJ[a-zA-Z0-9_-]{20,}\.eyJ[a-zA-Z0-9_-]{20,})',   # JWTs
    ]
    for pat in token_patterns:
        text = re.sub(pat, '[REDACTED]', text, flags=re.IGNORECASE)
    # Key=value patterns — keep the label, redact only the value
    text = re.sub(
        r'(?i)((?:password|passwd|pwd|secret|token|api[_-]?key|apikey|auth|credential|private[_-]?key|access[_-]?key|secret[_-]?key|conn(?:ection)?[_-]?string)\s*[=:]\s*)\S+',
        r'\1[REDACTED]',
        text
    )
    return text

def is_template_marker(capture):
    """Return True if the NTFY marker capture looks like a quoted example/template
    rather than a real marker emitted by Claude. Stops assistant text that
    quotes the marker format (e.g. "`<!-- NTFY: task | outcome -->`") from
    poisoning the notification when the real marker is missing.

    Guards against:
      - `task | outcome` literal placeholders
      - `3-6 word task | concrete outcome ...` (the reminder hook's template)
      - Either half being empty / only the word "task" or "outcome"
    """
    if not capture or "|" not in capture:
        return True
    tp, op = capture.split("|", 1)
    tp_n = re.sub(r'\s+', ' ', tp.strip().lower())
    op_n = re.sub(r'\s+', ' ', op.strip().lower())
    if not tp_n or not op_n:
        return True
    placeholder_halves = {
        "task", "outcome", "the task", "the outcome",
        "3-6 word task", "3 6 word task", "word task",
        "concrete outcome",
    }
    if tp_n in placeholder_halves or op_n in placeholder_halves:
        return True
    # Reminder hook's exact template phrase
    if "concrete outcome" in op_n and "files changed" in op_n:
        return True
    return False

try:
    # Read JSONL transcript
    entries = []
    with open(transcript_path, "r") as f:
        for line in f:
            line = line.strip()
            if line:
                try:
                    entries.append(json.loads(line))
                except json.JSONDecodeError:
                    continue

    if not entries:
        sys.exit(0)

    # Find last external user message and count tools from that point
    last_user_msg = None
    last_user_msg_ts = None
    last_user_idx = -1

    for i, entry in enumerate(entries):
        if (entry.get("type") == "user"
            and entry.get("userType") == "external"):
            # Extract text content
            message = entry.get("message", {})
            content = message.get("content", "")
            if isinstance(content, list):
                # content blocks — find text
                texts = [b.get("text", "") for b in content if isinstance(b, dict) and b.get("type") == "text"]
                text = " ".join(texts).strip()
            elif isinstance(content, str):
                text = content.strip()
            else:
                text = ""

            if text:
                last_user_msg = text
                last_user_msg_ts = entry.get("timestamp")
                last_user_idx = i

    if last_user_msg is None or last_user_msg_ts is None:
        sys.exit(0)

    # Parse timestamp
    try:
        if isinstance(last_user_msg_ts, str):
            ts = datetime.fromisoformat(last_user_msg_ts.replace("Z", "+00:00"))
            if ts.tzinfo is None:
                ts = ts.replace(tzinfo=timezone.utc)
        elif isinstance(last_user_msg_ts, (int, float)):
            ts = datetime.fromtimestamp(last_user_msg_ts / 1000 if last_user_msg_ts > 1e12 else last_user_msg_ts, tz=timezone.utc)
        else:
            sys.exit(0)
    except Exception:
        sys.exit(0)

    now = datetime.now(timezone.utc)
    duration_secs = (now - ts).total_seconds()

    if duration_secs < threshold:
        sys.exit(0)

    # Count tool usage, find NTFY summary, track last assistant text,
    # and collect concrete artifacts (edited file basenames, first Bash cmd)
    # so the no-marker fallback can synthesise a real outcome instead of
    # echoing the user's prompt back.
    tool_counts = {}
    ntfy_summary = None
    last_assistant_text = ""
    edited_basenames = []   # ordered, deduped basenames of files Edit/Write/NotebookEdit touched
    first_bash_desc = ""    # short description / command of the first Bash call
    for entry in entries[last_user_idx + 1:]:
        if entry.get("type") == "assistant":
            message = entry.get("message", {})
            content = message.get("content", [])
            if isinstance(content, list):
                for block in content:
                    if isinstance(block, dict):
                        if block.get("type") == "tool_use":
                            tool_name = block.get("name", "unknown")
                            tool_counts[tool_name] = tool_counts.get(tool_name, 0) + 1
                            tool_input = block.get("input", {}) or {}
                            if tool_name in ("Edit", "Write", "NotebookEdit"):
                                path = (tool_input.get("file_path")
                                        or tool_input.get("notebook_path")
                                        or "")
                                if path:
                                    base = os.path.basename(path)
                                    if base and base not in edited_basenames:
                                        edited_basenames.append(base)
                            elif tool_name == "Bash" and not first_bash_desc:
                                desc = (tool_input.get("description")
                                        or tool_input.get("command", ""))
                                if desc:
                                    first_bash_desc = str(desc).splitlines()[0][:80]
                        elif block.get("type") == "text":
                            text = block.get("text", "").strip()
                            # Look for all <!-- NTFY: ... --> markers and pick
                            # the last non-template one. Template/placeholder
                            # captures (e.g. from assistant text quoting the
                            # marker format as an example) must be rejected or
                            # they poison the notification when the real marker
                            # is missing.
                            for _m in re.finditer(r'<!--\s*NTFY:\s*(.+?)\s*-->', text):
                                cand = _m.group(1).strip()
                                if is_template_marker(cand):
                                    continue
                                ntfy_summary = cand
                            # Track last substantial text for fallback
                            # Strip the NTFY marker itself from consideration
                            clean = re.sub(r'<!--\s*NTFY:.*?-->', '', text).strip()
                            if clean and len(clean) > 20:
                                last_assistant_text = clean

    # Format duration
    mins = int(duration_secs) // 60
    secs = int(duration_secs) % 60
    if mins > 0:
        duration_str = f"{mins}m {secs:02d}s"
    else:
        duration_str = f"{secs}s"

    hostname = socket.gethostname()

    # Derive project name from cwd (folder basename), fallback to hostname
    cwd = hook_input.get("cwd", "")
    project_name = os.path.basename(cwd) if cwd else hostname

    # Branch on hook event type
    if hook_event == "Notification":
        message = hook_input.get("message", "Claude is waiting for your input")
        title = f"Claude waiting: {project_name} ({duration_str})"
        body = f"⏳ {message} · 💻 {hostname}"
        tags = "robot,hourglass"

    elif hook_event == "PermissionRequest":
        perm_tool_name = hook_input.get("tool_name", "unknown")
        perm_tool_input = hook_input.get("tool_input", {})
        desc = perm_tool_input.get("description", perm_tool_input.get("command", ""))
        title = f"Claude needs permission: {project_name} ({duration_str})"
        body = f"🔐 {perm_tool_name}"
        if desc:
            body += f"\n📝 {scrub_sensitive(str(desc)[:300])} · 💻 {hostname}"
        else:
            body += f" · 💻 {hostname}"
        tags = "robot,lock"

    else:
        # Stop event (default) — full tool counting and NTFY marker logic
        # Format tool summary
        tool_labels = {
            "Edit": "edits",
            "Write": "writes",
            "Bash": "commands",
            "Read": "reads",
            "Grep": "searches",
            "Glob": "globs",
            "Task": "tasks",
            "WebFetch": "fetches",
            "WebSearch": "web searches",
        }
        tool_parts = []
        for tool, label in tool_labels.items():
            count = tool_counts.get(tool, 0)
            if count > 0:
                tool_parts.append(f"{count} {label}")
        for tool, count in tool_counts.items():
            if tool not in tool_labels and count > 0:
                tool_parts.append(f"{count} {tool}")
        tool_summary = " · ".join(tool_parts) if tool_parts else "no tool usage"

        def _norm(s):
            return re.sub(r'\s+', ' ', s.lower().strip())[:200]

        def _capfirst(s):
            return s[0].upper() + s[1:] if s else s

        # ── Determine task_part (may be dropped if redundant) and outcome_part ──
        task_part = ""
        outcome_part = ""
        had_marker = False
        used_fallback = False

        if ntfy_summary and "|" in ntfy_summary:
            had_marker = True
            tp, op = ntfy_summary.split("|", 1)
            task_part = _capfirst(tp.strip())
            outcome_part = _capfirst(op.strip())
        else:
            used_fallback = True
            # Task: capitalised, truncated user prompt (kept for body context if not redundant)
            t = last_user_msg[:200].replace("\n", " ").strip()
            task_part = _capfirst(t) + ("..." if len(last_user_msg) > 200 else "")

            # Outcome: prefer concrete artifacts from tool usage over assistant prose
            if edited_basenames:
                shown = edited_basenames[:3]
                more = len(edited_basenames) - len(shown)
                files_str = ", ".join(shown) + (f" (+{more} more)" if more > 0 else "")
                noun = "file" if len(edited_basenames) == 1 else "files"
                outcome_part = f"Touched {len(edited_basenames)} {noun}: {files_str}"
            elif tool_counts.get("Bash", 0) > 0:
                n = tool_counts["Bash"]
                noun = "command" if n == 1 else "commands"
                if first_bash_desc:
                    outcome_part = f"Ran {n} {noun} ({first_bash_desc})"
                else:
                    outcome_part = f"Ran {n} {noun}"
            elif last_assistant_text:
                # Last-assistant-text tail with sentence-boundary hint
                outcome = last_assistant_text[-300:].replace("\n", " ").strip()
                for sep in ['. ', '! ', '— ', '; ']:
                    idx = outcome.rfind(sep)
                    if 0 < idx < len(outcome) - 20:
                        outcome = outcome[idx + len(sep):]
                        break
                if len(outcome) > 200:
                    outcome = outcome[:200] + "..."
                outcome_part = _capfirst(outcome)

        # ── Build title: outcome-first (lock-screen value) ──
        # NOTE: HTTP header values are encoded as latin-1 by urllib, so the title
        # must avoid characters outside U+0000–U+00FF (e.g. ✓ U+2713, — U+2014, ✅
        # U+2705 all fail). Body is sent UTF-8 in the request data, so emojis are
        # safe there. We use ASCII-friendly separators in the title and run a
        # defensive sanitiser before sending (see latin1_safe below).
        if outcome_part:
            # Truncate at a word boundary near 80 chars for the title
            title_outcome = outcome_part[:80]
            if len(outcome_part) > 80:
                cut = title_outcome.rfind(" ")
                if cut > 40:
                    title_outcome = title_outcome[:cut]
                title_outcome = title_outcome.rstrip(" ,.;:") + "..."
            title = f"Done: {project_name} - {title_outcome}"
        else:
            # Nothing useful to lead with — preserve old format
            title = f"Claude done: {project_name} ({duration_str})"

        # ── Build body: drop task line when it just echoes the user's prompt ──
        body_lines = []

        # Task echo suppression — only when we actually have an outcome to carry the body
        drop_task = False
        if task_part and outcome_part and last_user_msg:
            ratio = difflib.SequenceMatcher(
                None, _norm(task_part), _norm(last_user_msg)
            ).ratio()
            if ratio >= 0.7:
                drop_task = True

        if task_part and not drop_task:
            body_lines.append(f"📋 {task_part}")
        if outcome_part:
            body_lines.append(f"✅ {outcome_part}")
        body_lines.append(f"🔧 {tool_summary} · ⏱ {duration_str} · 💻 {hostname}")
        body = "\n".join(body_lines)
        tags = "robot,white_check_mark"

    # Scrub sensitive data before sending
    body = scrub_sensitive(body)
    title = scrub_sensitive(title)

    # urllib encodes header values as latin-1 (U+0000–U+00FF). Anything outside
    # that range raises UnicodeEncodeError and the whole hook fails. The title
    # goes in a header, so first map common punctuation (em/en dashes, smart
    # quotes, ellipsis) to ASCII equivalents, then strip anything still outside
    # latin-1 (e.g. ✓, ✅, emojis) rather than leaving '?' placeholders that
    # look ugly on a phone lock screen. Collapse any whitespace the strip
    # leaves behind. Body is sent as UTF-8 request data, so it's unaffected.
    _title_punct_map = {
        "\u2013": "-", "\u2014": "-",         # en/em dash
        "\u2018": "'", "\u2019": "'",         # smart single quotes
        "\u201c": '"', "\u201d": '"',         # smart double quotes
        "\u2026": "...",                      # ellipsis
    }
    for _src, _dst in _title_punct_map.items():
        title = title.replace(_src, _dst)
    title = title.encode("latin-1", errors="ignore").decode("latin-1")
    title = re.sub(r"\s+", " ", title).strip()

    # Send via urllib (keeps token in-process, not visible in ps/proc)
    req = urllib.request.Request(
        f"{server}/{topic}",
        data=body.encode("utf-8"),
        headers={
            "Authorization": f"Bearer {token}",
            "Title": title,
            "Tags": tags,
        },
        method="POST",
    )
    urllib.request.urlopen(req, timeout=15)

    # Append-only sent-log for later auditability. Best-effort — never fail the hook.
    # Trim with `bash setup-claude-ntfy.sh --trim-log [N]` when it grows large.
    try:
        sent_log = os.path.expanduser("~/.claude/hooks/ntfy-sent.log")
        record = {
            "ts": datetime.now(timezone.utc).isoformat(),
            "event": hook_event,
            "project": project_name,
            "duration_s": int(duration_secs),
            "title": title,
            "body": body,
        }
        if hook_event == "Stop":
            record["had_marker"] = bool(had_marker)
            record["used_fallback"] = bool(used_fallback)
        with open(sent_log, "a") as lf:
            lf.write(json.dumps(record, ensure_ascii=False) + "\n")
    except Exception as _e:
        log_error(f"sent-log append failed: {_e}")

except Exception as e:
    log_error(f"Hook error: {e}")
    sys.exit(0)
PYEOF
HOOKEOF
chmod +x "$HOOK_SCRIPT"
echo "✓ Wrote $HOOK_SCRIPT"

# ── 3. Merge hooks into settings.json ───────────────────────────────
python3 - "$SETTINGS_FILE" "$HOOK_SCRIPT" "$NOTIFY_IDLE" "$NOTIFY_PERMISSION" "$NOTIFY_REMIND" << 'PYEOF'
import json
import os
import sys

settings_file = sys.argv[1]
hook_command = sys.argv[2]
notify_idle = sys.argv[3] == "true"
notify_permission = sys.argv[4] == "true"
notify_remind = sys.argv[5] == "true"

# Load existing settings
settings = {}
if os.path.exists(settings_file):
    with open(settings_file, "r") as f:
        raw = f.read()
    try:
        settings = json.loads(raw)
    except json.JSONDecodeError:
        backup = settings_file + ".bak"
        with open(backup, "w") as f:
            f.write(raw)
        print(f"⚠ settings.json was malformed — backed up to {backup}", file=sys.stderr)
        settings = {}

if "hooks" not in settings:
    settings["hooks"] = {}

# Identifiers used to find ntfy-owned hook entries across re-runs and version
# upgrades. Without these, re-running setup would duplicate entries that don't
# end with `ntfy-notify.sh` (like the UserPromptSubmit reminder hook).
NTFY_REMINDER_SENTINEL = "claude-ntfy-reminder"     # embedded in current (v1.3+) reminder command
NTFY_V1_REMINDER_MARKER = "End response with: <!-- NTFY:"  # v1.1 old echo reminder
NTFY_V12_REMINDER_MARKER = "Reminder for the notification hook"  # v1.2 printf reminder (no sentinel)

def _looks_like_ntfy_reminder_cmd(cmd):
    return (
        NTFY_REMINDER_SENTINEL in cmd
        or NTFY_V1_REMINDER_MARKER in cmd
        or NTFY_V12_REMINDER_MARKER in cmd
    )

def is_ntfy_hook(entry):
    """Check if a hook entry belongs to ntfy-notify.sh (or is a legacy/current ntfy reminder)."""
    for h in entry.get("hooks", []):
        cmd = h.get("command", "")
        if cmd.endswith("ntfy-notify.sh"):
            return True
        if _looks_like_ntfy_reminder_cmd(cmd):
            return True
    return False

def is_ntfy_reminder_entry(entry):
    """Stricter check — only UserPromptSubmit reminder entries (v1.1/v1.2/v1.3)."""
    for h in entry.get("hooks", []):
        if _looks_like_ntfy_reminder_cmd(h.get("command", "")):
            return True
    return False

def upsert_hook(event_name, hook_entry, enabled):
    """Add/update or remove an ntfy hook entry for the given event."""
    if event_name not in settings["hooks"]:
        settings["hooks"][event_name] = []
    event_hooks = settings["hooks"][event_name]

    # Find existing ntfy entry index
    existing_idx = None
    for i, entry in enumerate(event_hooks):
        if is_ntfy_hook(entry):
            existing_idx = i
            break

    if enabled:
        if existing_idx is not None:
            event_hooks[existing_idx] = hook_entry
        else:
            event_hooks.append(hook_entry)
    else:
        if existing_idx is not None:
            event_hooks.pop(existing_idx)
        # Clean up empty event list
        if not event_hooks:
            del settings["hooks"][event_name]

# Base hook config (shared by all events)
base_hook = {
    "type": "command",
    "command": hook_command,
    "timeout": 30,
    "async": True
}

# Stop — always enabled, no matcher
upsert_hook("Stop", {"hooks": [base_hook]}, True)

# Notification — idle_prompt matcher
upsert_hook("Notification", {
    "matcher": "idle_prompt",
    "hooks": [base_hook]
}, notify_idle)

# PermissionRequest — no matcher (fires for all tools)
upsert_hook("PermissionRequest", {"hooks": [base_hook]}, notify_permission)

# UserPromptSubmit — reminder to include NTFY marker (prevents forgetting in long sessions).
# Uses Claude Code's hookSpecificOutput.additionalContext channel: stronger than a plain echo
# because Claude reliably ingests it as context for the upcoming response.
import shlex as _shlex
_remind_payload = {
    "hookSpecificOutput": {
        "hookEventName": "UserPromptSubmit",
        "additionalContext": (
            "Reminder for the notification hook: end your response with a marker like "
            "<!-- NTFY: 3-6 word task | concrete outcome (files changed, counts, command names) -->. "
            "The outcome MUST describe what you actually did (e.g. file paths, function names, test counts) "
            "— do NOT restate the user's request or write 'as requested' / 'done'."
        ),
    }
}
remind_hook = {
    "type": "command",
    # Trailing `# claude-ntfy-reminder` is a shell comment (ignored by the
    # shell) that lets is_ntfy_reminder_entry() identify this entry on re-run
    # so it can be replaced rather than duplicated. Without this sentinel,
    # upsert would fail to find the old entry (command doesn't end in
    # ntfy-notify.sh) and each re-run would append a new copy.
    "command": "printf '%s' " + _shlex.quote(json.dumps(_remind_payload)) + " # " + NTFY_REMINDER_SENTINEL,
    "timeout": 5
}

# UserPromptSubmit — remove ALL existing ntfy reminder entries (handles v1.1
# echo duplication + v1.2 re-run duplication) then add current one if enabled.
ups_list = settings["hooks"].setdefault("UserPromptSubmit", [])
settings["hooks"]["UserPromptSubmit"] = [
    e for e in ups_list if not is_ntfy_reminder_entry(e)
]
if notify_remind:
    settings["hooks"]["UserPromptSubmit"].append({"hooks": [remind_hook]})
if not settings["hooks"]["UserPromptSubmit"]:
    del settings["hooks"]["UserPromptSubmit"]

with open(settings_file, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")

print("✓ Updated", settings_file)
PYEOF

# ── 4. Add NTFY instruction to CLAUDE.md ────────────────────────────
CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
NTFY_BEGIN='# BEGIN NTFY HOOK'
NTFY_END='# END NTFY HOOK'
NTFY_BLOCK="$NTFY_BEGIN
REQUIRED — Every response MUST end with this exact format (parsed by notification hook, never shown to user):

<!-- NTFY: task | outcome -->

Rules (these directly determine what shows up on the user's phone lock screen):
- task: a short 3–6 word LABEL of the work. Not a sentence. Not a restatement of the user's request.
- outcome: what you ACTUALLY DID — concrete files, function names, counts, command names, commit hashes. NOT a restatement of the request, NOT 'as requested', NOT 'done'.
- If the work ties to a specific issue/bug/ticket/PR (e.g. JIRA-1234, #567, GH-42, BUG-99), LEAD the task with that ID followed by a short title taken from the ticket (not invented), and keep the outcome a brief summary of what was done. The ID+title gives the user the \"which bug?\" context at a glance; the outcome says \"what changed\". Don't put just the bare ID in task — always include the ticket's title so the user doesn't have to open the ticket to know context.
- The outcome leads the notification title, so make it specific enough that the user knows what changed without opening their phone.

Bad:  <!-- NTFY: refresh the contributor cache | refreshing the contributor cache as requested -->
Bad:  <!-- NTFY: fix the bug | Fixed the bug -->
Bad:  <!-- NTFY: fix JIRA-1234 | Updated CheckoutService.java and added tests -->   (task has the ID but no title — user still has to open the ticket to know what it's about)
Good: <!-- NTFY: refresh contributor cache | Ran update-contributors.sh, added 4 entries to .contributors.json, committed as a1b2c3d -->
Good: <!-- NTFY: fix failing auth tests | Fixed 3 tests in auth/validate.ts — added null check in validateToken(), updated test fixtures to cover edge case -->
Good: <!-- NTFY: add dark mode toggle | Added toggle component to settings page with localStorage persistence, updated theme context provider, all 12 tests pass -->
Good: <!-- NTFY: JIRA-1234 checkout NPE on empty cart | Added null guard in CheckoutService.calculateTotal(), added regression test, 3 tests pass -->
Good: <!-- NTFY: GH-456 login redirect loop | Root cause was stale CSRF cookie — cleared on 401 in authInterceptor.ts, added cookie-clear test -->
Good: <!-- NTFY: #812 slow dashboard queries | Added covering index on events(user_id, created_at), p95 load dropped from 4.1s to 320ms in staging -->
Good: <!-- NTFY: PR #123 review comments | Addressed 5 review comments on auth/session.ts — renamed cache key, inlined helper, added 2 edge-case tests -->
Good: <!-- NTFY: BUG-99 pagination off-by-one | Fixed off-by-one in PaginatedList.slice(), added boundary test for page 0 and last page -->
Good: <!-- NTFY: #42 + #58 duplicate-email signup | Deduped signup guard in UserService.create(), covered both issues with single integration test -->   (multiple tickets — list them compactly)
Good: <!-- NTFY: investigate JIRA-1234 timeout | Reproduced hang, found deadlock in OrderService.lock(), documented in ticket comment, no code change yet -->   (investigation-only is fine — outcome makes it clear nothing shipped)

SECURITY: Never include passwords, API keys, tokens, secrets, or credentials in the NTFY line.
$NTFY_END"

if [[ -f "$CLAUDE_MD" ]]; then
  if grep -qF "$NTFY_BEGIN" "$CLAUDE_MD"; then
    # Remove old block — check both markers to avoid deleting to EOF on mismatch
    if grep -qF "$NTFY_END" "$CLAUDE_MD"; then
      sed "/$NTFY_BEGIN/,/$NTFY_END/d" "$CLAUDE_MD" > "$CLAUDE_MD.tmp" && mv "$CLAUDE_MD.tmp" "$CLAUDE_MD"
    else
      # Only BEGIN found (no END) — remove just that line to be safe
      grep -vF "$NTFY_BEGIN" "$CLAUDE_MD" > "$CLAUDE_MD.tmp" && mv "$CLAUDE_MD.tmp" "$CLAUDE_MD"
    fi
    # Trim trailing blank lines to prevent accumulation on repeated runs
    python3 -c "import sys;p=sys.argv[1];c=open(p).read();open(p,'w').write(c.rstrip()+'\n')" "$CLAUDE_MD"
    printf '\n%s\n' "$NTFY_BLOCK" >> "$CLAUDE_MD"
    echo "✓ Updated NTFY instruction in $CLAUDE_MD"
  else
    printf '\n%s\n' "$NTFY_BLOCK" >> "$CLAUDE_MD"
    echo "✓ Appended NTFY instruction to $CLAUDE_MD"
  fi
else
  printf '%s\n' "$NTFY_BLOCK" > "$CLAUDE_MD"
  echo "✓ Created $CLAUDE_MD"
fi

echo ""
echo "Done! Hooks installed. Configuration:"
echo "  Topic:     $TOPIC"
echo "  Server:    $SERVER"
echo "  Threshold: ${THRESHOLD}s"
echo "  Token:     ${TOKEN:0:8}..."

# Build events list
EVENTS="Stop"
if [[ "$NOTIFY_IDLE" == "true" ]]; then
  EVENTS="$EVENTS, Notification (idle)"
fi
if [[ "$NOTIFY_PERMISSION" == "true" ]]; then
  EVENTS="$EVENTS, PermissionRequest"
fi
if [[ "$NOTIFY_REMIND" == "true" ]]; then
  EVENTS="$EVENTS, UserPromptSubmit (reminder)"
fi
echo "  Events:    $EVENTS"

echo ""
echo "To test:"
echo "  Stop:       echo '{\"hook_event_name\":\"Stop\",\"transcript_path\":\"/path/to/transcript.jsonl\"}' | $HOOK_SCRIPT"
echo "  Idle:       echo '{\"hook_event_name\":\"Notification\",\"message\":\"Claude is waiting\",\"transcript_path\":\"/path/to/transcript.jsonl\"}' | $HOOK_SCRIPT"
echo "  Permission: echo '{\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls\"},\"transcript_path\":\"/path/to/transcript.jsonl\"}' | $HOOK_SCRIPT"
