#!/usr/bin/env bash
# Skill tests: every file a SKILL.md names exists, the invocation settings hold,
# dagster-expert's internal links resolve, and the vendored book-to-skill
# extractor runs. Run from the dotfiles root:
#   bash tests/test_skills.sh
# Requirements: bash, python >= 3.9 (book-to-skill). Without python the
# extractor section SKIPs; the rest runs.
set -euo pipefail
export PYTHONDONTWRITEBYTECODE=1  # the extractor run must not leave __pycache__ in the repo

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0; SKIP=0
TMPDIR_BASE="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BASE"' EXIT

# ── output helpers ────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  G='\033[0;32m'; R='\033[0;31m'; Y='\033[0;33m'; N='\033[0m'
else
  G=''; R=''; Y=''; N=''
fi

ok()   { printf "  ${G}PASS${N}  %s\n" "$1"; ((PASS++)) || true; }
fail() { printf "  ${R}FAIL${N}  %s\n" "$1"; ((FAIL++)) || true; }
skip() { printf "  ${Y}SKIP${N}  %s\n" "$1"; ((SKIP++)) || true; }
section() { printf "\n=== %s ===\n" "$1"; }

# ── capability detection ──────────────────────────────────────────────────────
# book-to-skill's extractor is stdlib Python >= 3.9. `python` is tried before
# `python3` because on Windows `python3` may be the Store stub, which exits
# non-zero without running anything; the version probe filters that out.
HAS_PYTHON=false
PYTHON_WHY="python >= 3.9 not in PATH"
PY=""
for candidate in python python3; do
  if command -v "$candidate" >/dev/null 2>&1 \
     && "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 9))' >/dev/null 2>&1; then
    PY="$candidate"; HAS_PYTHON=true; break
  fi
done

# ── assertion helpers ─────────────────────────────────────────────────────────

# Every scripts/, references/, assets/ or tools/ path a SKILL.md names must
# exist. Vendored skills have shipped pointing at files the copy never brought
# over, and nothing caught it until someone invoked the skill.
#
# No `sort -u` here on purpose: sort.exe is EDR-blocked on some corporate
# machines (see README → "When uv is blocked"), and a failed pipeline would
# yield zero references, so every skill would pass vacuously. `found` makes
# that failure mode loud rather than green.
assert_skill_refs() {
  local skill_dir="$1" skill_name="$2"
  local missing=0 found=0 ref
  while read -r ref; do
    [[ -z "$ref" ]] && continue
    found=$((found + 1))
    if [[ ! -e "$skill_dir/$ref" ]]; then
      fail "$skill_name names $ref, which does not exist"
      missing=1
    fi
  done < <(grep -oE '(scripts|references|assets|tools)/[A-Za-z0-9._-]+\.(ts|md|py|sh)' "$skill_dir/SKILL.md" || true)
  if [[ "$found" -eq 0 ]]; then
    fail "$skill_name — extracted no file references, so this test proved nothing"
  elif [[ "$missing" -eq 0 ]]; then
    ok "$skill_name names $found file references, all present"
  fi
}

# True when the SKILL.md frontmatter (between the first two '---' lines) has $2.
frontmatter_has() {
  awk 'NR==1 && $0=="---" {inside=1; next} inside && $0=="---" {exit} inside' "$1" \
    | grep -qxF "$2"
}

# ── tests ─────────────────────────────────────────────────────────────────────
BTS="$ROOT/skills/book-to-skill"

section "SKILL.md references"
assert_skill_refs "$ROOT/skills/domain-modeling"             "domain-modeling/SKILL.md"
assert_skill_refs "$ROOT/skills/writing-for-agents"          "writing-for-agents/SKILL.md"
assert_skill_refs "$BTS"                                      "book-to-skill/SKILL.md"
for s in tdd codebase-design diagnosing-bugs setup-matt-pocock-skills; do
  assert_skill_refs "$ROOT/skills/$s" "$s/SKILL.md"
done
# setup copies the ADO template only if it exists; the link alone would not prove that.
if grep -qF 'references/issue-tracker-ado.md' "$ROOT/skills/setup-matt-pocock-skills/SKILL.md"; then
  ok "setup-matt-pocock-skills offers the Azure DevOps template"
