#!/usr/bin/env bash
set -euo pipefail

# test-setup-claude-ntfy.sh — Tests for setup-claude-ntfy.sh
# Usage: bash test-setup-claude-ntfy.sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SETUP_SCRIPT="$SCRIPT_DIR/setup-claude-ntfy.sh"

# ── Test framework ──────────────────────────────────────────────────
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0
FAILURES=""

pass() {
  TESTS_RUN=$((TESTS_RUN + 1))
  TESTS_PASSED=$((TESTS_PASSED + 1))
  printf "  ✓ %s\n" "$1"
}

fail() {
  TESTS_RUN=$((TESTS_RUN + 1))
  TESTS_FAILED=$((TESTS_FAILED + 1))
  printf "  ✗ %s\n" "$1"
  FAILURES="${FAILURES}\n  - $1: $2"
}

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$desc"
  else
    fail "$desc" "expected='$expected' actual='$actual'"
  fi
}

assert_contains() {
  local desc="$1" haystack="$2" needle="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$desc"
  else
    fail "$desc" "output does not contain '$needle'"
  fi
}

assert_not_contains() {
  local desc="$1" haystack="$2" needle="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$desc"
  else
    fail "$desc" "output should not contain '$needle'"
  fi
}

assert_file_exists() {
  local desc="$1" path="$2"
  if [[ -f "$path" ]]; then
    pass "$desc"
  else
    fail "$desc" "file does not exist: $path"
  fi
}

assert_file_not_exists() {
  local desc="$1" path="$2"
  if [[ ! -f "$path" ]]; then
    pass "$desc"
  else
    fail "$desc" "file should not exist: $path"
  fi
}

assert_file_mode() {
  local desc="$1" path="$2" expected_mode="$3"
  local actual_mode
  actual_mode=$(stat -c '%a' "$path" 2>/dev/null || stat -f '%Lp' "$path" 2>/dev/null)
  if [[ "$actual_mode" == "$expected_mode" ]]; then
    pass "$desc"
  else
    fail "$desc" "expected mode $expected_mode, got $actual_mode"
  fi
}

assert_exit_code() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$desc"
  else
    fail "$desc" "expected exit code $expected, got $actual"
  fi
}

section() {
  printf "\n── %s ──\n" "$1"
}

# ── Sandbox setup ───────────────────────────────────────────────────
SANDBOX=$(mktemp -d)
FAKE_HOME="$SANDBOX/fakehome"
mkdir -p "$FAKE_HOME"

cleanup() {
  rm -rf "$SANDBOX"
}
trap cleanup EXIT

# Run setup script with HOME redirected to sandbox.
# --yes suppresses the install/re-install/uninstall prompts so tests don't hang
# when run from an interactive terminal. Stdin is also redirected from
# /dev/null as a belt-and-braces guard.
run_setup() {
  HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --yes "$@" </dev/null 2>&1
}

# ════════════════════════════════════════════════════════════════════
# PART 1: ARGUMENT PARSING
# ════════════════════════════════════════════════════════════════════
section "Argument parsing"

# --help
output=$(run_setup --help || true)
assert_contains "--help shows usage" "$output" "Usage:"
assert_contains "--help shows topic" "$output" "--topic"

# Missing --topic
output=$(run_setup --token tk_test123 2>&1 || true)
assert_contains "missing --topic errors" "$output" "--topic is required"

# Missing --token
output=$(run_setup --topic my-topic 2>&1 || true)
assert_contains "missing --token errors" "$output" "--token is required"

# Unknown option
output=$(run_setup --topic my-topic --token tk_test123 --bogus 2>&1 || true)
assert_contains "unknown option errors" "$output" "Unknown option"

# --topic without value
output=$(run_setup --topic 2>&1 || true)
assert_contains "--topic without value errors" "$output" "requires a value"

# --token without value
output=$(run_setup --topic my-topic --token 2>&1 || true)
assert_contains "--token without value errors" "$output" "requires a value"

# Exit codes for argument errors
set +e
HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --topic my-topic 2>/dev/null; code=$?
assert_exit_code "missing token exits non-zero" "1" "$code"

HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --token tk_test 2>/dev/null; code=$?
assert_exit_code "missing topic exits non-zero" "1" "$code"

HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --help 2>/dev/null; code=$?
assert_exit_code "--help exits zero" "0" "$code"

# --version
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --version 2>&1); code=$?
assert_exit_code "--version exits zero" "0" "$code"
assert_contains "--version shows version number" "$output" "."

# --history
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --history 2>&1); code=$?
assert_exit_code "--history exits zero" "0" "$code"
assert_contains "--history shows release history" "$output" "release history"
assert_contains "--history includes version entry" "$output" "1.0.0"
set -e

# ════════════════════════════════════════════════════════════════════
# PART 2: SUCCESSFUL INSTALLATION (default settings)
# ════════════════════════════════════════════════════════════════════
section "Successful installation (defaults)"

# Fresh home for this section
FAKE_HOME="$SANDBOX/home_defaults"
mkdir -p "$FAKE_HOME"

output=$(run_setup --topic test-topic-9x7z --token tk_testtoken123)
assert_contains "reports success" "$output" "Done! Hooks installed"

# Config file
assert_file_exists "config file created" "$FAKE_HOME/.claude/hooks/ntfy-config.env"
assert_file_mode "config file is 600" "$FAKE_HOME/.claude/hooks/ntfy-config.env" "600"

config_content=$(cat "$FAKE_HOME/.claude/hooks/ntfy-config.env")
assert_contains "config has topic" "$config_content" "NTFY_TOPIC=test-topic-9x7z"
assert_contains "config has token" "$config_content" "NTFY_TOKEN=tk_testtoken123"
assert_contains "config has threshold" "$config_content" "NTFY_THRESHOLD=30"
assert_contains "config has server" "$config_content" "NTFY_SERVER=https://ntfy.sh"

# Hook script
assert_file_exists "hook script created" "$FAKE_HOME/.claude/hooks/ntfy-notify.sh"
if [[ -x "$FAKE_HOME/.claude/hooks/ntfy-notify.sh" ]]; then
  pass "hook script is executable"
else
  fail "hook script is executable" "not executable"
fi

# Settings file
assert_file_exists "settings.json created" "$FAKE_HOME/.claude/settings.json"
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "settings has hooks.Stop" "$settings_content" '"Stop"'
assert_contains "settings has ntfy-notify.sh" "$settings_content" "ntfy-notify.sh"
assert_contains "settings has async true" "$settings_content" '"async": true'
assert_contains "settings has timeout 30" "$settings_content" '"timeout": 30'

# CLAUDE.md
assert_file_exists "CLAUDE.md created" "$FAKE_HOME/.claude/CLAUDE.md"
claude_md=$(cat "$FAKE_HOME/.claude/CLAUDE.md")
assert_contains "CLAUDE.md has BEGIN marker" "$claude_md" "# BEGIN NTFY HOOK"
assert_contains "CLAUDE.md has END marker" "$claude_md" "# END NTFY HOOK"
assert_contains "CLAUDE.md has NTFY format" "$claude_md" "<!-- NTFY:"
assert_contains "CLAUDE.md has security warning" "$claude_md" "SECURITY"

# ════════════════════════════════════════════════════════════════════
# PART 3: CUSTOM SETTINGS
# ════════════════════════════════════════════════════════════════════
section "Custom settings"

FAKE_HOME="$SANDBOX/home_custom"
mkdir -p "$FAKE_HOME"

output=$(run_setup --topic custom-topic-4k2 --token tk_custom456 --threshold 120 --server https://ntfy.example.com)
config_content=$(cat "$FAKE_HOME/.claude/hooks/ntfy-config.env")
assert_contains "custom topic" "$config_content" "NTFY_TOPIC=custom-topic-4k2"
assert_contains "custom token" "$config_content" "NTFY_TOKEN=tk_custom456"
assert_contains "custom threshold" "$config_content" "NTFY_THRESHOLD=120"
assert_contains "custom server" "$config_content" "NTFY_SERVER=https://ntfy.example.com"

# Verify summary output shows custom values
assert_contains "summary shows custom topic" "$output" "custom-topic"
assert_contains "summary shows custom server" "$output" "ntfy.example.com"
assert_contains "summary shows custom threshold" "$output" "120s"

# ════════════════════════════════════════════════════════════════════
# PART 4: IDEMPOTENCY
# ════════════════════════════════════════════════════════════════════
section "Idempotency"

FAKE_HOME="$SANDBOX/home_idempotent"
mkdir -p "$FAKE_HOME"

# Run twice
run_setup --topic test-idem-1a --token tk_idem1 >/dev/null
run_setup --topic test-idem-2b --token tk_idem2 --threshold 60 >/dev/null

# Config should have the SECOND run's values
config_content=$(cat "$FAKE_HOME/.claude/hooks/ntfy-config.env")
assert_contains "config updated to second topic" "$config_content" "NTFY_TOPIC=test-idem-2b"
assert_contains "config updated to second token" "$config_content" "NTFY_TOKEN=tk_idem2"
assert_contains "config updated to second threshold" "$config_content" "NTFY_THRESHOLD=60"

# Settings should have exactly 2 ntfy hook entries (Stop+Permission; Notification off by default)
ntfy_count=$(grep -c "ntfy-notify.sh" "$FAKE_HOME/.claude/settings.json")
assert_eq "settings has exactly 2 ntfy hooks (Stop+Permission)" "2" "$ntfy_count"

# CLAUDE.md should have exactly one BEGIN/END block
begin_count=$(grep -c "# BEGIN NTFY HOOK" "$FAKE_HOME/.claude/CLAUDE.md")
end_count=$(grep -c "# END NTFY HOOK" "$FAKE_HOME/.claude/CLAUDE.md")
assert_eq "CLAUDE.md has exactly one BEGIN marker" "1" "$begin_count"
assert_eq "CLAUDE.md has exactly one END marker" "1" "$end_count"

# Run a THIRD time to make sure no accumulation
run_setup --topic test-idem-3c --token tk_idem3 >/dev/null
begin_count=$(grep -c "# BEGIN NTFY HOOK" "$FAKE_HOME/.claude/CLAUDE.md")
assert_eq "CLAUDE.md still one BEGIN after third run" "1" "$begin_count"

# ════════════════════════════════════════════════════════════════════
# PART 5: SETTINGS MERGE (preserves existing settings)
# ════════════════════════════════════════════════════════════════════
section "Settings merge (preserves existing)"

FAKE_HOME="$SANDBOX/home_merge"
mkdir -p "$FAKE_HOME/.claude"

# Pre-populate settings with existing content
cat > "$FAKE_HOME/.claude/settings.json" << 'EOF'
{
  "apiProvider": "anthropic",
  "customApiKey": "sk-test",
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "/usr/bin/my-other-hook.sh",
            "timeout": 10
          }
        ]
      }
    ]
  }
}
EOF

