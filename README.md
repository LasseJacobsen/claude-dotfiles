# claude-dotfiles

Reusable Claude Code configuration, hooks, and skills — versioned as a git repo.

## Structure

```
claude-dotfiles/
├── CLAUDE.md                           # Non-obvious overrides (commit rules, naming)
├── settings.json                       # Claude Code settings (hooks, permissions, env)
├── settings.local.example.json         # Template for machine-specific overrides
├── install.sh                          # One-shot setup script
├── Makefile                            # make install / make test
├── hooks/
│   ├── block-destructive.sh            # PreToolUse: block rm -rf /, force-push, fork bombs, etc.
│   ├── block-git-main.sh               # PreToolUse: block direct commits/pushes to main/master/prod
│   ├── block-big-binaries.sh           # PreToolUse: block committing large or binary result files
│   ├── enforce-uv.sh                   # PreToolUse: redirect pip/poetry/conda → uv
│   ├── ruff-after-edit.sh              # PostToolUse: ruff fix, then black or ruff format, on .py edits; unfixed findings go back to Claude
│   ├── nbstripout.sh                   # PostToolUse: strip notebook outputs on .ipynb edits
│   └── notify.sh                       # Notification: cross-platform desktop notification bridge
├── skills/
│   ├── domain-modeling/                # Vendored: GLOSSARY.md glossary + ADR discipline (see mattpocock/skills section)
│   │   ├── SKILL.md
│   │   └── references/                 #   GLOSSARY-FORMAT.md, ADR-FORMAT.md
│   ├── grilling/
│   │   └── SKILL.md                    # Vendored: the design-tree interview, automatic on "grill" phrases
│   ├── grill-with-docs/
│   │   └── SKILL.md                    # Vendored: /grill-with-docs, grilling + domain-modeling
│   ├── setup-matt-pocock-skills/       # Vendored: per-repo issue tracker setup (see mattpocock/skills section)
│   │   ├── SKILL.md
│   │   └── references/                 #   tracker templates incl. issue-tracker-ado.md (Azure DevOps), domain.md
│   ├── to-spec/  to-tickets/  implement/   # Vendored: spec → tickets → implement on the tracker
│   ├── tdd/                            # Vendored: red-green loop at agreed seams; references/ tests.md, mocking.md
│   ├── diagnosing-bugs/                # Vendored: feedback-loop-first debugging; scripts/hitl-loop.template.sh
│   ├── codebase-design/                # Vendored: deep-module vocabulary; references/ DEEPENING.md, DESIGN-IT-TWICE.md
│   ├── retro/                          # Vendored: /retro, environment fixes after a hard session
│   ├── writing-for-agents/             # Vendored: how to write SKILL.md / CLAUDE.md files; references/ SKILL-MECHANICS.md
│   ├── iso-24495-code/
│   │   └── SKILL.md                    # Vendored: plain-language rules for code (see Plain language section)
│   ├── pyspark-style/
│   │   └── SKILL.md                    # Skill: PySpark style rules (Palantir guide), applied at write time
│   ├── pyspark-audit/
│   │   └── SKILL.md                    # Skill: audit .py files against pyspark-style (manual only)
│   ├── book-to-skill/                  # Vendored: document → skill converter (SKILL.md + Python extractor)
│   └── dagster-expert/                 # Vendored: Dagster + dg CLI guidance, 170+ reference files (manual only)
└── tests/
    ├── test_hooks.sh                   # Unit tests for all hooks
    ├── test_skills.sh                  # SKILL.md file references, invocation flags, dagster links, book-to-skill extractor
    └── test_install.sh                 # install.sh prune, idempotence, backup
```

## Setup (new machine)

```bash
git clone <this-repo>
cd <repo-dir>
bash install.sh
```

The clone location doesn't matter — `install.sh` resolves paths relative to its own location.