else
  fail "setup-matt-pocock-skills no longer names references/issue-tracker-ado.md"
fi
# The ADO tracker relies on to-tickets showing Tasks for approval; a re-vendor
# that copies upstream's to-tickets over this one drops those lines.
if grep -qF '**Tasks**' "$ROOT/skills/to-tickets/SKILL.md" && grep -qF '**Azure DevOps**' "$ROOT/skills/to-tickets/SKILL.md"; then
  ok "to-tickets keeps the Tasks and Azure DevOps lines"
else
  fail "to-tickets lost the Tasks or Azure DevOps line (see README → What is vendored)"
fi

section "invocation"
# book-to-skill's description is long; keeping it out of the model's skill list
# is the point of this flag, so a re-vendor that drops it should fail here.
if frontmatter_has "$BTS/SKILL.md" "disable-model-invocation: true"; then
  ok "book-to-skill loads only on /book-to-skill"
else
  fail "book-to-skill frontmatter lacks disable-model-invocation: true"
fi
# dagster-expert's description says "ALWAYS use" on any data-pipeline task;
# kept invoke-only by choice, so a re-vendor that drops the flag fails here.
if frontmatter_has "$ROOT/skills/dagster-expert/SKILL.md" "disable-model-invocation: true"; then
  ok "dagster-expert loads only on /dagster-expert"
else
  fail "dagster-expert frontmatter lacks disable-model-invocation: true"
fi
# grill-with-docs calls two skills by name; both must ship here. There is no
# built-in anthropic-skills:grilling to fall back on.
GWD="$ROOT/skills/grill-with-docs/SKILL.md"
if grep -qF '"grilling"' "$GWD" && [[ -f "$ROOT/skills/grilling/SKILL.md" ]] \
   && [[ -f "$ROOT/skills/domain-modeling/SKILL.md" ]]; then
  ok "grill-with-docs calls a shipped grilling and domain-modeling"
else
  fail "grill-with-docs names a skill that does not resolve"
fi

# The mattpocock workflow skills orchestrate and must run only when typed; the
# disciplines they call stay model-invocable so the Skill tool can load them.
for s in to-spec to-tickets implement setup-matt-pocock-skills retro; do
  if frontmatter_has "$ROOT/skills/$s/SKILL.md" "disable-model-invocation: true"; then
    ok "$s loads only on /$s"
  else
    fail "$s frontmatter lacks disable-model-invocation: true"
  fi
done
for s in tdd codebase-design diagnosing-bugs domain-modeling grilling writing-for-agents standards-review; do
  if frontmatter_has "$ROOT/skills/$s/SKILL.md" "disable-model-invocation: true"; then
    fail "$s is invoke-only, so the skills that call it by name cannot load it"
  else
    ok "$s is model-invocable"
  fi
done
# implement calls tdd (shipped here) and code-review (the built-in one).
if grep -qF '"tdd"' "$ROOT/skills/implement/SKILL.md" && [[ -f "$ROOT/skills/tdd/SKILL.md" ]]; then
  ok "implement calls a shipped tdd"
else
  fail "implement names a tdd skill that does not ship"
fi
# implement also runs standards-review, which must not take the built-in
# code-review's name; retro's CODING_STANDARDS.md advice relies on it.
SR="$ROOT/skills/standards-review/SKILL.md"
if grep -qF '"standards-review"' "$ROOT/skills/implement/SKILL.md" && [[ -f "$SR" ]] \
   && frontmatter_has "$SR" "name: standards-review" && grep -qF 'CODING_STANDARDS.md' "$SR"; then
  ok "implement calls a shipped standards-review that reads CODING_STANDARDS.md"
else
  fail "implement's standards-review is missing, renamed, or no longer reads CODING_STANDARDS.md"
fi
# retro loads writing-for-agents first; it must ship in skills/ (installed
# globally), not a project-only .claude/skills/, or /retro breaks elsewhere.
if grep -qF '`writing-for-agents`' "$ROOT/skills/retro/SKILL.md" && [[ -f "$ROOT/skills/writing-for-agents/SKILL.md" ]]; then
  ok "retro calls a globally shipped writing-for-agents"
