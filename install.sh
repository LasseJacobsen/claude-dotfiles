#!/usr/bin/env bash
# One-shot setup: links or copies this dotfiles repo into ~/.claude.
# Re-run to update hooks after changes. Safe to run multiple times.
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
# Both overrides exist for tests/test_install.sh, which installs into a temp
# dir and must not touch this machine's tools or global git config.
TARGET="${CLAUDE_DOTFILES_TARGET:-$HOME/.claude}"
SKIP_TOOLS="${CLAUDE_DOTFILES_SKIP_TOOLS:-0}"

log() { printf '[claude-dotfiles] %s\n' "$*"; }

# --keep-settings: install everything else, but leave an existing
# ~/.claude/settings.json exactly as it is (no check, no overwrite).
KEEP_SETTINGS=0
for arg in "$@"; do
  case "$arg" in
    --keep-settings) KEEP_SETTINGS=1 ;;
    -h|--help)
      echo "Usage: bash install.sh [--keep-settings]"
      echo "  --keep-settings  install everything except settings.json; an existing"
      echo "                   ~/.claude/settings.json is left untouched"
      exit 0 ;;
    *) log "Unknown argument: $arg (try --help)"; exit 2 ;;
  esac
done

# Claude Code writes some settings into ~/.claude/settings.json itself: allow
# rules you approve, /model effort. Where install copied that file (no symlink),
# a re-run would overwrite those edits. Each install records what it copied in
# SETTINGS_RECORD. If the live file matches neither that record nor the repo, it
# was changed locally: stop before touching anything and show the change.
SETTINGS="$TARGET/settings.json"
SETTINGS_RECORD="$TARGET/.settings-installed-by-dotfiles.json"
# Compare JSON content, not layout: Claude Code rewrites the file in its own
# key order and indentation. Without jq (installed further down), compare text.
normalized_json() {
  if command -v jq >/dev/null 2>&1 && jq -S . "$1" 2>/dev/null; then return; fi
  cat "$1"
}
same_content() { [[ -f "$1" && -f "$2" && "$(normalized_json "$1")" == "$(normalized_json "$2")" ]]; }

if [[ -f "$TARGET/.managed-by-dotfiles" && -f "$SETTINGS" && ! -L "$SETTINGS" \
      && "${CLAUDE_DOTFILES_OVERWRITE_SETTINGS:-0}" != 1 && "$KEEP_SETTINGS" != 1 ]] \
   && ! same_content "$SETTINGS" "$REPO/settings.json" \
   && ! same_content "$SETTINGS" "$SETTINGS_RECORD"; then
  # An install from before the record existed: compare with the repo instead.
  compared_to="$SETTINGS_RECORD"
  [[ -f "$compared_to" ]] || compared_to="$REPO/settings.json"
  log "Stopped: $SETTINGS has changes that did not come from this repo"
  log "  (Claude Code writes approved allow rules and /model effort there)."
  log "  Differences from $compared_to:"
  diff -u --label "$compared_to" --label "$SETTINGS" \
    <(normalized_json "$compared_to") <(normalized_json "$SETTINGS") || true
  log "  Nothing was installed. Copy the changes you want to keep into"
  log "  $REPO/settings.json, then re-run. To install everything else and"
  log "  leave settings.json as it is:"
  log "  bash install.sh --keep-settings"
  log "  To replace the file anyway:"
  log "  CLAUDE_DOTFILES_OVERWRITE_SETTINGS=1 bash install.sh"
  exit 1
fi

UV_OK=false
if [[ "$SKIP_TOOLS" != 1 ]]; then
# jq is required by several hooks for JSON parsing. Install jq first so a
# user missing both jq and uv gets jq automatically before we abort on uv.
# Claude Code bundles jq so hooks work in sessions; install here for 'make test' in the shell.
if ! command -v jq >/dev/null 2>&1; then
  log "jq not found — attempting to install..."
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
      if command -v winget >/dev/null 2>&1; then
        winget install --id jqlang.jq -e \
          --accept-source-agreements --accept-package-agreements --silent 2>/dev/null \
          && log "jq installed via winget" \
          || log "Warning: winget install failed — run manually: winget install jqlang.jq"
      else
        log "Warning: winget not found. Install jq: choco install jq  |  scoop install jq"
      fi
      ;;
    Darwin)
      if command -v brew >/dev/null 2>&1; then
        brew install jq 2>/dev/null && log "jq installed via brew" \
          || log "Warning: brew install jq failed — run manually: brew install jq"
      else
        log "Warning: Homebrew not found. Install jq: https://jqlang.github.io/jq/download/"
      fi
      ;;
    *)
      if command -v apt-get >/dev/null 2>&1; then
        sudo apt-get install -y jq 2>/dev/null && log "jq installed via apt-get" \
          || log "Warning: apt-get install jq failed"
      elif command -v yum >/dev/null 2>&1; then
        sudo yum install -y jq 2>/dev/null && log "jq installed via yum" \
          || log "Warning: yum install jq failed"
      else
        log "Warning: could not detect package manager. Install jq manually."
      fi
      ;;
  esac
  command -v jq >/dev/null 2>&1 \
    || log "Note: jq unavailable in this shell — hooks work in Claude Code (jq is bundled); 'make test' will skip jq-dependent tests."
