#!/usr/bin/env bash
# install.sh tests. Run from the dotfiles root: bash tests/test_install.sh
#
# Installs into a temp dir via CLAUDE_DOTFILES_TARGET, with
# CLAUDE_DOTFILES_SKIP_TOOLS=1 so nothing on this machine (jq, uv, nbstripout,
# global git config) is touched. Covers the prune step: the four managed dirs
# must mirror the repo, and everything else under the target must survive.
#
# No `find` or `sort` here: both are EDR-blocked on some corporate machines
# (see README → "When uv is blocked"). Glob loops only.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0; SKIP=0
TMPDIR_BASE="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BASE"' EXIT

if [[ -t 1 ]]; then
  G='\033[0;32m'; R='\033[0;31m'; Y='\033[0;33m'; N='\033[0m'
else
  G=''; R=''; Y=''; N=''
fi
ok()   { printf "  ${G}PASS${N}  %s\n" "$1"; ((PASS++)) || true; }
fail() { printf "  ${R}FAIL${N}  %s\n" "$1"; ((FAIL++)) || true; }
skip() { printf "  ${Y}SKIP${N}  %s\n" "$1"; ((SKIP++)) || true; }
section() { printf "\n=== %s ===\n" "$1"; }

# Run the installer against $1; stdout+stderr captured into $2.
# Extra arguments are passed through to install.sh.
run_install() {
  local target="$1" logfile="$2"; shift 2
  CLAUDE_DOTFILES_TARGET="$target" CLAUDE_DOTFILES_SKIP_TOOLS=1 \
    bash "$ROOT/install.sh" "$@" >"$logfile" 2>&1
}

assert_absent() { [[ ! -e "$1" && ! -L "$1" ]] && ok "$2" || fail "$2 — still exists: $1"; }
assert_present() { [[ -e "$1" ]] && ok "$2" || fail "$2 — missing: $1"; }
assert_log_has() { grep -qF -- "$1" "$2" && ok "$3" || fail "$3 — log lacked '$1'"; }

# ── managed target: prune + install ──────────────────────────────────────────
section "prune stale entries from the four managed dirs"
T="$TMPDIR_BASE/managed/.claude"
mkdir -p "$T/hooks" "$T/commands" "$T/skills/stale-skill" "$T/output-styles" \
         "$T/projects/x" "$T/plans" "$T/backups"
touch "$T/.managed-by-dotfiles"
echo "stray" > "$T/hooks/stray.py"
echo "keep"  > "$T/hooks/.keep"
echo "stray" > "$T/commands/stray.md"
echo "stray" > "$T/skills/stale-skill/SKILL.md"
echo "stray" > "$T/output-styles/stray.md"
echo "user notes"      > "$T/projects/x/notes.md"
echo "a plan"          > "$T/plans/p.md"
echo "{\"t\":1}"       > "$T/backups/b.jsonl"
echo "{\"local\":true}" > "$T/settings.local.json"

# Record each repo hook's executable bit, to check install leaves them alone.
# `-x` rather than a mode string: stat flags differ between GNU and BSD.
hook_modes() {
  local h out=""
  for h in "$ROOT/hooks/"*; do
    [[ -f "$h" ]] || continue
    [[ -x "$h" ]] && out+="x " || out+="- "
  done
  echo "$out"
}
MODES_BEFORE=$(hook_modes)

LOG="$TMPDIR_BASE/install-1.log"
if run_install "$T" "$LOG"; then
  ok "install.sh exits 0 on a managed target"
else
  fail "install.sh failed (see below)"; cat "$LOG"
fi

assert_absent "$T/hooks/stray.py"              "prunes a hook the repo does not ship"
assert_absent "$T/hooks/.keep"                 "prunes dotfiles too"
assert_absent "$T/commands/stray.md"           "prunes a command the repo does not ship"
assert_absent "$T/skills/stale-skill"          "prunes a skill directory the repo does not ship"
assert_absent "$T/output-styles/stray.md"      "prunes an output style the repo does not ship"
assert_log_has "Pruned hook: stray.py"         "$LOG" "logs the pruned hook"
assert_log_has "Pruned skill: stale-skill"     "$LOG" "logs the pruned skill"
assert_log_has "Pruned command: stray.md"      "$LOG" "logs the pruned command"
assert_log_has "Pruned output style: stray.md" "$LOG" "logs the pruned output style"

section "repo files are not modified"
# install.sh chmods copied hooks; through a symlink that would flip the bit
# on the repo's own file and leave the working tree dirty after every run.
[[ "$(hook_modes)" == "$MODES_BEFORE" ]] && ok "repo hook modes unchanged by install" \
  || fail "install changed the executable bit on repo hooks"