run_setup --topic merge-topic-5m --token tk_merge >/dev/null

settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "preserves apiProvider" "$settings_content" '"apiProvider"'
assert_contains "preserves existing hook" "$settings_content" "my-other-hook.sh"
assert_contains "adds ntfy hook" "$settings_content" "ntfy-notify.sh"

# ════════════════════════════════════════════════════════════════════
# PART 6: MALFORMED SETTINGS.JSON
# ════════════════════════════════════════════════════════════════════
section "Malformed settings.json"

FAKE_HOME="$SANDBOX/home_malformed"
mkdir -p "$FAKE_HOME/.claude"

echo "this is { not json !!!" > "$FAKE_HOME/.claude/settings.json"

output=$(run_setup --topic mal-topic-6x7 --token tk_mal 2>&1)
assert_contains "warns about malformed settings" "$output" "malformed"
assert_file_exists "backup created" "$FAKE_HOME/.claude/settings.json.bak"

backup_content=$(cat "$FAKE_HOME/.claude/settings.json.bak")
assert_contains "backup has original content" "$backup_content" "this is { not json"

# New settings.json should be valid JSON
python3 -c "import json; json.load(open('$FAKE_HOME/.claude/settings.json'))" 2>/dev/null
assert_exit_code "new settings.json is valid JSON" "0" "$?"

# ════════════════════════════════════════════════════════════════════
# PART 7: CLAUDE.MD — existing file without NTFY block
# ════════════════════════════════════════════════════════════════════
section "CLAUDE.md — append to existing"

FAKE_HOME="$SANDBOX/home_existing_md"
mkdir -p "$FAKE_HOME/.claude"

cat > "$FAKE_HOME/.claude/CLAUDE.md" << 'EOF'
# My Project

Some existing instructions here.
EOF

run_setup --topic md-topic-7y8z --token tk_md >/dev/null

claude_md=$(cat "$FAKE_HOME/.claude/CLAUDE.md")
assert_contains "preserves existing content" "$claude_md" "My Project"
assert_contains "preserves existing instructions" "$claude_md" "Some existing instructions"
assert_contains "appends NTFY block" "$claude_md" "# BEGIN NTFY HOOK"

# ════════════════════════════════════════════════════════════════════
# PART 8: CLAUDE.MD — no trailing blank line accumulation
# ════════════════════════════════════════════════════════════════════
section "CLAUDE.md — no blank line accumulation"

FAKE_HOME="$SANDBOX/home_blanks"
mkdir -p "$FAKE_HOME/.claude"

echo "# Existing" > "$FAKE_HOME/.claude/CLAUDE.md"

run_setup --topic blanks-topic-8z1 --token tk_blanks >/dev/null
run_setup --topic blanks-topic-8z1 --token tk_blanks >/dev/null
run_setup --topic blanks-topic-8z1 --token tk_blanks >/dev/null

# Count consecutive blank lines before BEGIN marker
blank_runs=$(awk '/^$/{c++; if(c>2) found=1} /[^ ]/{c=0} END{print found+0}' "$FAKE_HOME/.claude/CLAUDE.md")
assert_eq "no excessive blank line accumulation" "0" "$blank_runs"

# ════════════════════════════════════════════════════════════════════
# PART 9: HOOK SCRIPT — transcript parsing & notification logic
# ════════════════════════════════════════════════════════════════════
section "Hook script — transcript parsing"

FAKE_HOME="$SANDBOX/home_hook"
mkdir -p "$FAKE_HOME"
run_setup --topic hook-topic-9w2 --token tk_hook --threshold 5 >/dev/null

HOOK="$FAKE_HOME/.claude/hooks/ntfy-notify.sh"

# Helper: create a JSONL transcript file
make_transcript() {
  local file="$SANDBOX/$1"
  shift
  > "$file"
  for line in "$@"; do
    echo "$line" >> "$file"
  done
  echo "$file"
}

# Get a timestamp N seconds ago (ISO format)
ts_ago() {
  python3 -c "
from datetime import datetime, timezone, timedelta
dt = datetime.now(timezone.utc) - timedelta(seconds=$1)
print(dt.strftime('%Y-%m-%dT%H:%M:%S+00:00'))
"
}

# 9a: Missing config file — should exit 0 and log error
section "Hook — missing config"
HOOK_NOCONF="$SANDBOX/noconf-hook"
mkdir -p "$HOOK_NOCONF"
cp "$HOOK" "$HOOK_NOCONF/ntfy-notify.sh"
# No config file in this directory

set +e
echo '{"transcript_path":"/nonexistent"}' | HOME="$FAKE_HOME" bash "$HOOK_NOCONF/ntfy-notify.sh" 2>/dev/null; code=$?
set -e
assert_exit_code "missing config exits 0" "0" "$code"

# 9b: Missing/invalid transcript path — should exit 0
set +e
echo '{}' | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null; code=$?
set -e
assert_exit_code "empty input exits 0" "0" "$code"

set +e
echo '{"transcript_path":"/no/such/file.jsonl"}' | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null; code=$?
set -e
assert_exit_code "invalid transcript path exits 0" "0" "$code"