fi

# uv powers the nbstripout git filter.
# Probe whether uv can actually RUN — not just whether it's on PATH. On
# locked-down corporate machines, application-control/EDR can block uv.exe from
# executing (the same class of block that hits find.exe and whoami.exe) even
# though uv is installed and owned by the user. When that happens we degrade:
# install the uv-independent core and skip the uv-dependent extras with one
# clear message instead of confusing failures.
if command -v uv >/dev/null 2>&1; then
  if uv --version >/dev/null 2>&1; then
    UV_OK=true
  else
    log "Warning: uv is installed ($(command -v uv)) but cannot be executed —"
    log "  your machine's application-control/EDR policy is blocking it. The"
    log "  nbstripout git filter will be SKIPPED; everything else installs"
    log "  normally and works without uv. To enable it, ask IT to allowlist"
    log "  uv.exe and uvx.exe. See README → 'When uv is blocked'."
  fi
else
  log "Warning: uv not found — the nbstripout git filter will be skipped."
  log "  Install uv (https://github.com/astral-sh/uv) and re-run install.sh."
fi
fi  # SKIP_TOOLS

# Back up any pre-existing ~/.claude that wasn't created by this script.
# Abort on backup failure rather than clobber the user's settings: the
# install steps below overwrite ~/.claude in place, so a missing backup
# means lost work. cp -r (not mv) tolerates open file handles from a
# running Claude Code session; if even that fails, ask the user to retry
# from outside Claude Code.
if [[ -e "$TARGET" && ! -L "$TARGET" && ! -f "$TARGET/.managed-by-dotfiles" ]]; then
  backup="$TARGET.backup.$(date +%Y%m%d-%H%M%S)"
  log "Backing up existing $TARGET → $backup"
  if ! cp -r "$TARGET" "$backup"; then
    log "Error: backup failed. Refusing to overwrite $TARGET without one."
    log "If Claude Code is running, exit it and re-run install.sh."
    exit 1
  fi
fi

mkdir -p "$TARGET/hooks"

# Prefer a symlink (so edits in the repo show up live in ~/.claude/) and fall
# back to a copy when symlinks aren't available — Windows without Developer Mode.
link_or_copy() {
  local src="$1" dst="$2" name="$3"
  if ln -snf "$src" "$dst" 2>/dev/null; then
    log "Symlinked $name"
  else
    cp "$src" "$dst"
    log "Copied $name (symlink unavailable — re-run install.sh after changes)"
  fi
}