else
  fail "retro names a writing-for-agents skill that is not in skills/"
fi

section "dagster-expert relative links"
# Its reference files link to each other with relative paths, including nested
# ones (references/assets/INDEX.md) that assert_skill_refs's pattern does not
# match. So check every relative link in every .md file of the skill, resolved
# from the file that contains it.
DAG="$ROOT/skills/dagster-expert"
dag_found=0 dag_missing=0
while IFS= read -r md; do
  md_dir="$(dirname "$md")"
  while IFS= read -r target; do
    target="${target%%#*}"
    [[ -z "$target" || "$target" =~ ^[a-z]+: ]] && continue
    dag_found=$((dag_found + 1))
    if [[ ! -e "$md_dir/$target" ]]; then
      fail "${md#"$DAG"/} links to $target, which does not exist"
      dag_missing=$((dag_missing + 1))
    fi
  done < <(grep -oE '\]\([^) ]+\)' "$md" | sed -E 's/^\]\((.*)\)$/\1/' || true)
done < <(find "$DAG" -name '*.md')
if [[ "$dag_found" -eq 0 ]]; then
  fail "dagster-expert — extracted no links, so this test proved nothing"
elif [[ "$dag_missing" -eq 0 ]]; then
  ok "dagster-expert has $dag_found relative links, all resolving"
fi

section "book-to-skill extractor"
if ! $HAS_PYTHON; then
  skip "$PYTHON_WHY — the extractor needs it"
else
  if "$PY" "$BTS/scripts/extract.py" --check >/dev/null 2>&1; then
    ok "extract.py --check exits 0"
  else
    fail "extract.py --check did not exit 0"
  fi

  # --install-missing no keeps the run offline; BOOK_SKILL_WORKDIR pins the
  # output so the test need not parse the "Workdir ->" line from stdout.
  FIXTURE="$TMPDIR_BASE/clean.md"
  printf '# Title\n\nThe cat sat on the mat. The dog ran home.\n' > "$FIXTURE"
  BTS_WORK="$TMPDIR_BASE/bts-work"
  if BOOK_SKILL_WORKDIR="$BTS_WORK" "$PY" "$BTS/scripts/extract.py" "$FIXTURE" \
       --mode text --install-missing no >/dev/null 2>&1 \
     && [[ -s "$BTS_WORK/full_text.txt" && -s "$BTS_WORK/metadata.json" ]] \
     && grep -qF '"sources"' "$BTS_WORK/metadata.json"; then
    ok "extract.py writes full_text.txt and metadata.json for a markdown fixture"
  else
    fail "extract.py did not produce full_text.txt + metadata.json in $BTS_WORK"
  fi

  # Step 9.5 runs this scanner on every generated skill; a benign one must pass.
  GEN="$TMPDIR_BASE/gen-skill"
  mkdir -p "$GEN/chapters"
  printf -- '---\nname: test-book\ndescription: A test skill.\n---\n\n# Test Book\n\nOne framework, plainly stated.\n' > "$GEN/SKILL.md"
  printf '# Chapter 1\n\nA short summary.\n' > "$GEN/chapters/ch01-intro.md"
  if "$PY" "$BTS/tools/scan_generated_skill.py" "$GEN" >/dev/null 2>&1; then
    ok "scan_generated_skill.py passes a benign generated skill"
  else
    fail "scan_generated_skill.py flagged or crashed on a benign generated skill"
  fi
fi

# ── summary ──────────────────────────────────────────────────────────────────
printf "\n%s\n" "$(printf '─%.0s' {1..50})"
printf "Results: ${G}%d passed${N}, ${R}%d failed${N}, ${Y}%d skipped${N}\n" \
  "$PASS" "$FAIL" "$SKIP"

if ! $HAS_PYTHON; then
  printf "\n${Y}Note:${N} install Python 3.9 or newer to run the book-to-skill tests.\n"
fi

[[ "$FAIL" -eq 0 ]]