# 9c: Below threshold — should NOT send notification (we check exit 0 and no HTTP errors)
section "Hook — below threshold"
ts_recent=$(ts_ago 2)
transcript=$(make_transcript "recent.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_recent\",\"message\":{\"content\":\"do something quick\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

set +e
echo "{\"transcript_path\":\"$transcript\"}" | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null; code=$?
set -e
assert_exit_code "below threshold exits 0" "0" "$code"

# 9d: Empty transcript — should exit 0
transcript_empty=$(make_transcript "empty.jsonl")
set +e
echo "{\"transcript_path\":\"$transcript_empty\"}" | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null; code=$?
set -e
assert_exit_code "empty transcript exits 0" "0" "$code"

# 9e: No external user message — should exit 0
transcript_no_user=$(make_transcript "nouser.jsonl" \
  "{\"type\":\"user\",\"userType\":\"internal\",\"timestamp\":\"$(ts_ago 60)\",\"message\":{\"content\":\"internal msg\"}}")
set +e
echo "{\"transcript_path\":\"$transcript_no_user\"}" | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null; code=$?
set -e
assert_exit_code "no external user message exits 0" "0" "$code"

# ════════════════════════════════════════════════════════════════════
# PART 10: PYTHON LOGIC — unit tests via extracted Python
# ════════════════════════════════════════════════════════════════════
section "Python logic — transcript parsing & formatting"

# We test the Python logic by running it with a mock urllib that records
# the request instead of sending it.

run_python_hook() {
  local transcript_path="$1"
  local threshold="${2:-5}"
  local cwd="${3:-}"

  python3 << PYTEST
import sys
import json
import os
import socket
import re
import difflib
from datetime import datetime, timezone, timedelta

# --- Mock urllib to capture the request ---
class MockResponse:
    def read(self): return b""
    def __enter__(self): return self
    def __exit__(self, *a): pass

captured = {}
class MockRequest:
    def __init__(self, url, data=None, headers=None, method=None):
        captured["url"] = url
        captured["body"] = data.decode("utf-8") if data else ""
        captured["headers"] = headers or {}
        captured["method"] = method

import unittest.mock
with unittest.mock.patch("urllib.request.Request", MockRequest), \
     unittest.mock.patch("urllib.request.urlopen", lambda req, **kw: MockResponse()):

    # Re-implement the Python part of the hook inline for testing
    transcript_path = "$transcript_path"
    topic = "test-topic"
    token = "tk_test"
    threshold = $threshold
    server = "https://ntfy.sh"
    log_file = "/dev/null"

    def log_error(msg):
        pass

    def scrub_sensitive(text):
        token_patterns = [
            r'\b(sk[_-]live[_-][\w-]{8,})',
            r'\b(sk[_-]test[_-][\w-]{8,})',
            r'\b(ghp_[a-zA-Z0-9]{36,})',
            r'\b(github_pat_[a-zA-Z0-9_]{20,})',
            r'\b(gho_[a-zA-Z0-9]{36,})',
            r'\b(glpat-[a-zA-Z0-9_-]{20,})',
            r'\b(tk_[a-zA-Z0-9]{8,})',
            r'\b(AIza[a-zA-Z0-9_-]{30,})',
            r'\b(ya29\.[a-zA-Z0-9_-]{50,})',
            r'\b(AKIA[A-Z0-9]{16})',
            r'\b(xox[bpsar]-[a-zA-Z0-9-]{10,})',
            r'(ssh-(?:rsa|ed25519|ecdsa)\s+[A-Za-z0-9+/=]{20,})',
            r'\b(eyJ[a-zA-Z0-9_-]{20,}\.eyJ[a-zA-Z0-9_-]{20,})',
        ]
        for pat in token_patterns:
            text = re.sub(pat, '[REDACTED]', text, flags=re.IGNORECASE)
        text = re.sub(
            r'(?i)((?:password|passwd|pwd|secret|token|api[_-]?key|apikey|auth|credential|private[_-]?key|access[_-]?key|secret[_-]?key|conn(?:ection)?[_-]?string)\s*[=:]\s*)\S+',
            r'\1[REDACTED]',
            text
        )
        return text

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
        print("RESULT:NO_ENTRIES")
        sys.exit(0)

    last_user_msg = None
    last_user_msg_ts = None
    last_user_idx = -1

    for i, entry in enumerate(entries):
        if entry.get("type") == "user" and entry.get("userType") == "external":
            message = entry.get("message", {})
            content = message.get("content", "")
            if isinstance(content, list):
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
        print("RESULT:NO_USER_MSG")
        sys.exit(0)

    try:
        if isinstance(last_user_msg_ts, str):
            ts = datetime.fromisoformat(last_user_msg_ts.replace("Z", "+00:00"))
            if ts.tzinfo is None:
                ts = ts.replace(tzinfo=timezone.utc)
        elif isinstance(last_user_msg_ts, (int, float)):
            ts = datetime.fromtimestamp(last_user_msg_ts / 1000 if last_user_msg_ts > 1e12 else last_user_msg_ts, tz=timezone.utc)
        else:
            print("RESULT:BAD_TS")
            sys.exit(0)
    except Exception:
        print("RESULT:BAD_TS")
        sys.exit(0)

    now = datetime.now(timezone.utc)
    duration_secs = (now - ts).total_seconds()

    if duration_secs < threshold:
        print("RESULT:BELOW_THRESHOLD")
        sys.exit(0)

    tool_counts = {}
    ntfy_summary = None
    last_assistant_text = ""
    edited_basenames = []
    first_bash_desc = ""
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
                            # Accept all markers, but skip template/placeholder
                            # captures (kept in sync with setup-claude-ntfy.sh
                            # is_template_marker)
                            def _is_template(cap):
                                if not cap or "|" not in cap:
                                    return True
                                tp, op = cap.split("|", 1)
                                tp_n = re.sub(r'\s+', ' ', tp.strip().lower())
                                op_n = re.sub(r'\s+', ' ', op.strip().lower())
                                if not tp_n or not op_n:
                                    return True
                                ph = {"task","outcome","the task","the outcome","3-6 word task","3 6 word task","word task","concrete outcome"}
                                if tp_n in ph or op_n in ph:
                                    return True
                                if "concrete outcome" in op_n and "files changed" in op_n:
                                    return True
                                return False
                            for _m in re.finditer(r'<!--\s*NTFY:\s*(.+?)\s*-->', text):
                                cand = _m.group(1).strip()
                                if _is_template(cand):
                                    continue
                                ntfy_summary = cand
                            clean = re.sub(r'<!--\s*NTFY:.*?-->', '', text).strip()
                            if clean and len(clean) > 20:
                                last_assistant_text = clean

    mins = int(duration_secs) // 60
    secs = int(duration_secs) % 60
    if mins > 0:
        duration_str = f"{mins}m {secs:02d}s"
    else:
        duration_str = f"{secs}s"

    tool_labels = {
        "Edit": "edits", "Write": "writes", "Bash": "commands",
        "Read": "reads", "Grep": "searches", "Glob": "globs",
        "Task": "tasks", "WebFetch": "fetches", "WebSearch": "web searches",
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

    hostname = socket.gethostname()
    cwd = "$cwd"
    project_name = os.path.basename(cwd) if cwd else hostname

    def _norm(s):
        return re.sub(r'\s+', ' ', s.lower().strip())[:200]
    def _capfirst(s):
        return s[0].upper() + s[1:] if s else s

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
        t = last_user_msg[:200].replace("\n", " ").strip()
        task_part = _capfirst(t) + ("..." if len(last_user_msg) > 200 else "")
        if edited_basenames:
            shown = edited_basenames[:3]
            more = len(edited_basenames) - len(shown)
            files_str = ", ".join(shown) + (f" (+{more} more)" if more > 0 else "")
            noun = "file" if len(edited_basenames) == 1 else "files"
            outcome_part = f"Touched {len(edited_basenames)} {noun}: {files_str}"
        elif tool_counts.get("Bash", 0) > 0:
            n = tool_counts["Bash"]
            noun = "command" if n == 1 else "commands"
            outcome_part = f"Ran {n} {noun} ({first_bash_desc})" if first_bash_desc else f"Ran {n} {noun}"
        elif last_assistant_text:
            outcome = last_assistant_text[-300:].replace("\n", " ").strip()
            for sep in ['. ', '! ', '— ', '; ']:
                idx = outcome.rfind(sep)
                if 0 < idx < len(outcome) - 20:
                    outcome = outcome[idx + len(sep):]
                    break
            if len(outcome) > 200:
                outcome = outcome[:200] + "..."
            outcome_part = _capfirst(outcome)

    if outcome_part:
        title_outcome = outcome_part[:80]
        if len(outcome_part) > 80:
            cut = title_outcome.rfind(" ")
            if cut > 40:
                title_outcome = title_outcome[:cut]
            title_outcome = title_outcome.rstrip(" ,.;:") + "..."
        title = f"Done: {project_name} - {title_outcome}"
    else:
        title = f"Claude done: {project_name} ({duration_str})"

    drop_task = False
    if task_part and outcome_part and last_user_msg:
        ratio = difflib.SequenceMatcher(None, _norm(task_part), _norm(last_user_msg)).ratio()
        if ratio >= 0.7:
            drop_task = True

    body_lines = []
    if task_part and not drop_task:
        body_lines.append(f"📋 {task_part}")
    if outcome_part:
        body_lines.append(f"✅ {outcome_part}")
    body_lines.append(f"🔧 {tool_summary} · ⏱ {duration_str} · 💻 {hostname}")
    body = "\n".join(body_lines)

    body = scrub_sensitive(body)
    title = scrub_sensitive(title)
    _title_punct_map = {
        "\u2013": "-", "\u2014": "-",
        "\u2018": "'", "\u2019": "'",
        "\u201c": '"', "\u201d": '"',
        "\u2026": "...",
    }
    for _src, _dst in _title_punct_map.items():
        title = title.replace(_src, _dst)
    title = title.encode("latin-1", errors="ignore").decode("latin-1")
    title = re.sub(r"\s+", " ", title).strip()

    import urllib.request
    req = urllib.request.Request(
        f"{server}/{topic}",
        data=body.encode("utf-8"),
        headers={
            "Authorization": f"Bearer {token}",
            "Title": title,
            "Tags": "robot,white_check_mark",
        },
        method="POST",
    )
    urllib.request.urlopen(req, timeout=15)

    # Output results for test assertions
    print(f"TITLE:{title}")
    print(f"BODY:{body}")
    print(f"URL:{captured.get('url','')}")
    print(f"TOOL_SUMMARY:{tool_summary}")
    print(f"NTFY_SUMMARY:{ntfy_summary}")
    print(f"HAD_MARKER:{had_marker}")
    print(f"USED_FALLBACK:{used_fallback}")
    print(f"DROP_TASK:{drop_task}")
    print(f"OUTCOME_PART:{outcome_part}")
PYTEST
}

# 10a: NTFY marker — task DISTINCT from prompt (both task and outcome appear in body)
section "Python — NTFY marker + tool counts"
ts_old=$(ts_ago 120)
transcript=$(make_transcript "marker.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"please review the recent PR feedback\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Read\"},{\"type\":\"tool_use\",\"name\":\"Edit\"},{\"type\":\"tool_use\",\"name\":\"Edit\"},{\"type\":\"tool_use\",\"name\":\"Bash\"},{\"type\":\"text\",\"text\":\"Done! <!-- NTFY: fix auth bug | Fixed null check in validate.ts, updated 2 tests -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "title leads with outcome (Done: project - outcome)" "$output" "TITLE:Done:"
assert_contains "title contains the marker outcome" "$output" "Fixed null check"
assert_contains "body has duration in tools line" "$output" "⏱"
assert_contains "body has task from marker (distinct from prompt)" "$output" "📋 Fix auth bug"
assert_contains "body has outcome from marker (already capitalized)" "$output" "✅ Fixed null check"
assert_contains "body has tools icon" "$output" "🔧"
assert_contains "tool summary has edits" "$output" "2 edits"
assert_contains "tool summary has reads" "$output" "1 reads"
assert_contains "tool summary has commands" "$output" "1 commands"
assert_contains "tool summary uses middle dot" "$output" "·"
assert_contains "marker is recorded" "$output" "HAD_MARKER:True"
assert_contains "drop_task is False when distinct" "$output" "DROP_TASK:False"

# 10a-bis: Task line dropped when it echoes the user prompt (similarity ≥ 0.7)
section "Python — task echo suppression"
ts_old=$(ts_ago 120)
transcript=$(make_transcript "echo.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"refresh the contributor cache\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\"},{\"type\":\"text\",\"text\":\"<!-- NTFY: refresh contributor cache | Ran update-contributors.sh, added 4 entries -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "echo suppression detected" "$output" "DROP_TASK:True"
assert_not_contains "task line not in body when echoed" "$output" "📋 Refresh contributor cache"
assert_contains "outcome still in body" "$output" "✅ Ran update-contributors.sh"
assert_contains "title leads with outcome (Done: prefix)" "$output" "TITLE:Done:"

# 10b: Fallback — no NTFY marker
section "Python — fallback (no marker)"
ts_old=$(ts_ago 45)
transcript=$(make_transcript "nomarker.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"refactor the database module\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"I refactored it.\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "fallback capitalizes user message" "$output" "Refactor the database module"
assert_contains "fallback has task icon" "$output" "📋"
assert_contains "fallback has tools icon" "$output" "🔧"
assert_contains "fallback has no tool usage" "$output" "no tool usage"

# 10c: Long user message truncation
section "Python — long message truncation"
ts_old=$(ts_ago 60)
long_msg=$(python3 -c "print('A' * 300)")
transcript=$(make_transcript "longmsg.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"$long_msg\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "long message is truncated" "$output" "..."
assert_not_contains "truncated to 200 chars" "$output" "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

# 10d: Content blocks (list-style content)
section "Python — list-style content blocks"
ts_old=$(ts_ago 60)
transcript=$(make_transcript "blocks.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"add feature X\"},{\"type\":\"text\",\"text\":\"and feature Y\"}]}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "list content joins text blocks (capitalized)" "$output" "Add feature X"
assert_contains "list content includes second block" "$output" "and feature Y"

# 10e: Unix epoch timestamp (milliseconds)
section "Python — epoch timestamp (ms)"
ts_epoch_ms=$(python3 -c "from datetime import datetime, timezone, timedelta; print(int((datetime.now(timezone.utc) - timedelta(seconds=60)).timestamp() * 1000))")
transcript=$(make_transcript "epoch_ms.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":$ts_epoch_ms,\"message\":{\"content\":\"epoch ms test\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "epoch ms: notification sent" "$output" "TITLE:Claude done:"
assert_contains "epoch ms: has user message (capitalized)" "$output" "Epoch ms test"

# 10f: Unix epoch timestamp (seconds)
section "Python — epoch timestamp (seconds)"
ts_epoch_s=$(python3 -c "from datetime import datetime, timezone, timedelta; print(int((datetime.now(timezone.utc) - timedelta(seconds=60)).timestamp()))")
transcript=$(make_transcript "epoch_s.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":$ts_epoch_s,\"message\":{\"content\":\"epoch seconds test\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "epoch s: notification sent" "$output" "TITLE:Claude done:"

# 10g: Z-suffix ISO timestamp
section "Python — Z-suffix timestamp"
ts_z=$(python3 -c "from datetime import datetime, timezone, timedelta; print((datetime.now(timezone.utc) - timedelta(seconds=60)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
transcript=$(make_transcript "ts_z.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_z\",\"message\":{\"content\":\"Z timestamp test\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "Z timestamp: notification sent" "$output" "TITLE:Claude done:"

# 10h: Duration formatting
section "Python — duration formatting"
ts_short=$(ts_ago 45)
transcript=$(make_transcript "dur_short.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_short\",\"message\":{\"content\":\"short task\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")
output=$(run_python_hook "$transcript" 5)
# Under 60s: should show Ns format (no "m")
assert_not_contains "short duration has no minutes" "$output" "m 0"

ts_long=$(ts_ago 185)
transcript=$(make_transcript "dur_long.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_long\",\"message\":{\"content\":\"long task\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")
output=$(run_python_hook "$transcript" 5)
assert_contains "long duration has minutes" "$output" "3m"

# 10i: Below threshold check
section "Python — below threshold"
ts_recent=$(ts_ago 2)
transcript=$(make_transcript "threshold.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_recent\",\"message\":{\"content\":\"quick task\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 30)
assert_contains "below threshold skips notification" "$output" "BELOW_THRESHOLD"

# 10j: Multiple user messages — uses the LAST one
section "Python — last user message wins"
ts_first=$(ts_ago 300)
ts_second=$(ts_ago 60)
transcript=$(make_transcript "multiuser.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_first\",\"message\":{\"content\":\"first message\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"ok\"}]}}" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_second\",\"message\":{\"content\":\"second message\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "uses last user message (capitalized)" "$output" "Second message"
assert_not_contains "ignores first user message" "$output" "first message"

# 10k: Tool counting — various tools
section "Python — tool counting"
ts_old=$(ts_ago 60)
transcript=$(make_transcript "tools.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"do stuff\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Grep\"},{\"type\":\"tool_use\",\"name\":\"Grep\"},{\"type\":\"tool_use\",\"name\":\"Grep\"},{\"type\":\"tool_use\",\"name\":\"Glob\"},{\"type\":\"tool_use\",\"name\":\"Write\"},{\"type\":\"tool_use\",\"name\":\"WebSearch\"},{\"type\":\"tool_use\",\"name\":\"CustomTool\"},{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "counts Grep" "$output" "3 searches"
assert_contains "counts Glob" "$output" "1 globs"
assert_contains "counts Write" "$output" "1 writes"
assert_contains "counts WebSearch" "$output" "1 web searches"
assert_contains "counts unknown tools" "$output" "1 CustomTool"

# ════════════════════════════════════════════════════════════════════
# PART 11: SCRUB SENSITIVE DATA
# ════════════════════════════════════════════════════════════════════
section "Scrub sensitive data"

test_scrub() {
  local desc="$1" input="$2" expected_contains="$3"
  local result
  result=$(python3 -c "
import re

def scrub_sensitive(text):
    token_patterns = [
        r'\b(sk[_-]live[_-][\w-]{8,})',
        r'\b(sk[_-]test[_-][\w-]{8,})',
        r'\b(ghp_[a-zA-Z0-9]{36,})',
        r'\b(github_pat_[a-zA-Z0-9_]{20,})',
        r'\b(gho_[a-zA-Z0-9]{36,})',
        r'\b(glpat-[a-zA-Z0-9_-]{20,})',
        r'\b(tk_[a-zA-Z0-9]{8,})',
        r'\b(AIza[a-zA-Z0-9_-]{30,})',
        r'\b(ya29\.[a-zA-Z0-9_-]{50,})',
        r'\b(AKIA[A-Z0-9]{16})',
        r'\b(xox[bpsar]-[a-zA-Z0-9-]{10,})',
        r'(ssh-(?:rsa|ed25519|ecdsa)\s+[A-Za-z0-9+/=]{20,})',
        r'\b(eyJ[a-zA-Z0-9_-]{20,}\.eyJ[a-zA-Z0-9_-]{20,})',
    ]
    for pat in token_patterns:
        text = re.sub(pat, '[REDACTED]', text, flags=re.IGNORECASE)
    text = re.sub(
        r'(?i)((?:password|passwd|pwd|secret|token|api[_-]?key|apikey|auth|credential|private[_-]?key|access[_-]?key|secret[_-]?key|conn(?:ection)?[_-]?string)\s*[=:]\s*)\S+',
        r'\1[REDACTED]',
        text
    )
    return text

print(scrub_sensitive($(python3 -c "import json; print(json.dumps('$input'))")))
")
  assert_contains "$desc" "$result" "$expected_contains"
}

test_scrub_no_secret() {
  local desc="$1" input="$2" forbidden="$3"
  local result
  result=$(python3 -c "
import re

def scrub_sensitive(text):
    token_patterns = [
        r'\b(sk[_-]live[_-][\w-]{8,})',
        r'\b(sk[_-]test[_-][\w-]{8,})',
        r'\b(ghp_[a-zA-Z0-9]{36,})',
        r'\b(github_pat_[a-zA-Z0-9_]{20,})',
        r'\b(gho_[a-zA-Z0-9]{36,})',
        r'\b(glpat-[a-zA-Z0-9_-]{20,})',
        r'\b(tk_[a-zA-Z0-9]{8,})',
        r'\b(AIza[a-zA-Z0-9_-]{30,})',
        r'\b(ya29\.[a-zA-Z0-9_-]{50,})',
        r'\b(AKIA[A-Z0-9]{16})',
        r'\b(xox[bpsar]-[a-zA-Z0-9-]{10,})',
        r'(ssh-(?:rsa|ed25519|ecdsa)\s+[A-Za-z0-9+/=]{20,})',
        r'\b(eyJ[a-zA-Z0-9_-]{20,}\.eyJ[a-zA-Z0-9_-]{20,})',
    ]
    for pat in token_patterns:
        text = re.sub(pat, '[REDACTED]', text, flags=re.IGNORECASE)
    text = re.sub(
        r'(?i)((?:password|passwd|pwd|secret|token|api[_-]?key|apikey|auth|credential|private[_-]?key|access[_-]?key|secret[_-]?key|conn(?:ection)?[_-]?string)\s*[=:]\s*)\S+',
        r'\1[REDACTED]',
        text
    )
    return text

print(scrub_sensitive($(python3 -c "import json; print(json.dumps('$input'))")))
")
  assert_not_contains "$desc" "$result" "$forbidden"
}

# Token patterns
test_scrub "scrubs Stripe live key" "Updated sk-live-abc123def456 in config" "[REDACTED]"
test_scrub "scrubs GitHub PAT" "Used ghp_abcdefghijklmnopqrstuvwxyz1234567890 for auth" "[REDACTED]"
test_scrub "scrubs ntfy token" "Set tk_abcdefgh12345678 as token" "[REDACTED]"
test_scrub "scrubs AWS key" "Key is AKIAIOSFODNN7EXAMPLE" "[REDACTED]"
test_scrub "scrubs Slack token" "xoxb-abc123def456-ghi" "[REDACTED]"
test_scrub "scrubs GitLab PAT" "glpat-abcdefghijklmnopqrst" "[REDACTED]"

# Key=value patterns
test_scrub "scrubs password=value" "Set password=mysecret123 in env" "password=[REDACTED]"
test_scrub "scrubs api_key=value" "Using api_key=abc123secret" "api_key=[REDACTED]"
test_scrub "scrubs secret: value" "secret: verysecretvalue" "secret: [REDACTED]"
test_scrub "scrubs connection_string=" "connection_string=Server=db;Password=x" "connection_string=[REDACTED]"

# Verify secrets are actually gone
test_scrub_no_secret "Stripe key removed" "sk-live-abc123def456" "sk-live-abc123def456"
test_scrub_no_secret "password value removed" "password=mysecret123" "mysecret123"

# Safe text should pass through unchanged
safe_result=$(python3 -c "
import re
def scrub_sensitive(text):
    token_patterns = [
        r'\b(sk[_-]live[_-][\w-]{8,})',r'\b(sk[_-]test[_-][\w-]{8,})',
        r'\b(ghp_[a-zA-Z0-9]{36,})',r'\b(github_pat_[a-zA-Z0-9_]{20,})',
        r'\b(gho_[a-zA-Z0-9]{36,})',r'\b(glpat-[a-zA-Z0-9_-]{20,})',
        r'\b(tk_[a-zA-Z0-9]{8,})',r'\b(AIza[a-zA-Z0-9_-]{30,})',
        r'\b(ya29\.[a-zA-Z0-9_-]{50,})',r'\b(AKIA[A-Z0-9]{16})',
        r'\b(xox[bpsar]-[a-zA-Z0-9-]{10,})',
        r'(ssh-(?:rsa|ed25519|ecdsa)\s+[A-Za-z0-9+/=]{20,})',
        r'\b(eyJ[a-zA-Z0-9_-]{20,}\.eyJ[a-zA-Z0-9_-]{20,})',
    ]
    for pat in token_patterns:
        text = re.sub(pat, '[REDACTED]', text, flags=re.IGNORECASE)
    text = re.sub(
        r'(?i)((?:password|passwd|pwd|secret|token|api[_-]?key|apikey|auth|credential|private[_-]?key|access[_-]?key|secret[_-]?key|conn(?:ection)?[_-]?string)\s*[=:]\s*)\S+',
        r'\1[REDACTED]',
        text
    )
    return text
text = 'Fixed 3 tests in auth/validate.ts, updated config.json'
result = scrub_sensitive(text)
print('MATCH' if result == text else 'CHANGED')
")
assert_eq "safe text passes through unchanged" "MATCH" "$safe_result"

# ════════════════════════════════════════════════════════════════════
# PART 12: SPECIAL CHARACTERS IN CONFIG VALUES
# ════════════════════════════════════════════════════════════════════
section "Special characters in config values"

FAKE_HOME="$SANDBOX/home_special"
mkdir -p "$FAKE_HOME"

run_setup --topic 'my topic with spaces 42' --token 'tk_has$pecial&chars"here' >/dev/null

# Config should be sourceable without errors
set +e
source "$FAKE_HOME/.claude/hooks/ntfy-config.env" 2>/dev/null; code=$?
set -e
assert_exit_code "config is sourceable" "0" "$code"

# ════════════════════════════════════════════════════════════════════
# PART 13: NOTIFICATION URL CONSTRUCTION
# ════════════════════════════════════════════════════════════════════
section "Notification URL construction"

ts_old=$(ts_ago 60)
transcript=$(make_transcript "url_test.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"test url\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "URL is server/topic" "$output" "URL:https://ntfy.sh/test-topic"

# ════════════════════════════════════════════════════════════════════
# PART 14: PROJECT NAME IN TITLES (from cwd)
# ════════════════════════════════════════════════════════════════════
section "Python — project name from cwd"

ts_old=$(ts_ago 60)
transcript=$(make_transcript "projname.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"test project name\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

# With cwd set, title should use folder basename
output=$(run_python_hook "$transcript" 5 "/home/user/projects/my-cool-app")
assert_contains "title uses folder basename" "$output" "TITLE:Claude done: my-cool-app"
title_line=$(echo "$output" | grep "^TITLE:")
assert_not_contains "title does not use hostname" "$title_line" "$(hostname)"
assert_contains "body includes hostname" "$output" "💻 $(hostname)"

# Without cwd, falls back to hostname
output=$(run_python_hook "$transcript" 5 "")
assert_contains "no cwd falls back to hostname" "$output" "TITLE:Claude done: $(hostname)"
assert_contains "body includes hostname without cwd" "$output" "💻 $(hostname)"

# Nested path extracts only the last component
output=$(run_python_hook "$transcript" 5 "/mnt/c/Users/dev/OneDrive/Claude ntfy.sh")
assert_contains "nested path uses basename" "$output" "TITLE:Claude done: Claude ntfy.sh"

# ════════════════════════════════════════════════════════════════════
# PART 15: --idle FLAG (disabled by default)
# ════════════════════════════════════════════════════════════════════
section "Idle notifications disabled by default"

FAKE_HOME="$SANDBOX/home_no_idle"
mkdir -p "$FAKE_HOME"

# Default: should NOT have Notification hook
run_setup --topic idle-test-9z1 --token tk_idle >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_not_contains "no Notification hook by default" "$settings_content" '"Notification"'
assert_contains "has Stop hook" "$settings_content" '"Stop"'
assert_contains "has PermissionRequest hook" "$settings_content" '"PermissionRequest"'

section "Idle notifications enabled with --idle"

FAKE_HOME="$SANDBOX/home_with_idle"
mkdir -p "$FAKE_HOME"

# With --idle: should have Notification hook
run_setup --topic idle-test-9z2 --token tk_idle2 --idle >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "Notification hook with --idle" "$settings_content" '"Notification"'
assert_contains "Notification has idle_prompt matcher" "$settings_content" "idle_prompt"

# ════════════════════════════════════════════════════════════════════
# PART 16: AUTO-CAPITALIZATION
# ════════════════════════════════════════════════════════════════════
section "Auto-capitalization of notification text"

# 16a: NTFY marker with lowercase task and outcome
ts_old=$(ts_ago 60)
transcript=$(make_transcript "cap_marker.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"do something\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"<!-- NTFY: update config file | changed timeout to 60s -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "marker task part capitalized" "$output" "Update config file"
assert_not_contains "marker task part not lowercase" "$output" "📋 update config"
assert_contains "marker outcome part capitalized" "$output" "Changed timeout to 60s"
assert_not_contains "marker outcome part not lowercase" "$output" "✅ changed timeout"

# 16b: Already-capitalized marker passes through unchanged
transcript=$(make_transcript "cap_already.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"do something\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"<!-- NTFY: Fix auth bug | Added null check in validate.ts -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "already-capitalized task unchanged" "$output" "Fix auth bug"
assert_contains "already-capitalized outcome unchanged" "$output" "Added null check"

# 16c: Fallback (no marker) capitalizes user message
transcript=$(make_transcript "cap_fallback.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"refactor the login flow\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "fallback text capitalized" "$output" "Refactor the login flow"
assert_not_contains "fallback text not lowercase" "$output" "📋 refactor the"

# ════════════════════════════════════════════════════════════════════
# PART 16.5: LATIN-1 TITLE SANITISATION
# ════════════════════════════════════════════════════════════════════
section "Python — title latin-1 sanitisation"

# 16d: Unicode checkmark in marker gets stripped from title (not replaced with '?')
ts_old=$(ts_ago 60)
transcript=$(make_transcript "latin1_check.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"run a smoke test\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"<!-- NTFY: smoke test | Verified ✓ hook handles U+2713 correctly -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "body keeps unicode checkmark (UTF-8 safe)" "$output" "Verified ✓ hook handles"
assert_contains "title drops the checkmark (not '?')" "$output" "Verified hook handles U+2713 correctly"
assert_not_contains "title does not keep literal ✓" "$output" "- Verified ✓ hook"
assert_not_contains "title does not contain '?' placeholder from replace" "$output" "Verified ? hook"

# 16e: Em-dash in title mapped to ASCII hyphen
transcript=$(make_transcript "latin1_emdash.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"build something\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"<!-- NTFY: build feature | Done — shipped to staging -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
title_line=$(echo "$output" | grep "^TITLE:")
assert_contains "em-dash in title mapped to ASCII hyphen" "$title_line" "Done - shipped"
assert_not_contains "TITLE line does not contain em-dash" "$title_line" "—"
assert_contains "body preserves em-dash (UTF-8 safe)" "$output" "✅ Done — shipped"

# 16f: Emoji in title gets stripped
transcript=$(make_transcript "latin1_emoji.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"celebrate\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"<!-- NTFY: celebrate | All tests pass 🎉 shipped -->\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "title with emoji stripped and whitespace collapsed" "$output" "All tests pass shipped"
assert_not_contains "title does not keep emoji replacement '?'" "$output" "pass ? shipped"

# ════════════════════════════════════════════════════════════════════
# PART 17: FALLBACK WITH ASSISTANT TEXT EXTRACTION
# ════════════════════════════════════════════════════════════════════
section "Fallback with assistant text as outcome"

# 17a: No NTFY marker but substantial assistant text — extract outcome from text tail
# Note: in fallback mode the task line is dropped (it's always 100% echo of the prompt)
ts_old=$(ts_ago 60)
transcript=$(make_transcript "fallback_assist.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"add mTLS support\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"I have implemented mutual TLS authentication. The server now validates client certificates and rejects unauthorized connections.\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "fallback derives outcome from assistant text" "$output" "✅"
assert_contains "fallback outcome contains assistant text" "$output" "client certificates"
assert_contains "fallback title leads with outcome" "$output" "TITLE:Done:"
assert_contains "fallback marks used_fallback" "$output" "USED_FALLBACK:True"

# 17b: No NTFY marker and short assistant text (<=20 chars) — no outcome line
transcript=$(make_transcript "fallback_short.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"check the status\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_not_contains "short assistant text has no outcome" "$output" "✅"
assert_contains "short fallback has task" "$output" "Check the status"

# 17c: Long assistant text — truncated with sentence boundary
transcript=$(make_transcript "fallback_long.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"refactor everything\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"First I restructured the module layout to separate concerns properly. Then I updated all the imports across fifteen files. Finally I ran the full test suite and all 47 tests pass with no regressions.\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "long fallback has outcome" "$output" "✅"
assert_contains "long fallback has sentence extract" "$output" "test"

# 17d: Assistant text with NTFY marker stripped from fallback consideration
transcript=$(make_transcript "fallback_marker_strip.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"fix the bug\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"I fixed the null pointer issue in the handler. The root cause was a missing nil check before dereferencing the config pointer.\"}]}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"short\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "uses substantial text not short one" "$output" "nil check"

# ════════════════════════════════════════════════════════════════════
# PART 18: UserPromptSubmit REMINDER HOOK
# ════════════════════════════════════════════════════════════════════
section "UserPromptSubmit reminder hook (default)"

FAKE_HOME="$SANDBOX/home_remind_default"
mkdir -p "$FAKE_HOME"
run_setup --topic remind-test-9z1 --token tk_remind1 >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "UserPromptSubmit hook present by default" "$settings_content" '"UserPromptSubmit"'
assert_contains "reminder has NTFY format" "$settings_content" "NTFY"

section "UserPromptSubmit reminder disabled with --no-remind"

FAKE_HOME="$SANDBOX/home_remind_off"
mkdir -p "$FAKE_HOME"
run_setup --topic remind-test-9z2 --token tk_remind2 --no-remind >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_not_contains "no UserPromptSubmit with --no-remind" "$settings_content" '"UserPromptSubmit"'
assert_contains "still has Stop hook" "$settings_content" '"Stop"'

section "UserPromptSubmit reminder uses JSON additionalContext"

FAKE_HOME="$SANDBOX/home_remind_json"
mkdir -p "$FAKE_HOME"
run_setup --topic remind-json-test-1z --token tk_rj1 >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "reminder command uses printf" "$settings_content" "printf"
assert_contains "reminder payload mentions hookSpecificOutput" "$settings_content" "hookSpecificOutput"
assert_contains "reminder payload mentions additionalContext" "$settings_content" "additionalContext"
assert_contains "reminder mentions anti-pattern (no restate)" "$settings_content" "do NOT restate"

# Extract the reminder command and verify it actually emits valid JSON when run
remind_cmd=$(python3 -c "
import json
s = json.load(open('$FAKE_HOME/.claude/settings.json'))
for h in s['hooks']['UserPromptSubmit']:
    for hh in h['hooks']:
        if 'printf' in hh.get('command', ''):
            print(hh['command'])
            break
")
remind_output=$(eval "$remind_cmd")
emitted_event=$(echo "$remind_output" | python3 -c "import sys,json; print(json.load(sys.stdin)['hookSpecificOutput']['hookEventName'])" 2>&1)
assert_eq "reminder emits valid JSON with correct event" "UserPromptSubmit" "$emitted_event"

# Sentinel must be present so is_ntfy_reminder_entry() can find the hook on re-run
assert_contains "reminder command carries claude-ntfy-reminder sentinel" "$settings_content" "claude-ntfy-reminder"

section "UserPromptSubmit reminder idempotent on re-run"

# Re-running setup must not duplicate the reminder (the regression: previously
# is_ntfy_hook() only matched ntfy-notify.sh, so each re-run appended a copy).
FAKE_HOME="$SANDBOX/home_remind_rerun"
mkdir -p "$FAKE_HOME"
run_setup --topic remind-rerun-1a --token tk_rerun1 >/dev/null
run_setup --topic remind-rerun-1a --token tk_rerun1 >/dev/null
run_setup --topic remind-rerun-1a --token tk_rerun1 >/dev/null
reminder_count=$(python3 -c "
import json
s = json.load(open('$FAKE_HOME/.claude/settings.json'))
n = 0
for e in s.get('hooks', {}).get('UserPromptSubmit', []):
    for h in e.get('hooks', []):
        if 'claude-ntfy-reminder' in h.get('command', ''):
            n += 1
print(n)
")
assert_eq "reminder appears exactly once after 3 runs" "1" "$reminder_count"

section "UserPromptSubmit reminder migrates v1.1 echo hook"

# Simulate an existing v1.1 install: plain echo hook registered under
# UserPromptSubmit. Running the current setup must REMOVE it (otherwise both
# reminders fire — the user observed this as duplicate system-reminders).
FAKE_HOME="$SANDBOX/home_remind_migrate"
mkdir -p "$FAKE_HOME/.claude"
cat > "$FAKE_HOME/.claude/settings.json" << 'EOF'
{
  "hooks": {
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "echo 'End response with: <!-- NTFY: task | outcome -->'",
            "timeout": 5
          }
        ]
      }
    ]
  }
}
EOF
run_setup --topic migrate-remind-2b --token tk_migrate2 >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_not_contains "v1.1 echo reminder is removed" "$settings_content" "End response with:"
assert_contains "v1.3 sentinel reminder is present" "$settings_content" "claude-ntfy-reminder"
ups_count=$(python3 -c "
import json
s = json.load(open('$FAKE_HOME/.claude/settings.json'))
print(len(s.get('hooks', {}).get('UserPromptSubmit', [])))
")
assert_eq "UserPromptSubmit has exactly one entry after migration" "1" "$ups_count"

section "UserPromptSubmit reminder migrates v1.2 printf-without-sentinel hook"

# v1.2 shipped the printf reminder but without a sentinel, so re-running from
# v1.2 would previously duplicate it. The stable phrase "Reminder for the
# notification hook" lets us recognise and replace it.
FAKE_HOME="$SANDBOX/home_remind_migrate_v12"
mkdir -p "$FAKE_HOME/.claude"
cat > "$FAKE_HOME/.claude/settings.json" << 'EOF'
{
  "hooks": {
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "printf '%s' '{\"hookSpecificOutput\":{\"hookEventName\":\"UserPromptSubmit\",\"additionalContext\":\"Reminder for the notification hook: end your response with a marker\"}}'",
            "timeout": 5
          }
        ]
      }
    ]
  }
}
EOF
run_setup --topic migrate-v12-4d --token tk_migv124 >/dev/null
ups_count_v12=$(python3 -c "
import json
s = json.load(open('$FAKE_HOME/.claude/settings.json'))
print(len(s.get('hooks', {}).get('UserPromptSubmit', [])))
")
assert_eq "v1.2 printf hook replaced, not duplicated" "1" "$ups_count_v12"
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "remaining entry carries v1.3 sentinel" "$settings_content" "claude-ntfy-reminder"

section "UserPromptSubmit --no-remind removes existing reminder"

# Pre-seed the reminder, then re-run with --no-remind. The reminder must be
# gone (previously broken: is_ntfy_hook() didn't match the reminder command).
FAKE_HOME="$SANDBOX/home_remind_off_existing"
mkdir -p "$FAKE_HOME"
run_setup --topic remind-off-3c --token tk_off3 >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "reminder initially present" "$settings_content" "claude-ntfy-reminder"
run_setup --topic remind-off-3c --token tk_off3 --no-remind >/dev/null
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_not_contains "reminder removed by --no-remind" "$settings_content" "claude-ntfy-reminder"
assert_not_contains "no UserPromptSubmit key after --no-remind" "$settings_content" '"UserPromptSubmit"'

section "Marker regex rejects template/placeholder captures"

# Assistant text quoting the marker format (e.g. in meta-discussions) must NOT
# be parsed as a real marker — otherwise the notification shows "Task / Outcome".
ts_old=$(ts_ago 60)

# 1) Literal "task | outcome" placeholder
transcript=$(make_transcript "tpl_placeholder.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"explain the hook\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Read\",\"input\":{}},{\"type\":\"text\",\"text\":\"The format is <!-- NTFY: task | outcome --> and nothing more.\"}]}}")
output=$(run_python_hook "$transcript" 5)
assert_contains "placeholder marker triggers fallback" "$output" "USED_FALLBACK:True"
assert_not_contains "title does not say 'Outcome'" "$output" "TITLE:Done: .* - Outcome"
assert_not_contains "body does not show placeholder task" "$output" "📋 Task"

# 2) Reminder hook's full template phrase
transcript=$(make_transcript "tpl_reminder.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"explain the reminder\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Read\",\"input\":{}},{\"type\":\"text\",\"text\":\"The reminder says <!-- NTFY: 3-6 word task | concrete outcome (files changed, counts, command names) -->.\"}]}}")
output=$(run_python_hook "$transcript" 5)
assert_contains "reminder-template marker triggers fallback" "$output" "USED_FALLBACK:True"

# 3) Mixed: example FIRST, real marker LAST — real marker wins
transcript=$(make_transcript "tpl_real_wins.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"fix stuff and explain format\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"Format is <!-- NTFY: task | outcome -->, example in context.\"}]}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"Shipped. <!-- NTFY: fix stuff | Edited foo.ts:42, added null check -->\"}]}}")
output=$(run_python_hook "$transcript" 5)
assert_contains "real marker wins over earlier template" "$output" "HAD_MARKER:True"
assert_contains "real outcome used in title" "$output" "Edited foo.ts:42"

# 4) Mixed: real marker FIRST, template LAST — real marker still wins (not overwritten)
transcript=$(make_transcript "tpl_no_regress.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"fix it\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"<!-- NTFY: fix bug | Edited auth.ts:99, added null guard -->\"}]}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"PS: format is <!-- NTFY: task | outcome -->.\"}]}}")
output=$(run_python_hook "$transcript" 5)
assert_contains "template after real does not overwrite" "$output" "HAD_MARKER:True"
assert_contains "real outcome survives" "$output" "Edited auth.ts:99"

# ════════════════════════════════════════════════════════════════════
# PART 19: SMARTER FALLBACK — outcome from Edit/Write tool usage
# ════════════════════════════════════════════════════════════════════
section "Python — fallback synthesises outcome from edited files"

# 19a: Edit + Write tool usage with file_path inputs → "Touched N files: ..."
ts_old=$(ts_ago 60)
transcript=$(make_transcript "fallback_edits.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"do various things\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/src/auth.ts\"}},{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/src/auth.ts\"}},{\"type\":\"tool_use\",\"name\":\"Write\",\"input\":{\"file_path\":\"/repo/tests/auth.test.ts\"}},{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "outcome lists touched files" "$output" "Touched 2 files: auth.ts, auth.test.ts"
assert_contains "title leads with outcome (Done: prefix, not generic)" "$output" "TITLE:Done:"
assert_contains "title contains touched-file summary" "$output" "Touched 2 files"
assert_not_contains "fallback no longer echoes user prompt as task" "$output" "📋 Do various things"

# 19b: >3 files → 3 shown plus "(+N more)"
transcript=$(make_transcript "fallback_many.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"refactor everything\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/a.ts\"}},{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/b.ts\"}},{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/c.ts\"}},{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/d.ts\"}},{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/e.ts\"}},{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "shows first 3 file basenames" "$output" "a.ts, b.ts, c.ts"
assert_contains "shows +N more for extras" "$output" "(+2 more)"
assert_contains "noun is plural" "$output" "Touched 5 files"

# 19c: Single file → singular noun
transcript=$(make_transcript "fallback_one.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"tweak readme\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/README.md\"}},{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "singular file noun" "$output" "Touched 1 file: README.md"

# 19d: No Edit/Write but Bash → "Ran N commands (desc)"
transcript=$(make_transcript "fallback_bash.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"check the build\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"description\":\"Run unit tests\",\"command\":\"npm test\"}},{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"npm run lint\"}},{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "outcome shows ran N commands" "$output" "Ran 2 commands"
assert_contains "outcome includes first bash description" "$output" "Run unit tests"

# 19e: Single Bash → singular noun
transcript=$(make_transcript "fallback_bash_one.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"poke things\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"ls -la\"}},{\"type\":\"text\",\"text\":\"done\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "singular bash command noun" "$output" "Ran 1 command"

# 19f: No tools, no marker, no substantial assistant text → no outcome → old title kept
transcript=$(make_transcript "fallback_none.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"hello\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"hi\"}]}}")

output=$(run_python_hook "$transcript" 5)
assert_contains "no-outcome falls back to old title" "$output" "TITLE:Claude done:"
assert_contains "no-outcome shows task line" "$output" "📋 Hello"

# ════════════════════════════════════════════════════════════════════
# PART 20: SENT-LOG (~/.claude/hooks/ntfy-sent.log)
# ════════════════════════════════════════════════════════════════════
section "Sent-log: every successful send appends one JSON line"

FAKE_HOME="$SANDBOX/home_sentlog"
mkdir -p "$FAKE_HOME"
run_setup --topic sentlog-test-1k --token tk_sentlog --threshold 5 >/dev/null
HOOK="$FAKE_HOME/.claude/hooks/ntfy-notify.sh"
SENT_LOG="$FAKE_HOME/.claude/hooks/ntfy-sent.log"

# Drive the real hook against a one-shot http.server on a free localhost port.
# Using BaseHTTPRequestHandler.handle_request keeps connection lifecycle correct
# (proper HTTP framing) so urllib's POST completes cleanly and the hook proceeds
# to append to the sent-log.
ts_old=$(ts_ago 60)
transcript=$(make_transcript "sentlog.jsonl" \
  "{\"type\":\"user\",\"userType\":\"external\",\"timestamp\":\"$ts_old\",\"message\":{\"content\":\"do the thing\"}}" \
  "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"/repo/x.ts\"}},{\"type\":\"text\",\"text\":\"<!-- NTFY: cleanup x.ts | Edited x.ts in src and removed dead code -->\"}]}}")

start_oneshot_listener() {
  local var_name="$1"
  local port
  port=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1]); s.close()")
  python3 -c "
from http.server import HTTPServer, BaseHTTPRequestHandler
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            n = int(self.headers.get('Content-Length','0'))
            self.rfile.read(n)
        except Exception: pass
        self.send_response(200); self.send_header('Content-Length','0'); self.end_headers()
    def log_message(self,*a,**k): pass
HTTPServer(('127.0.0.1', $port), H).handle_request()
" &
  printf -v "$var_name" "%s" "$port"
  LISTENER_PID=$!
  # Brief moment for bind() to complete
  sleep 0.2
}

start_oneshot_listener PORT

# Override the server for this run
cat > "$FAKE_HOME/.claude/hooks/ntfy-config.env" <<EOF
NTFY_TOPIC=sentlog-test-1k
NTFY_TOKEN=tk_sentlog
NTFY_THRESHOLD=5
NTFY_SERVER=http://127.0.0.1:$PORT
EOF
chmod 600 "$FAKE_HOME/.claude/hooks/ntfy-config.env"

set +e
echo "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$transcript\",\"cwd\":\"/tmp/myproj\"}" | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null
hook_code=$?
wait "$LISTENER_PID" 2>/dev/null
set -e

assert_exit_code "hook exits 0 on successful send" "0" "$hook_code"
assert_file_exists "sent-log created on first send" "$SENT_LOG"

if [[ -f "$SENT_LOG" ]]; then
  log_line=$(head -n 1 "$SENT_LOG")
  set +e
  python3 -c "import json,sys; json.loads(sys.argv[1])" "$log_line" 2>/dev/null; vc=$?
  set -e
  assert_exit_code "sent-log line is valid JSON" "0" "$vc"
  assert_contains "log has event field" "$log_line" '"event":'
  assert_contains "log has Stop event type" "$log_line" '"Stop"'
  assert_contains "log has project field" "$log_line" '"project":'
  assert_contains "log has duration_s" "$log_line" '"duration_s":'
  assert_contains "log has title" "$log_line" '"title":'
  assert_contains "log has body" "$log_line" '"body":'
  assert_contains "log records had_marker=true for Stop event" "$log_line" '"had_marker": true'
  assert_contains "log records used_fallback=false for Stop event" "$log_line" '"used_fallback": false'
fi

# Second send → log appended (not overwritten)
start_oneshot_listener PORT2
sed -i "s|NTFY_SERVER=.*|NTFY_SERVER=http://127.0.0.1:$PORT2|" "$FAKE_HOME/.claude/hooks/ntfy-config.env"
set +e
echo "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$transcript\",\"cwd\":\"/tmp/myproj\"}" | HOME="$FAKE_HOME" bash "$HOOK" 2>/dev/null
wait "$LISTENER_PID" 2>/dev/null
set -e

line_count=$(wc -l < "$SENT_LOG" | tr -d ' ')
assert_eq "sent-log appended (now 2 lines)" "2" "$line_count"

# ════════════════════════════════════════════════════════════════════
# PART 21: --trim-log FLAG
# ════════════════════════════════════════════════════════════════════
section "--trim-log: trims sent-log to last N lines"

FAKE_HOME="$SANDBOX/home_trim"
mkdir -p "$FAKE_HOME/.claude/hooks"

# No log file yet → graceful no-op
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --trim-log 100 2>&1)
assert_contains "trim-log no-op when no log" "$output" "nothing to trim"

# Pre-populate a 50-line log
TLOG="$FAKE_HOME/.claude/hooks/ntfy-sent.log"
for i in $(seq 1 50); do
  echo "{\"i\":$i}" >> "$TLOG"
done

# Trim to last 10
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --trim-log 10 2>&1)
assert_contains "trim-log reports before/after" "$output" "50 → 10 lines"
line_count=$(wc -l < "$TLOG" | tr -d ' ')
assert_eq "log trimmed to 10 lines" "10" "$line_count"
first_kept=$(head -n 1 "$TLOG")
last_kept=$(tail -n 1 "$TLOG")
assert_eq "kept the LAST 10 entries (first kept is i=41)" '{"i":41}' "$first_kept"
assert_eq "kept the LAST 10 entries (last kept is i=50)" '{"i":50}' "$last_kept"

# Default value (no N) → 1000
for i in $(seq 1 5); do
  echo "{\"i\":extra-$i}" >> "$TLOG"
done
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --trim-log 2>&1)
assert_contains "default trim keeps everything if under 1000" "$output" "15 → 15 lines"

# --trim-log doesn't require --topic/--token
set +e
HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --trim-log 100 >/dev/null 2>&1; code=$?
set -e
assert_exit_code "--trim-log alone exits 0" "0" "$code"

# ════════════════════════════════════════════════════════════════════
# PART 22: --uninstall FLAG
# ════════════════════════════════════════════════════════════════════
section "--uninstall: removes all installed artifacts"

FAKE_HOME="$SANDBOX/home_uninstall"
mkdir -p "$FAKE_HOME"

# Fresh install first
run_setup --topic uninstall-topic-7q3 --token tk_uninst >/dev/null

# Pre-populate a sent-log line so we verify it gets removed too
echo '{"ts":"2026-04-23T00:00:00","title":"test"}' >> "$FAKE_HOME/.claude/hooks/ntfy-sent.log"

# Sanity: install artifacts present
assert_file_exists "pre-uninstall: config exists" "$FAKE_HOME/.claude/hooks/ntfy-config.env"
assert_file_exists "pre-uninstall: hook script exists" "$FAKE_HOME/.claude/hooks/ntfy-notify.sh"
assert_file_exists "pre-uninstall: sent-log exists" "$FAKE_HOME/.claude/hooks/ntfy-sent.log"

# Run --uninstall --yes
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --uninstall --yes </dev/null 2>&1); code=$?
assert_exit_code "--uninstall --yes exits 0" "0" "$code"
assert_contains "reports removal summary" "$output" "Uninstall complete"

# Files gone
assert_file_not_exists "config removed" "$FAKE_HOME/.claude/hooks/ntfy-config.env"
assert_file_not_exists "hook script removed" "$FAKE_HOME/.claude/hooks/ntfy-notify.sh"
assert_file_not_exists "sent-log removed" "$FAKE_HOME/.claude/hooks/ntfy-sent.log"

# settings.json no longer mentions ntfy-notify.sh
if [[ -f "$FAKE_HOME/.claude/settings.json" ]]; then
  settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
  assert_not_contains "settings.json has no ntfy entry" "$settings_content" "ntfy-notify.sh"
  assert_not_contains "settings.json has no reminder sentinel" "$settings_content" "claude-ntfy-reminder"
fi

# CLAUDE.md NTFY block removed
claude_md=$(cat "$FAKE_HOME/.claude/CLAUDE.md")
assert_not_contains "CLAUDE.md has no BEGIN marker" "$claude_md" "# BEGIN NTFY HOOK"
assert_not_contains "CLAUDE.md has no END marker" "$claude_md" "# END NTFY HOOK"

# --uninstall does not require --topic/--token
set +e
HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --uninstall --yes </dev/null >/dev/null 2>&1; code=$?
set -e
assert_exit_code "--uninstall alone exits 0" "0" "$code"

# Fresh home (nothing installed) → should be a no-op, not an error
FAKE_HOME="$SANDBOX/home_uninstall_empty"
mkdir -p "$FAKE_HOME"
output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --uninstall --yes </dev/null 2>&1); code=$?
assert_exit_code "--uninstall on fresh home exits 0" "0" "$code"
assert_contains "fresh home reports nothing to remove" "$output" "not installed"

# ════════════════════════════════════════════════════════════════════
# PART 23: --uninstall preserves unrelated hooks and CLAUDE.md content
# ════════════════════════════════════════════════════════════════════
section "--uninstall: preserves unrelated settings and CLAUDE.md content"

FAKE_HOME="$SANDBOX/home_uninstall_merge"
mkdir -p "$FAKE_HOME/.claude"

# Pre-populate settings.json with an unrelated hook
cat > "$FAKE_HOME/.claude/settings.json" << 'EOF'
{
  "apiProvider": "anthropic",
  "hooks": {
    "Stop": [
      {
        "hooks": [
          { "type": "command", "command": "/usr/bin/my-other-hook.sh", "timeout": 10 }
        ]
      }
    ]
  }
}
EOF

# Pre-populate CLAUDE.md with user content
cat > "$FAKE_HOME/.claude/CLAUDE.md" << 'EOF'
# My Instructions

These are my personal Claude instructions.
EOF

# Install
run_setup --topic unmerge-topic-9j2 --token tk_unmerge >/dev/null

# Uninstall
HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --uninstall --yes </dev/null >/dev/null 2>&1

# Unrelated hook preserved
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "preserves unrelated hook after uninstall" "$settings_content" "my-other-hook.sh"
assert_contains "preserves apiProvider after uninstall" "$settings_content" "apiProvider"
assert_not_contains "drops ntfy entry on uninstall" "$settings_content" "ntfy-notify.sh"

# User's CLAUDE.md content preserved
claude_md=$(cat "$FAKE_HOME/.claude/CLAUDE.md")
assert_contains "preserves user CLAUDE.md heading" "$claude_md" "My Instructions"
assert_contains "preserves user CLAUDE.md body" "$claude_md" "personal Claude instructions"
assert_not_contains "NTFY block removed from CLAUDE.md" "$claude_md" "# BEGIN NTFY HOOK"

# ════════════════════════════════════════════════════════════════════
# PART 24: --uninstall cleanly removes reminder entry too
# ════════════════════════════════════════════════════════════════════
section "--uninstall: strips reminder hook entry"

FAKE_HOME="$SANDBOX/home_uninstall_reminder"
mkdir -p "$FAKE_HOME"

run_setup --topic reminder-topic-5k8 --token tk_reminder >/dev/null

# Confirm reminder sentinel is present
settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
assert_contains "pre-uninstall: reminder sentinel present" "$settings_content" "claude-ntfy-reminder"

HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --uninstall --yes </dev/null >/dev/null 2>&1

if [[ -f "$FAKE_HOME/.claude/settings.json" ]]; then
  settings_content=$(cat "$FAKE_HOME/.claude/settings.json")
  assert_not_contains "reminder sentinel removed" "$settings_content" "claude-ntfy-reminder"
  assert_not_contains "UserPromptSubmit ntfy entry removed" "$settings_content" "ntfy-notify.sh"
fi

# ════════════════════════════════════════════════════════════════════
# PART 25: --uninstall flag shows up in --help
# ════════════════════════════════════════════════════════════════════
section "--help lists new flags"

output=$(HOME="$FAKE_HOME" bash "$SETUP_SCRIPT" --help 2>&1)
assert_contains "--help lists --uninstall" "$output" "--uninstall"
assert_contains "--help lists --yes" "$output" "--yes"

# ════════════════════════════════════════════════════════════════════
# SUMMARY
# ════════════════════════════════════════════════════════════════════
echo ""
echo "════════════════════════════════════════════════"
printf "Tests: %d passed, %d failed, %d total\n" "$TESTS_PASSED" "$TESTS_FAILED" "$TESTS_RUN"
echo "════════════════════════════════════════════════"

if [[ $TESTS_FAILED -gt 0 ]]; then
  printf "\nFailures:%b\n" "$FAILURES"
  exit 1
else
  echo "All tests passed!"
  exit 0
fi