# Remove entries the repo no longer ships, so ~/.claude/{hooks,commands,skills,
# output-styles} mirror the repo exactly. Only those four dirs are pruned; the
# rest of ~/.claude (projects/, plans/, backups/, settings.local.json, ...) is
# Claude Code's own state. The glob has no trailing slash on purpose: `rm -rf`
# on a symlinked entry then removes the link, and never follows it into the repo.
prune_dir() {
  local src_dir="$1" dst_dir="$2" label="$3" entry name
  [[ -d "$dst_dir" ]] || return 0
  for entry in "$dst_dir"/* "$dst_dir"/.[!.]*; do
    [[ -e "$entry" || -L "$entry" ]] || continue   # unmatched glob stays literal; skip it
    name=$(basename "$entry")
    if [[ ! -e "$src_dir/$name" ]]; then
      rm -rf "$entry"
      log "Pruned $label: $name (not in repo)"
    fi
  done
}

# With --keep-settings, an existing settings.json and its record stay as they
# are; a missing one is still installed, since the hooks need it to run.
if [[ "$KEEP_SETTINGS" == 1 && ( -e "$SETTINGS" || -L "$SETTINGS" ) ]]; then
  log "Kept existing settings.json (--keep-settings)"
else
  link_or_copy "$REPO/settings.json" "$SETTINGS" "settings.json"
  # Record what was copied, for the local-edit check at the top. A symlink
  # needs no record: local edits land in the repo, where git shows them.
  if [[ -L "$SETTINGS" ]]; then
    rm -f "$SETTINGS_RECORD"
  else
    cp "$REPO/settings.json" "$SETTINGS_RECORD"
  fi
fi
link_or_copy "$REPO/CLAUDE.md"     "$TARGET/CLAUDE.md"     "CLAUDE.md"

# Hooks — symlink-or-copy each, so editing the repo updates ~/.claude live
# wherever symlinks are available.
prune_dir "$REPO/hooks" "$TARGET/hooks" "hook"
for hook in "$REPO/hooks/"*; do
  [[ -f "$hook" ]] || continue
  link_or_copy "$hook" "$TARGET/hooks/$(basename "$hook")" "hook: $(basename "$hook")"
done

# Ensure copied hooks are executable. Use a glob loop, not `find -exec`: some
# locked-down corporate machines block execution of /usr/bin/find (EDR/AppLocker
# flags `find -exec` as a risky binary). chmod is best-effort because it can be
# blocked too — and the bit is not required: Claude Code runs hooks via
# `bash <hook>.sh` (settings.json), and symlinks already inherit the repo's mode.
# Skip symlinks: chmod follows them and would change the repo's own files.
for hook in "$TARGET/hooks/"*.sh "$TARGET/hooks/"*.py; do
  [[ -e "$hook" ]] || continue          # unmatched glob stays literal; skip it
  [[ -L "$hook" ]] && continue
  chmod +x "$hook" 2>/dev/null || true  # don't abort under set -e if chmod fails/blocked
done


# Skills — replace any existing target before copying so re-runs don't nest
# (cp -r src dst/ when dst/src already exists copies into dst/src/src).
mkdir -p "$TARGET/skills"
prune_dir "$REPO/skills" "$TARGET/skills" "skill"
for skill_dir in "$REPO/skills/"*/; do
  [[ -d "$skill_dir" ]] || continue
  skill_name=$(basename "${skill_dir%/}")
  rm -rf "$TARGET/skills/$skill_name"
  if ln -snf "${skill_dir%/}" "$TARGET/skills/$skill_name" 2>/dev/null; then
    log "Symlinked skill: $skill_name"
  else
    cp -r "${skill_dir%/}" "$TARGET/skills/$skill_name"
    log "Copied skill: $skill_name"
  fi
done

# Retired dirs: the repo no longer ships commands or output styles. Prune what
# earlier installs linked there, then drop the dir if nothing else is in it.
for retired in commands:command output-styles:"output style"; do
  dir="${retired%%:*}"
  prune_dir "$REPO/$dir" "$TARGET/$dir" "${retired#*:}"
  rmdir "$TARGET/$dir" 2>/dev/null || true
done

# Seed settings.local.json from example on first run
if [[ ! -f "$TARGET/settings.local.json" && -f "$REPO/settings.local.example.json" ]]; then
  cp "$REPO/settings.local.example.json" "$TARGET/settings.local.json"
  log "Created settings.local.json from example template"
fi

if [[ "$SKIP_TOOLS" == 1 ]]; then
  : # tests: no nbstripout install, no global git config edits
elif $UV_OK; then
  # nbstripout global git filter — covers humans staging notebooks too, not just Claude.
  # nbstripout --install writes a `clean = nbstripout` filter that relies on the
  # bare command being on PATH. Non-login shells (e.g. GUI git clients, some CI
  # runners) often skip ~/.local/bin, turning every `git add` of a notebook into
  # a fatal error. Resolve to the absolute path so the filter works regardless.
  log "Registering nbstripout as a global git filter..."
  if uv tool install --quiet nbstripout 2>/dev/null && command -v nbstripout >/dev/null 2>&1; then
    if nbstripout --install --global 2>/dev/null; then
      NBS_ABS="$(command -v nbstripout)"
      git config --global filter.nbstripout.clean "$NBS_ABS"
      log "nbstripout registered globally ($NBS_ABS)"
    else
      log "Warning: nbstripout install succeeded but --install --global failed (run it manually)"
    fi
  else
    log "Warning: could not install nbstripout via uv — notebook output stripping limited to the Claude hook"
  fi
else
  log "Skipping nbstripout filter (uv unavailable — see note above)."
fi

# Prevent settings.local.json from showing up as an untracked file in project repos
if [[ "$SKIP_TOOLS" != 1 ]]; then
  mkdir -p "$HOME/.config/git"
  if ! grep -qxF '**/.claude/settings.local.json' "$HOME/.config/git/ignore" 2>/dev/null; then
    echo '**/.claude/settings.local.json' >> "$HOME/.config/git/ignore"
    log "Added settings.local.json to global git ignore ($HOME/.config/git/ignore)"
  fi
fi

touch "$TARGET/.managed-by-dotfiles"

log ""
log "Done. Start a new Claude Code session to activate hooks."
log ""
log "Verify setup:"
log "  Hooks:  run 'bash tests/test_hooks.sh' from the dotfiles root"