`install.sh` does the following:
1. Auto-installs `jq` if missing (winget / brew / apt / yum)
2. Symlinks (or copies) `settings.json` and `CLAUDE.md` into `~/.claude/`. Where it copies `settings.json`, it first checks that nothing changed the installed copy since the last install (see [Updating after changes](#updating-after-changes))
3. Copies hooks into `~/.claude/hooks/`
4. Copies skills into `~/.claude/skills/`
5. **Prunes** anything in `~/.claude/{hooks,skills}` that this repo does not ship, one log line per removal. Those two directories mirror the repo exactly after every run, so a hook or skill you place there by hand will be removed; keep such things in this repo instead. Everything else under `~/.claude` (`projects/`, `plans/`, `backups/`, `plugins/`, `settings.local.json`, credentials, history) is Claude Code's own state and is never touched.
   The repo no longer ships commands or output styles; `~/.claude/{commands,output-styles}` are still pruned so older installs clean up, and removed once empty.
6. Seeds `~/.claude/settings.local.json` from `settings.local.example.json` on first run
7. Installs `nbstripout` and registers it as a global git filter (strips notebook outputs on every `git add`, regardless of who staged the file)

Then **start a new Claude Code session** — hooks are loaded at startup.

### Windows notes

- Symlinks for files require [Developer Mode](https://learn.microsoft.com/en-us/windows/apps/get-started/enable-your-device-for-development) or admin. Without it, `install.sh` falls back to copying — re-run after changes.
- `uv` installs to `~/.local/bin` — make sure it's on your PATH before starting Claude Code.
- Run `install.sh` in Git Bash (not PowerShell/cmd).
- Corporate security tools (EDR/AppLocker) sometimes block ordinary binaries on locked-down machines (`/usr/bin/find: Permission denied`). We have seen `find`, `sort`, `curl`, and `uv` blocked this way, so `install.sh` and the test suites avoid `find` and `sort`. If a *different* command fails the same way, it's the same class of issue — report it. The most common one is `uv` itself; see [When `uv` is blocked](#when-uv-is-blocked-corporate-edr-or-application-control).
  - **A blocked binary inside a pipeline is worse than a visible error.** The pipeline yields nothing, so a test can pass while proving nothing. `tests/test_skills.sh` therefore counts what it extracted and fails when it finds none.
- Several hooks require `jq`. Claude Code ships jq in its bundled environment so hooks always work in sessions. `install.sh` installs jq automatically via `winget`; if that fails, install it manually before running `make test`:
  ```
  winget install jqlang.jq
  ```

### Updating after changes

```bash
bash install.sh   # or: make install
```

If settings.json was symlinked, changes take effect immediately. If it was copied, re-run.

A copied `~/.claude/settings.json` can also change locally: Claude Code writes allow rules you approve and `/model` effort settings there. So `install.sh` records the `settings.json` it copied (`~/.claude/.settings-installed-by-dotfiles.json`). If the installed file matches neither that record nor the repo's `settings.json`, install stops before changing anything and shows the difference. It compares JSON content, so a rewrite in a different layout does not count. Copy the changes you want to keep into the repo's `settings.json` and re-run. To install everything else and leave the installed `settings.json` (and its record) as it is:

```bash
bash install.sh --keep-settings
```

If no `settings.json` is installed yet, `--keep-settings` still installs it, since the hooks need it. To replace the file and lose the changes:

```bash
CLAUDE_DOTFILES_OVERWRITE_SETTINGS=1 bash install.sh
```

### Machine-specific overrides

Copy the example template after install and fill in machine-specific values:

```bash
cp settings.local.example.json ~/.claude/settings.local.json
# Edit ~/.claude/settings.local.json — add additionalDirectories, per-machine allow rules, etc.
```

`settings.local.json` is gitignored in all projects; it never gets committed.

---

## Testing hooks

Run the test suite from the dotfiles root:

```bash
bash tests/test_hooks.sh    # hooks
bash tests/test_skills.sh   # skill file references + book-to-skill extractor
bash tests/test_install.sh  # install.sh prune + backup
make test                   # all three
```

`test_hooks.sh` pipes crafted JSON payloads into each hook and asserts exit codes and JSON output. Hooks that rely on `jq` internally are skipped if jq isn't in PATH (all tests still pass — they're reported as SKIP). Install jq to unlock full coverage.

`test_install.sh` runs `install.sh` against a temp directory and asserts that stale entries in the managed dirs are pruned, every repo entry lands, unmanaged state survives, a re-run prunes nothing, an unmanaged target is backed up first, and local edits to a copied `settings.json` stop the install unless `CLAUDE_DOTFILES_OVERWRITE_SETTINGS=1` or `--keep-settings` is given. It uses two env overrides on `install.sh`: `CLAUDE_DOTFILES_TARGET` (install somewhere other than `~/.claude`) and `CLAUDE_DOTFILES_SKIP_TOOLS=1` (skip the jq/uv/nbstripout install and the global git config edits). The symlink-safety case is skipped where symlinks are unavailable.

`test_skills.sh` checks that **every file a `SKILL.md` names actually exists** (vendored skills have shipped pointing at files the copy never brought over), that `book-to-skill` and the mattpocock workflow skills stay invoke-only while the skills they call stay model-invocable, that `grill-with-docs` and `implement` name skills that resolve, that every relative link inside `dagster-expert` resolves, and that the `book-to-skill` extractor and scanner run. The extractor part skips without Python 3.9+.

---

## uv

[`uv`](https://github.com/astral-sh/uv) powers the global `nbstripout` git filter (strips notebook outputs on every `git add`). It's optional — everything else installs and runs without it.

**Install uv:**

```powershell
# Windows
powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
```

`install.sh` installs `nbstripout` via uv and registers it as a global git filter. After installing uv, re-run `install.sh`.

#### When `uv` is blocked (corporate EDR or application control)

**Symptom:** `uv …: Permission denied`. `install.sh` prints a single "uv is installed but cannot be executed" warning and skips the nbstripout git filter.

**Why:** some managed/corporate machines run an EDR or application-control product that blocks specific executables by reputation — `uv.exe` is a common target (we've also seen `find.exe` and even `System32\whoami.exe` blocked on the same machine). This is **not** an NTFS-permission or PATH problem, so it can't be fixed by relocating or reinstalling uv.

**Confirm it (read-only, in PowerShell):**

```powershell
uv --version                                          # → "Permission denied" if blocked
(Get-Item (Get-Command uv).Source).GetAccessControl().Owner   # you usually still own the file — rules out an ACL issue
```

**Fix:** ask IT / security to **allowlist `uv.exe` and `uvx.exe`** in the EDR / application-control console. Give them the path printed by `command -v uv` (Git Bash) or `(Get-Command uv).Source` (PowerShell). There is no safe script-side workaround — bypassing the control (renaming/repacking the binary, disabling protection) is out of scope.

**Meanwhile:** the rest of the setup works without uv — hooks, permissions, env, and skills all install and run. You only lose notebook output stripping.

---

## Hooks

Hooks live in `~/.claude/hooks/` and run deterministically on every matching tool call — no Claude judgement involved. PreToolUse hooks output a structured JSON deny decision and exit 0.

### PreToolUse

| Hook | Trigger | What it blocks |
|------|---------|----------------|
| `block-destructive.sh` | Any `Bash` | `rm -rf /`, `rm -rf ~`, `git push --force`, `chmod -R 777`, pipe-to-shell, fork bomb, `DROP TABLE` (best-effort — see below) |
| `block-git-main.sh` | Any `Bash` | `git commit`/`push` while on `main`, `master`, `prod`, or `production` |
| `block-big-binaries.sh` | `git add` / `git commit -a` | Files >50 MB or with binary result extensions (`.h5`, `.vtk`, `.pkl`, `.npz`, etc.) |
| `enforce-uv.sh` | Any `Bash` | Denies `pip install`, `pip uninstall`, `poetry add`, `poetry install`, `conda install`, `python -m pytest`, `python -m ruff`, and bare `pytest`. The deny reason includes the suggested uv replacement (e.g. `uv add`, `uv run pytest`). |
| `protect-secrets.sh` | Any `Bash` | Read-tools (`cat`/`less`/`head`/`tail`/`awk`/`sed`/`xxd`/`od`/`strings`/`nl`/`tac`/`dd`) and inline interpreters (`python -c`, `ruby -e`, etc.) when targeting `.env*`, `*.pem`, `*.key`, `credentials.json`, `.ssh/` paths. Best-effort tripwire — see the note below. |

#### Posture, not protection

`block-destructive.sh` and `protect-secrets.sh` are **tripwires against accidental damage and routine disclosure, not security boundaries.** A motivated caller can bypass them with shell tricks the regexes don't model:

- `block-destructive.sh` doesn't catch `rm -rf "$HOME"`, `rm -rf ${HOME}`, `rm -rf /etc`, `dd if=/dev/zero of=/dev/sda`, `mkfs`, `> /dev/sda`, `find / -delete`, `shred`, `wipefs`, separated `-r -f` flags, etc.
- `protect-secrets.sh` doesn't catch process substitution (`<(cat .env)`), here-docs, base64-piped reads, or arbitrary script files that read secrets at runtime.

#### Secrets: deny rules plus the hook

The `Read(...)` deny rules in `settings.json` cover `.env*`, `secrets/**`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `credentials.json`, `.mcp.local.json` and `~/.ssh/`. They stop Claude's Read tool, and Claude Code (2.1.282, tested) also applies them to `cat`, `head`, `tail`, `sed`, `awk`, `od`, `strings`, `nl` and `tac` in Bash.

They do not stop `less`, `xxd`, `dd if=`, paths built from variables (`cat $PWD/.env`), or inline interpreters (`python -c "open('.env')"`). `protect-secrets.sh` catches those, so keep both.

If you need a real security boundary, run Claude Code in a sandboxed environment (container, VM, or dedicated user) and rely on filesystem permissions instead of regex matching.

### PostToolUse

| Hook | Trigger | What it does |
|------|---------|--------------|
| `ruff-after-edit.sh` | `Write`/`Edit`/`MultiEdit` on `.py` | Runs `ruff check --fix` in place, but leaves unused imports (F401), so an import added one edit before its first use survives. Then formats: with `black` if the file's repo pins black in its `pyproject.toml` (`ruff format` would use ruff's line-length, which may differ from black's), otherwise with `ruff format`. Then re-checks. Findings ruff did not fix, unused imports included (at most 20), go back to Claude as `additionalContext`, so it can fix them; a clean file prints nothing. Always exits 0 |
| `nbstripout.sh` | `Write`/`NotebookEdit` on `*/notebooks/*.ipynb` | Strips cell outputs via `nbstripout`; always exits 0. Scoped to `notebooks/` so scratch notebooks keep their outputs for iterative work. The matcher excludes `Edit`/`MultiEdit` because those are line-based operations that don't make sense on a JSON notebook. |

### Notification

| Hook | What it does |
|------|--------------|
| `notify.sh` | Surfaces "Claude needs input" events as a desktop notification: BurntToast on Windows, `osascript` on macOS, `notify-send` on Linux. Always exits 0; missing notifier is silent. |

#### Enabling Windows toast notifications

`notify.sh` uses [BurntToast](https://github.com/Windos/BurntToast) on Windows. Install it once per user:

```powershell
Install-Module -Name BurntToast -Scope CurrentUser
```

If BurntToast is not installed, `notify.sh` silently falls through — no error. macOS and Linux work out of the box (no install).

---

## Skills

| Skill | Trigger |
|-------|---------|
| `grilling` | Automatic on "grill" phrases — the design-tree interview |
| `grill-with-docs` | Manual only — "/grill-with-docs", the same interview plus `GLOSSARY.md` and ADRs written as terms and decisions settle |
| `domain-modeling` | Automatic when editing `GLOSSARY.md`, recording an ADR, or settling codebase terminology |
| `setup-matt-pocock-skills` | Manual only — "/setup-matt-pocock-skills", once per repo: issue tracker (Azure DevOps supported) and domain-doc layout |
| `to-spec` / `to-tickets` / `implement` | Manual only — spec as a Feature, tickets as User Stories with Tasks in a chosen sprint, then build one test-first (see mattpocock/skills section) |
| `tdd` | Automatic on test-first work; called by `implement` |
| `diagnosing-bugs` | Automatic on "diagnose", "debug this", or a report of something broken, failing or slow |
| `codebase-design` | Automatic when designing a module's interface or deciding where a seam goes |
| `standards-review` | Automatic on a standards or spec review of a branch; called by `implement` — checks against `CODING_STANDARDS.md` and the ticket |
| `writing-for-agents` | Automatic when creating or editing a `SKILL.md`, `CLAUDE.md`, or `AGENTS.md`; called by `retro` |
| `retro` | Manual only — "/retro", suggests environment fixes (checks, pointers, pruning) after a hard session |
| `iso-24495-code` | Automatic on code readability (naming, structure) |
| `pyspark-style` | Automatic on writing/restructuring PySpark code — column refs, joins, windows, chaining |
| `pyspark-audit` | Manual only — "/pyspark-audit <file-or-dir>", checks existing files against `pyspark-style` |
| `book-to-skill` | Manual only — "/book-to-skill <path> [slug]" — converts a document into a study/reference skill. Needs Python 3.9+ (see Book to skill section) |
| `dagster-expert` | Manual only — "/dagster-expert <question or task>" — Dagster assets, automation, components, integrations and the `dg` CLI (see Dagster section) |

## Plain language (ISO 24495)

`iso-24495-code` is vendored from [GaZmagik/iso-24495](https://github.com/GaZmagik/iso-24495) (MIT) 0.6.2 and is byte-identical to upstream. It applies the ISO 24495-1 plain-language principles to the parts of code a person reads: the order units appear in, names, comments, and error messages.

The rest of that repo (the output style, `iso-24495-1` to `-4`, and the text audit) was dropped. Current models already write plainly, and the output style plus the skills it loaded added several thousand tokens of rules to most sessions.

To update: re-copy `skills/iso-24495-code/SKILL.md` from upstream.

## PySpark style (Palantir guide)

The `pyspark-style` and `pyspark-audit` skills adapt the rules of the
[Palantir PySpark style guide](https://github.com/palantir/pyspark-style-guide)
(MIT, Copyright (c) 2020 Palantir Technologies, Inc.). The prose is rewritten for skill use;
the recommendations are theirs.

The two skills split writing from reviewing:

- **`pyspark-style`** activates whenever Claude writes or restructures PySpark code and governs
  column references, schema contracts, joins, window frames, and chaining. Formatting stays with
  the `ruff-after-edit` hook.
- **`pyspark-audit`** never auto-activates. Invoke it with a file or directory to get findings
  (file, line, rule, snippet, effect) against the `pyspark-style` rules. It ships no script —
  the checks are judgement calls (chain length, schema contracts), so the model performs them
  by reading the code.

## mattpocock/skills

Thirteen skills are vendored from [mattpocock/skills](https://github.com/mattpocock/skills) 1.3.2
(MIT, Copyright (c) 2026 Matt Pocock). They fall into four groups: alignment before work starts
(grilling, glossary), a spec → tickets → implement flow on your issue tracker (Azure DevOps
included), the disciplines that flow calls (TDD, debugging, module design, standards review), and
a retrospective afterwards. The rest of that repo (wayfinder, triage, implement-spec, prototype)
is left out.

**User-invoked** skills run only when typed, so they cost nothing until then. **Model-invoked**
skills put their name and description (100–300 characters each) into every session and load
their body only when used.

### Alignment

| Skill | Invocation | What it does |
|-------|-----------|--------------|
| `grilling` | Automatic on "grill" phrases | The interview primitive. Maps the subject as a **design tree**, asks the whole **frontier** (every question whose prerequisites are settled) in one **round** as numbered ❓ questions each with a ➡️ recommended answer, then waits. Facts it looks up itself; decisions it puts to you. It stops when the frontier is empty and asks you to confirm the understanding is shared before acting. |
| `grill-with-docs` | Manual only, `/grill-with-docs` | The same interview, pointed at a repo. Calls `grilling` and `domain-modeling`. |
| `domain-modeling` | Automatic on `GLOSSARY.md`, ADR, or terminology work | Writes each resolved term to a `GLOSSARY.md` glossary the moment it settles (root, or per-context via `GLOSSARY-MAP.md`), and offers an ADR under `docs/adr/NNNN-slug.md` only when a decision is hard to reverse, surprising without context, and a real trade-off. Formats live in its `references/`. |
| `writing-for-agents` | Automatic when editing a `SKILL.md`, `CLAUDE.md`, or `AGENTS.md`; called by `retro` | Reference for writing documents an agent consumes: context pointers, progressive disclosure, completion criteria, leading words, pruning. `references/SKILL-MECHANICS.md` covers frontmatter and model- vs user-invocation. |

Prefer one question at a time? Upstream's supported opt-out is a line in your global `CLAUDE.md`:

```
When grilling, ask one question at a time.
```

Upstream 1.3 renamed the glossary from `CONTEXT.md` (and `CONTEXT-MAP.md`) to `GLOSSARY.md`
(and `GLOSSARY-MAP.md`). In a project that still has the old names, rename them
(`git mv CONTEXT.md GLOSSARY.md`) so `domain-modeling` finds the existing glossary instead
of starting a new one.

### Spec → tickets → implement

| Skill | Invocation | What it does |
|-------|-----------|--------------|
| `setup-matt-pocock-skills` | Manual only, once per repo | Asks which issue tracker the repo uses (GitHub, GitLab, **Azure DevOps**, local markdown, or one you describe) and the domain-doc layout, then writes `docs/agents/issue-tracker.md` and `docs/agents/domain.md` and points an `## Agent skills` block in the repo's `CLAUDE.md` at them. The other three skills read those files. |
| `to-spec` | Manual only, `/to-spec` | Turns the conversation so far into a spec (problem, solution, user stories, implementation and testing decisions, out of scope) and publishes it. No interview; it only confirms the test seams with you. |
| `to-tickets` | Manual only, `/to-tickets [ref]` | Splits a spec into **tracer-bullet** tickets: each a thin end-to-end slice that fits one fresh context, with its blocking tickets named. Shows you the breakdown to adjust, then publishes blockers first. Wide refactors are sequenced as expand → migrate batches → contract. |
| `implement` | Manual only, `/implement [ref]` | Builds a ticket or spec using `tdd` at the agreed seams, runs the tests, reviews with `code-review` (the built-in one, for bugs) and commits, then runs `standards-review` on the branch and commits its fixes. |

**Azure DevOps** (`references/issue-tracker-ado.md`, added here; upstream has no Azure DevOps
template) uses the Agile hierarchy through the Azure DevOps MCP server, with the User Story as
the unit on the board and in sprints:

| Skill term | Work item |
|---|---|
| Spec | **Feature**; the spec is its Description |
| Ticket | **User Story**, child of the Feature; acceptance criteria go in the Acceptance Criteria field |
| Blocked by | **Predecessor** link to the blocking story |
| Triage label (`ready-for-agent`) | Tag |
| Ticket step | **Task** under the story: 2–6 per story, numbered in order, no links between them |
| Sprint | Picked per `/to-tickets` run: current sprint, a named one, or the team's backlog |

`/to-tickets` shows each story's Tasks in the breakdown you approve, then asks for the sprint.
`/implement` on a story sets it and its Tasks Active, implements and commits, runs the agentic
`code-review` and `standards-review`, then stops for your own review of the diff. Only once you approve does it set the
Tasks done, open the PR linked to the story (Azure Repos via MCP, or `AB#<id>` on GitHub) and move
the story to **Test**; closing the story stays with you. Setup reads the state names from the
work item types, so a custom process works. Setup records the organization, project, team and the team's area path
(read from the team settings, so stories land on the team's board), and checks that the MCP
server can read the project. Tool names in the template match `microsoft/azure-devops-mcp` as of
October 2026 (`wit_work_item`, `wit_work_item_write`, `wit_work_item_link_write`, …); for an older
server the template says to pick the tool by description. Projects on the Scrum process call a
story a Product Backlog Item; edit the generated `docs/agents/issue-tracker.md` for that.

### Disciplines (model-invoked)

| Skill | Triggers on | What it does |
|-------|------------|--------------|
| `tdd` | "test-first", "red-green-refactor", integration tests; called by `implement` | Red → green one vertical slice at a time, only at seams you agreed up front. Covers what a good test is (behaviour through the public interface), and the anti-patterns: implementation-coupled, tautological (expected value recomputed the way the code does it), and horizontal slicing. `references/tests.md` and `references/mocking.md` hold the examples. |
| `diagnosing-bugs` | "diagnose", "debug this", something broken, failing or slow | A gated loop: build a fast, deterministic command that goes red on *this* bug before forming any theory, minimise the repro, rank 3–5 falsifiable hypotheses, instrument one variable at a time with tagged logs, write the regression test before the fix, clean up. Performance regressions get a baseline measurement instead of logs. `scripts/hitl-loop.template.sh` structures repros only a human can click through. |
| `codebase-design` | Designing or reshaping a module's interface; called by `tdd` | Vocabulary for **deep modules** (much behaviour behind a small interface): module, interface, depth, seam, adapter, leverage, locality, plus the deletion test. `references/DEEPENING.md` covers deepening a cluster given its dependencies; `references/DESIGN-IT-TWICE.md` has sub-agents design one interface several ways and compares them. Its examples are TypeScript; the ideas carry over to Python unchanged. |
| `standards-review` | A standards or spec review of a branch; called by `implement` after it commits | Upstream's two-axis `code-review`, renamed so it doesn't clash with the built-in one. Takes the diff since a fixed point and runs two fresh sub-agents side by side. **Standards** checks it against every file documenting how code is written (always `CODING_STANDARDS.md` and `CONTRIBUTING.md` when present) plus a baseline of 12 Fowler code smells that the repo's own rules override. **Spec** checks it against the originating ticket or spec: missing, unrequested, or wrongly implemented requirements. It doesn't hunt bugs; the built-in `/code-review` does that. |

### Retrospective

| Skill | Invocation | What it does |
|-------|-----------|--------------|
| `retro` | Manual only, `/retro` | Reads a session's record (the current one by default) and proposes changes to the agent's **environment**, most severe first: navigation pointers, automated checks (a repo with no pre-commit hook or CI is itself a finding), coding-standard rules, pruning steering files, cheaper tools, wider information access. It only proposes; nothing changes until you pick a candidate. Loads `writing-for-agents` first. |

### What is vendored

The prose files of the thirteen skills above, plus `diagnosing-bugs/scripts/hitl-loop.template.sh`.
Differences from upstream:

- Each `SKILL.md` gains a `metadata` block naming the source, version and licence.
- Upstream keeps sibling files beside `SKILL.md`; here they live in `references/`, the links
  in `SKILL.md` are rewritten to `references/<file>`, and links back from a reference file
  become `../SKILL.md`. That is the path shape `tests/test_skills.sh` checks, so a missing
  reference file fails the suite.
- `grill-with-docs/SKILL.md` gains one sentence: "Before the first round, state which of the
  two skills loaded." Upstream's docs report that the one-line router sometimes runs without
  loading its two dependencies (the tell is a question dump with no ➡️ recommendations) and that
  asking which skills loaded is the recovery. Saying it up front makes the failure visible.
- `setup-matt-pocock-skills` gains the Azure DevOps option: `references/issue-tracker-ado.md`
  (new), and in `SKILL.md` the remote check, the menu entry, the reachability check and the
  template link.
- `to-tickets/SKILL.md` gains two lines: a **Tasks** entry in the breakdown shown for approval
  (only when the tracker doc gives tickets child tasks), and an **Azure DevOps** publish branch
  that defers to the tracker doc.
- Upstream's `code-review` is vendored as `standards-review`: `name` and `description` are
  rewritten (the description is shorter and points bug-hunting at `code-review`), and the
  metadata block records `source-name: code-review`. The body is unchanged.
- `implement` keeps its `code-review` line, which now resolves to the built-in `/code-review`,
  and gains one after the commit: call `standards-review` with the branch's starting commit as
  the fixed point, then fix and commit. Upstream's review only sees committed work, hence after.
  The Azure DevOps template's review step names both, and `tdd` points refactoring at
  `standards-review`, where the smell baseline lives.
- `retro` is unchanged. The judgement-call rules it puts in `CODING_STANDARDS.md` reach review
  through `standards-review`.
- `grill-me` is not vendored; `grilling` covers it.
- `triage` is not vendored, so setup skips its triage-label section; `to-spec` and `to-tickets`
  still tag their output `ready-for-agent`.
- Upstream's `agents/openai.yaml` (Codex metadata) is left out.

To update: re-copy `skills/productivity/{writing-for-agents,grilling}` and
`skills/engineering/{grill-with-docs,domain-modeling,setup-matt-pocock-skills,to-spec,to-tickets,implement,tdd,diagnosing-bugs,codebase-design,retro}`
into `skills/`, and `skills/engineering/code-review` into `skills/standards-review/`. Move the sibling files into `references/` and re-apply the link rewrites,
re-add the metadata blocks, the one `grill-with-docs` sentence, the `standards-review` name and
description, the `standards-review` lines in `implement`, `tdd` and the Azure DevOps template, the two `to-tickets` lines and the Azure DevOps edits to `setup-matt-pocock-skills/SKILL.md` (keep
`references/issue-tracker-ado.md`), then run `make test`. Diff upstream's
`issue-tracker-github.md` against the previous version: a new operation there usually needs a
matching line in the Azure DevOps template.

## Book to skill (virgiliojr94/book-to-skill)

The `book-to-skill` skill is vendored from [virgiliojr94/book-to-skill](https://github.com/virgiliojr94/book-to-skill)
(MIT, Copyright (c) 2025 virgiliojr94) at commit `01f8a742ae` (2026-09-12; version 1.4.0 plus
later fixes on `master`). It converts a document — PDF, EPUB, DOCX, HTML, Markdown, text, RTF,
or MOBI/AZW via Calibre — into a skill under `~/.claude/skills/<slug>/`: a small `SKILL.md`
holding the book's frameworks and a chapter index, plus on-demand `chapters/*.md`,
`glossary.md`, `patterns.md`, and `cheatsheet.md`.

Invoke it with `/book-to-skill <file|dir|glob>... [slug]`. It never loads on its own
(`disable-model-invocation: true`), so its long description stays out of every other session. It asks two questions (content type,
depth), extracts text with a deterministic Python script, then writes the skill files. Generated
skills are synthesized summaries; keep skills of copyrighted books private.

### What is vendored

Upstream is 2.6 MB, mostly docs, images, tests, and CI. The skill itself is 21 files (~195 KB),
each one something `SKILL.md` needs at run time:

```
skills/book-to-skill/SKILL.md                       the generator spec (Steps 0–10)
skills/book-to-skill/LICENSE.md                     upstream MIT licence
skills/book-to-skill/scripts/extract.py             entry shim; adds the skill dir to sys.path
skills/book-to-skill/book_to_skill/                 extractor package: cli, config, dependencies,
                                                    sanitize, utils, parsers/{pdf,epub,docx,html,rtf,calibre,text}
skills/book-to-skill/tools/scan_generated_skill.py  Step 9.5 prompt-injection scan of the output
```

Left out: `docs/`, `tests/`, `evals/`, `.github/`, the README translations, and
`tools/{validate_skill,discovery_tax}.py` plus `tools/evals/`, which `SKILL.md` never calls.

**Python only; no packages required.** The extractor is stdlib for every format. PDFs use
`pdftotext` when it is on PATH (Git for Windows ships it), else `pypdf` or `pdfminer.six` if
installed; EPUB, DOCX, HTML, and RTF each have a stdlib fallback. Optional packages raise
fidelity: `pypdf`, `ebooklib` + `beautifulsoup4`, `python-docx`, `striprtf`. Install them into
the interpreter that runs the extractor (for example `uv pip install --python "$(command -v python)" pypdf`).
`docling` (technical PDFs: tables, code, formulas) pulls in a large ML stack; install it only on
purpose. MOBI/AZW need Calibre's `ebook-convert`; there is no fallback. To see what is available:

```bash
python skills/book-to-skill/scripts/extract.py --check
```

Eight lines differ from upstream:

| File | Lines | What changed |
|------|-------|--------------|
| `SKILL.md` frontmatter | 4 | added `metadata:` (source, licence, pinned commit), matching `pyspark-style` |
| `SKILL.md` frontmatter | 1 | added `disable-model-invocation: true`: runs only on `/book-to-skill` |
| `SKILL.md` Step 5 | 3 | generated skills default to `~/.claude/skills` instead of `~/.agents/skills` plus a symlink, which needs Developer Mode on Windows; the offer to migrate an existing real directory is dropped |

The other 20 files are byte-identical to upstream at that commit. `tests/test_skills.sh` checks
that `SKILL.md` names only files that exist and that the extractor and scanner run.

To update: re-copy the files above at the new commit, re-apply the eight lines, and run `make test`.

## Dagster (dagster-io/skills)

The `dagster-expert` skill is vendored from [dagster-io/skills](https://github.com/dagster-io/skills)
(Apache-2.0) at commit `83184781852b` on `release-stable` (2026-12-04; version 1.13.32). Upstream
ships it only as a Claude Code plugin; vendoring it here installs it as a plain skill through
`install.sh`, like every other skill in this repo.

**Manual only.** `disable-model-invocation: true` keeps Claude from loading it by itself, so it
costs no context in sessions that are not about Dagster. Invoke it with
`/dagster-expert <question or task>`.

### What is vendored

The whole skill directory, `plugins/dagster/skills/dagster-expert/` (176 files, ~560 KB, all
Markdown), plus upstream's `LICENSE` copied to `skills/dagster-expert/LICENSE`. Left out: the
plugin manifests, the evals package, and CI.

**The Dagster+ MCP server is left out on purpose.** The plugin bundles it to query a deployed
Dagster+ organization (runs, assets, deployments, alert policies, insights), but it cannot be set
up in this environment. The skill checks for the server's tools and, when they are absent, uses
`dg api` commands instead, as `references/cli/api/general.md` describes.

Two files differ from upstream. Each carries an HTML comment saying so, as Apache-2.0 §4(b)
requires:

| File | What changed |
|------|--------------|
| `SKILL.md` | frontmatter adds `disable-model-invocation: true` and `metadata:` (source, licence, pinned commit) |
| `references/components/creating-components.md` | link `../cli/list/components.md` → `../cli/list-components.md`. The upstream link points at a file that does not exist |

`tests/test_skills.sh` checks that every relative link in every `.md` file of the skill resolves.
That check found the broken link above.

To update: re-copy the directory from `release-stable`, re-apply the two changes, and run
`make test`.