section "every repo entry is installed"
missing=0; count=0
for dir in hooks commands skills output-styles; do
  for src in "$ROOT/$dir"/*; do
    [[ -e "$src" ]] || continue
    count=$((count + 1))
    name=$(basename "$src")
    if [[ ! -e "$T/$dir/$name" ]]; then
      fail "$dir/$name not installed"; missing=1
    fi
  done
done
if [[ "$count" -eq 0 ]]; then
  fail "found no repo entries to check, so this test proved nothing"
elif [[ "$missing" -eq 0 ]]; then
  ok "all $count repo entries present in the target"
fi
assert_present "$T/settings.json" "settings.json installed"
assert_present "$T/CLAUDE.md"     "CLAUDE.md installed"
assert_present "$T/skills/domain-modeling/SKILL.md" "skill directories are installed with their contents"

section "unmanaged state survives"
[[ "$(cat "$T/projects/x/notes.md")" == "user notes" ]] && ok "projects/ untouched" || fail "projects/ changed"
[[ "$(cat "$T/plans/p.md")" == "a plan" ]]              && ok "plans/ untouched"    || fail "plans/ changed"
[[ "$(cat "$T/backups/b.jsonl")" == '{"t":1}' ]]         && ok "backups/ untouched"  || fail "backups/ changed"
[[ "$(cat "$T/settings.local.json")" == '{"local":true}' ]] && ok "settings.local.json untouched" || fail "settings.local.json changed"
stray_backup=0
for b in "$TMPDIR_BASE/managed/.claude.backup."*; do
  [[ -e "$b" ]] && stray_backup=1
done
[[ "$stray_backup" -eq 0 ]] && ok "no backup made when the marker is present" || fail "a backup was made despite the marker"

section "second run is idempotent"
LOG2="$TMPDIR_BASE/install-2.log"
if run_install "$T" "$LOG2"; then
  ok "install.sh exits 0 on re-run"
else
  fail "install.sh failed on re-run"; cat "$LOG2"
fi
if grep -q "Pruned" "$LOG2"; then
  fail "re-run pruned something: $(grep Pruned "$LOG2" | tr '\n' ' ')"
else
  ok "re-run prunes nothing"
fi

# ── local edits to a copied settings.json ─────────────────────────────────────
# Claude Code writes some settings into ~/.claude/settings.json itself (allow
# rules you approve, /model effort). Where install copied the file, a re-run
# must not overwrite those edits without being told to.
section "local edits to a copied settings.json stop the install"
STAMP="$T/.settings-installed-by-dotfiles.json"
if [[ -L "$T/settings.json" ]]; then
  skip "settings.json is a symlink here: local edits land in the repo, nothing to protect"
else
  same_content() { [[ "$(cat "$1")" == "$(cat "$2")" ]]; }
  assert_present "$STAMP" "install records the settings.json it copied"

  LOCAL='{"permissions":{"allow":["mcp__example__local_rule"]}}'
  echo "$LOCAL" > "$T/settings.json"
  LOG5="$TMPDIR_BASE/install-5.log"
  if run_install "$T" "$LOG5"; then
    fail "install.sh exited 0 although settings.json had local edits"
  else
    ok "install.sh stops when settings.json has local edits"
  fi
  [[ "$(cat "$T/settings.json")" == "$LOCAL" ]] && ok "the locally edited settings.json is kept" \
    || fail "the locally edited settings.json was overwritten"
  assert_log_has "mcp__example__local_rule" "$LOG5" "the log shows the local edit"
  assert_log_has "CLAUDE_DOTFILES_OVERWRITE_SETTINGS=1" "$LOG5" "the log names the override"
  assert_log_has "--keep-settings" "$LOG5" "the log names --keep-settings"

  # --keep-settings installs everything else and leaves settings.json alone.
  STAMP_BEFORE="$(cat "$STAMP")"
  rm -f "$T/CLAUDE.md"
  LOG11="$TMPDIR_BASE/install-11.log"
  if run_install "$T" "$LOG11" --keep-settings; then
    ok "install.sh --keep-settings proceeds despite local edits"
  else
    fail "install.sh --keep-settings failed"; cat "$LOG11"
  fi
  [[ "$(cat "$T/settings.json")" == "$LOCAL" ]] && ok "--keep-settings leaves settings.json untouched" \
    || fail "--keep-settings changed settings.json"
  [[ "$(cat "$STAMP")" == "$STAMP_BEFORE" ]] && ok "--keep-settings leaves the record untouched" \
    || fail "--keep-settings changed the record"
  assert_present "$T/CLAUDE.md" "--keep-settings still installs the rest"

  # Without a record from an earlier install, compare with the repo copy instead.
  rm -f "$STAMP"
  if run_install "$T" "$TMPDIR_BASE/install-6.log"; then
    fail "install.sh exited 0 on an old install whose settings.json differs from the repo"
  else
    ok "install.sh stops on an old install whose settings.json differs from the repo"
  fi

  LOG7="$TMPDIR_BASE/install-7.log"
  if CLAUDE_DOTFILES_OVERWRITE_SETTINGS=1 run_install "$T" "$LOG7"; then
    ok "install.sh overwrites local edits when told to"
  else
    fail "install.sh failed with CLAUDE_DOTFILES_OVERWRITE_SETTINGS=1"; cat "$LOG7"
  fi
  same_content "$T/settings.json" "$ROOT/settings.json" && ok "settings.json now matches the repo" \
    || fail "settings.json does not match the repo after the override"
  same_content "$STAMP" "$ROOT/settings.json" && ok "the record matches what was copied" \
    || fail "the record does not match the copied settings.json"

  # The repo changed since the last install, but nobody edited the live file:
  # the live file still matches the record, so install updates it.
  echo '{"older":"repo version"}' > "$STAMP"
  echo '{"older":"repo version"}' > "$T/settings.json"
  if run_install "$T" "$TMPDIR_BASE/install-8.log"; then
    ok "install.sh updates a settings.json nobody edited"
  else
    fail "install.sh stopped although settings.json matched the last install"; cat "$TMPDIR_BASE/install-8.log"
  fi
  same_content "$T/settings.json" "$ROOT/settings.json" && ok "settings.json updated to the repo version" \
    || fail "settings.json not updated to the repo version"

  # Claude Code rewrites the file in its own layout; same content is no edit.
  if command -v jq >/dev/null 2>&1; then
    jq -c . "$ROOT/settings.json" > "$T/settings.json"
    if run_install "$T" "$TMPDIR_BASE/install-10.log"; then
      ok "install.sh proceeds when settings.json differs only in layout"
    else
      fail "install.sh stopped on a layout-only difference"; cat "$TMPDIR_BASE/install-10.log"
    fi
  else
    skip "jq not in PATH — layout-only comparison not tested"
  fi

  # The local edits were carried into the repo: nothing would be lost.
  echo '{"older":"repo version"}' > "$STAMP"
  if run_install "$T" "$TMPDIR_BASE/install-9.log"; then
    ok "install.sh proceeds when settings.json already matches the repo"
  else
    fail "install.sh stopped although settings.json matched the repo"; cat "$TMPDIR_BASE/install-9.log"
  fi
fi

section "--keep-settings still installs a missing settings.json"
K="$TMPDIR_BASE/keep/.claude"
mkdir -p "$K"; touch "$K/.managed-by-dotfiles"
run_install "$K" "$TMPDIR_BASE/install-12.log" --keep-settings \
  || fail "install.sh --keep-settings failed on a target without settings.json"
assert_present "$K/settings.json" "settings.json installed when none existed"

section "unknown arguments are rejected"
if run_install "$K" "$TMPDIR_BASE/install-13.log" --bogus; then
  fail "install.sh accepted an unknown argument"
else
  ok "install.sh rejects an unknown argument"
fi

# ── symlink safety ────────────────────────────────────────────────────────────
section "pruning a symlinked entry never follows it into the repo"
S="$TMPDIR_BASE/symlink/.claude"
mkdir -p "$S/skills"; touch "$S/.managed-by-dotfiles"
if ln -s "$ROOT/skills/domain-modeling" "$S/skills/gone" 2>/dev/null; then
  run_install "$S" "$TMPDIR_BASE/install-3.log" || fail "install.sh failed on symlink target"
  assert_absent  "$S/skills/gone"          "stale symlink removed"
  assert_present "$ROOT/skills/domain-modeling/SKILL.md" "symlink target in the repo untouched"
else
  skip "symlinks unavailable here (Windows without Developer Mode) — symlink prune test skipped"
fi

# ── unmanaged target: backup first ────────────────────────────────────────────
section "an unmanaged target is backed up before install"
U="$TMPDIR_BASE/unmanaged/.claude"
mkdir -p "$U/hooks"
echo "precious" > "$U/hooks/mine.sh"
run_install "$U" "$TMPDIR_BASE/install-4.log" || fail "install.sh failed on unmanaged target"
backup_found=0
for b in "$TMPDIR_BASE/unmanaged/.claude.backup."*; do
  [[ -d "$b" ]] || continue
  backup_found=1
  [[ "$(cat "$b/hooks/mine.sh")" == "precious" ]] && ok "backup holds the original content" || fail "backup lacks original content"
done
[[ "$backup_found" -eq 1 ]] && ok "backup directory created" || fail "no .claude.backup.* created"
assert_absent  "$U/hooks/mine.sh"          "unmanaged hook pruned from the live target after backup"
assert_present "$U/.managed-by-dotfiles"   "target marked as managed afterwards"

# ── summary ───────────────────────────────────────────────────────────────────
printf "\n──────────────────────────────────────────────────\n"
printf "Results: %d passed, %d failed, %d skipped\n" "$PASS" "$FAIL" "$SKIP"
[[ "$FAIL" -eq 0 ]]
