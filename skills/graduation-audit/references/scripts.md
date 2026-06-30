# Bundled Scripts

These scripts ship inside the skill and automate the mechanical steps of the audit workflow — replacing per-run LLM re-derivation.

## Invocation convention

Always invoke as `bash scripts/<name>.sh` (not `./scripts/<name>.sh`) to avoid executable-bit issues after rsync/zip deploy. Scripts live at `<skill-root>/scripts/` when deployed via rsync.

---

## run-conditions.sh

**Purpose:** Detects scanner presence, cloud auth state, template version, and emits Coverage row stubs in one call. Run at the start of Phase 0 to produce the structured block the skill pastes into the dossier.

**Usage:** `bash scripts/run-conditions.sh [path] [--deployed-url <URL>]`

`path` (optional) is either the dossier file itself (`path/to/GRADUATION-AUDIT.md`) or a directory containing `GRADUATION-AUDIT.md`; defaults to the current directory. `--deployed-url` may be passed with or without the path argument.

**Output keys** (one `key: value` line each):
- `Interactive:` — three-valued, terminal-level signals only: `yes` (stdin and stdout are TTYs, no CI signal — a human terminal session); `no (CI)` (`CI=true` or `TERM=dumb` — genuinely non-interactive); or `no (terminal); agent session may still be interactive` (no TTY but no CI signal — expected in every agent session, because the agent's shell tool has no TTY; the script cannot see the chat session). Consumed by SKILL.md Phase 0 headless auto-detection: only `no (CI)` contributes to engaging headless mode — the `no (terminal)` value alone never does.
- `Repo:` — `present` or `absent`
- `Repo tracked files:` — tracked-file count, or `unknown` (emitted only when a repo is present)
- `Repo LOC estimate:` — total LOC across tracked files, or `unknown` (emitted only when a repo is present)
- `Repo size:` — `LARGE (≥1500 tracked files or ≥150k LOC) — sampling budget applies; see detection-patterns.md § Large-repo sampling budget`, or `normal (<N> tracked files) — full sweep`, or `unknown — full sweep` (emitted only when a repo is present)
- `Network to deployed app:` — `reachable` or `unreachable — Phase 2.5 runtime probes skipped` (only when `--deployed-url` is passed)
- `Cloud read (GCP):` — `authenticated (<account>)` or `not authenticated`
- `Cloud read (AWS):` — `authenticated (<account>)` or `not authenticated`
- `Firebase CLI:` — `authenticated` or `not authenticated`
- `Scanners:` — one line classifying each scanner as `present`/`absent` and labeling its tier `[required]` or `[optional]`. Covers the 5 base scanners (gitleaks, semgrep, opengrep, trivy, pip-audit) **plus** two supplemental optional/extra tools — `socket` (Socket.dev — supply-chain) and `checkov` (container/IaC) — detected the same `command -v` present/absent way. Required/Tier-1 = gitleaks (secrets), pip-audit (the pkg-manager-matched SCA); optional/Tier-2+ = semgrep & opengrep (SAST), trivy (container/IaC), Socket.dev & checkov. The tier label is emitted unconditionally (present OR absent) so the classification is stable whether the runner has all tools or none. Install commands are **not** emitted here — they remain canonical in `references/detection-patterns.md` § Tool install one-liners (the Phase-0 "Optional tools" block pulls them from there). The script prepends `~/.graduation-audit/bin` to its PATH first, so scanners installed by `setup-scanners.sh` are detected (and the pinned trivy takes precedence over any older copy on PATH).
- `Optional tools:` — companion line listing only the optional/extra scanners (semgrep, opengrep, trivy, socket, checkov) each `present`/`absent`, so the optional set is readable at a glance for the Phase-0 "Optional tools for stronger coverage" block.
- `Template version:` — version token from any existing dossier, or `none — first run`
- `Coverage row stubs:` — 6 pipe-delimited rows for the Coverage table (paste directly)

**Exit codes:** 0 on every documented invocation (absent scanners and cloud auth failures are informational, not errors). 1 only on a usage error (unknown argument) or internal script error.

**Fallback:** If this script cannot run, detect conditions manually using commands in `references/detection-patterns.md` § Run-condition detection.

---

## setup-scanners.sh

**Purpose:** Installs all audit scanners at pinned versions with SHA verification to `~/.graduation-audit/bin/`.

**Usage:** `bash scripts/setup-scanners.sh [--help] [--dry-run]`

- `--dry-run` — show what would be installed without downloading anything; exit 0
- `--help` — print usage; exit 0

**Supported platforms:** macOS arm64, macOS x86_64, Linux x86_64, Linux arm64. Others exit 2.

**Pinned versions:**

| Scanner | Version | Install method |
|---------|---------|----------------|
| trivy | v0.69.3 | Direct binary, SHA256-verified |
| gitleaks | (see `references/detection-patterns.md`) | Hint only — human runs manually |
| semgrep / opengrep | (see `references/detection-patterns.md`) | Hint only — human runs manually |
| pip-audit | (see `references/detection-patterns.md`) | Hint only — human runs manually |

**Exit codes:** 0 = all installable scanners installed, 1 = SHA mismatch or install failure, 2 = unsupported platform.

**PATH note:** The install dir is NOT added to the builder's PATH automatically — the script's completion message prints the `export PATH="$HOME/.graduation-audit/bin:$PATH"` line to run (or add to the shell profile). `run-conditions.sh` prepends the dir itself, so detection works either way, but direct `trivy` invocations in a fresh shell need the export.

**Offer-once rule:** The skill offers this command once when scanners are missing and waits. It does NOT run this script automatically. In headless mode, the skill emits `[needs human input]`.

**Fallback:** If this script cannot run, install scanners manually using the one-liner commands in `references/detection-patterns.md` § Tool install one-liners.

---

## dossier-bookkeeping.sh

**Purpose:** Verifies markers, detects template version, assigns GA-NNN IDs, and appends audit-trail rows — mechanizing the mechanical steps of the re-run procedure.

**This script is the primary path.** When it cannot run, follow the prose steps in `references/rerun-migration.md` § Re-run execution procedure.

**Usage:**

| Subcommand | Arguments | Exit codes |
|------------|-----------|------------|
| `verify-markers <dossier-file>` | Path to GRADUATION-AUDIT.md | 0 = all 8 markers present and correctly spelled; 1 = missing or misspelled. Markers must appear *outside* fenced code blocks (backtick or tilde fences) — a marker quoted only inside a fence does not count. |
| `detect-version <dossier-file>` | Path to GRADUATION-AUDIT.md | 0 always; emits version token (e.g. `v1.2`) or `legacy` to stdout |
| `assign-ids <dossier-file>` | Path to GRADUATION-AUDIT.md | 0 = success; 1 = error. Tag lines inside fenced code blocks (quoted examples) are copied through verbatim, never stamped. |
| `append-audit-row <dossier-file> <run-date> <template-version> <audit-sha> <required-bar> <findings-total> <resolved-this-run> <carried-forward> <re-checked> <evidence-confidence> <model-name> <skill-version>` | 12 positional args (dossier file + 11 row fields, including `<model-name>` and `<skill-version>`) — current form. Legacy form omits the last two args: `<model-name>` defaults to `unknown` and `<skill-version>` to the dossier's detected template version. Passing `<model-name>` without `<skill-version>` (one extra arg) is rejected with an error. | 0 = success; 1 = error or wrong arg count. The row is inserted before the first *real* END marker: the full `<!-- AUDIT-TRAIL-END -->` HTML-comment line outside fenced code blocks — prose mentions and fenced examples are ignored. |
| `write-summary <dossier-file> verdict=X confidence=Y critical=N high=N medium=N low=N required-bar=X routing=X date=YYYY-MM-DD` | dossier file + 9 key=value args | 0 = success, the GRADUATION-AUDIT-SUMMARY comment inserted-or-replaced; 1 = invalid vocab token or missing/wrong arg count. Validates: verdict in (READY READY-WITH-EXCEPTIONS NOT-READY MUST-SEE-DEV), confidence in (HIGH MODERATE LOW), routing in (Mandatory Sample-candidate No-review-needed). required-bar must be non-empty, no pipe, no spaces. date must match YYYY-MM-DD, no spaces. critical/high/medium/low must be non-negative integers. All nine values are validated whole-string and rejected if they contain a newline/tab/CR control character or the literal `-->` (either would corrupt the single-line HTML comment). Insertion point: immediately after GRADUATION-AUDIT-SHA line. Idempotent: replaces an existing SUMMARY comment line rather than appending. |
| `verify-id-preservation <prior-dossier> <new-dossier>` | Two dossier file paths | 0 = all prior GA-NNN IDs present in new dossier (as tag lines, outside fenced blocks); 1 = one or more IDs missing (prints missing ID list). Read-only — does not modify either file. |
| `help` | none | 0 |

**Marker byte-identity note:** The script embeds all 8 required canonical marker strings (plus the optional `GRADUATION-AUDIT-SUMMARY` header comment — recognized and drift-protected, but not required; pre-v1.3 dossiers legitimately lack it). Any change to a marker requires updating SKILL.md, report-template.md, rerun-migration.md, and this script in sync. The `write-summary` subcommand inserts the optional `GRADUATION-AUDIT-SUMMARY` marker — already in `OPTIONAL_MARKERS`. No new canonical marker strings were added. The `verify-id-preservation` subcommand is READ-ONLY and embeds no canonical markers; no byte-identity update required.

**Never-do:** The script never flips `[resolved]` → `[open]`. Evidence-based re-opening is LLM analysis work, not mechanical bookkeeping.

---

## Adding or updating a script

- Any new script must follow the bash style from `scripts/pre-deploy-lint.sh`: `#!/usr/bin/env bash`, `set -euo pipefail`, `SCRIPT_DIR` idiom, FAIL flag pattern, no brew/sudo/node/python dependencies.
- The pre-deploy lint (`scripts/pre-deploy-lint.sh`) must be updated to scan the new script for leaked tokens — add it to the `FILES=` array.
- If the new script embeds canonical markers, add it to the `MARKER_FILES=` array in the lint so byte-equivalence is enforced on every deploy.
