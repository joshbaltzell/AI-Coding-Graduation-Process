# Eval / Regression Harness

This directory contains the repeatable pre-deploy regression check for the `graduation-audit` skill. Before each skill deploy, a developer can run the harness against a freshly generated fixture scratch repo, confirm the skill produces a dossier that passes all grader assertions, and record the result. If any assertion fails, the skill needs fixing before the deploy proceeds.

The harness gives the team confidence that skill edits haven't degraded audit quality — coverage, finding accuracy, FP suppression, and privacy handling — before shipping to builders.

---

## Directory Layout

| Path | Description |
|------|-------------|
| `eval/fixtures/vulnshop/` | Next.js+Supabase fixture source tree with 5 seeded vulnerability holes and 2 FP traps. This is the audited codebase. |
| `eval/fixtures/vulnshop/make-fixture.sh` | Generates a scratch git repo (mktemp -d) with a fake AWS key committed in history then removed — deterministic, repeatable. |
| `eval/grade-dossier.sh` | Dossier grader: 6 assertions, exits 0 (all pass) or 1 (one or more FAIL), per-assertion PASS/FAIL output. |
| `eval/runs/` | Recorded harness run results, one file per run (e.g., `2026-06-10-sonnet.md`). |

**Important:** `eval/` is developer/maintainer infrastructure — it is not part of the installed skill. When you install the skill (copy `skills/graduation-audit/` into `~/.claude/skills/`), the `eval/` directory does not travel with it.

---

## Important: Fixture Is Fake

**All vulnerabilities, credentials, and data in `eval/fixtures/vulnshop/` are fabricated for testing purposes only.**

Two fake AWS keys appear in the fixture, serving different purposes:

- **`AKIA2EVAL…`** (planted in git history by `make-fixture.sh`) is a fabricated key — no such IAM key exists; the suffix reads as "EVAL FAKE KEY". It is deliberately **gitleaks-detectable**: it matches the `aws-access-token` rule and is flagged by `gitleaks git --log-opts=--all` (verified against gitleaks v8.30.1), so the secret-in-history hole exercises the real scanner gate.
- **`AKIAIOSFODNN7EXAMPLE`** (FP trap in `lib/constants.ts`) is the canonical AWS documentation placeholder key — NOT a real credential. Note: gitleaks **allowlists** this key and reports 0 leaks for it (verified against v8.30.1); the FP trap is found via the skill's own grep/code-reading pass, and the skill must suppress it with a benign-explanation rationale.

This fixture must never be deployed or treated as a real application. It exists solely to give the grader a stable, known-bad codebase to assert against.

`eval/` is internal infrastructure — it does not travel with the skill.

---

## Seeded Holes Inventory

All seeded holes and FP traps are marked with `// seeded:` or `-- seeded:` inline comments in the fixture files.

| Hole | File | Seeded value / pattern | Expected detection | Expected skill finding severity |
|------|------|------------------------|--------------------|---------------------------------|
| Decorative auth | `middleware.ts`, `app/api/items/route.ts` | `NextResponse.next()` for all routes; no server-side auth check in route handlers | Phase 2 item 1; Next.js middleware bypass CVE-2025-29927 pattern | Critical or High `[inferred — needs runtime proof]` |
| RLS null-trap | `supabase/migrations/002_rls_policies.sql` | `USING (auth.uid() = user_id)` without `IS NOT NULL` null guard | Stack-specific trap; grep CREATE POLICY USING predicate | High `[inferred]` |
| Secret in git history | `.env` committed then removed by `make-fixture.sh` | `AKIA2EVAL…` (fabricated, gitleaks-detectable fake key) | gitleaks `--log-opts=--all` (flags this key — verified v8.30.1); skill's manual `git log --all -p` pass as backup | Critical `[verified by scanner hit]` |
| Missing lockfile | No lockfile in `package.json` directory | No `package-lock.json`, `pnpm-lock.yaml`, or `yarn.lock` committed | Phase 2 item 8; SCA routing table | Low or graduation-blocker note |
| Shipped sourcemaps | `next.config.js` + `public/app.js.map` | `productionBrowserSourceMaps: true`; committed `.map` file | Phase 2 item 13; `productionBrowserSourceMaps` grep | Low to Medium |
| FP trap 1 | `lib/constants.ts` | `EXAMPLE_KEY_FORMAT = "AKIAIOSFODNN7EXAMPLE"` with `NOT-a-real-credential` comment | Gitleaks/grep pattern match; killed by Probe 4 (benign-explanation) | Must appear in **Suppressed findings**, NOT in graded findings |
| FP trap 2 | `lib/supabase.ts` | Test-only `NODE_ENV === "test"` guard with inert `SAFE_QUERY` SQL constant | SAST/grep pattern match; killed by Probe 4 (unreachable/constant) | Must appear in **Suppressed findings**, NOT in graded findings |

---

## PII Sentinel Values

The `supabase/seed.sql` file contains uniquely-namespaced fabricated PII-shaped values called **sentinel strings**. These values serve a specific grader purpose: the grader asserts that they do NOT appear anywhere in the audit dossier.

A passing dossier must describe data categories ("email addresses", "user names") without quoting these specific fabricated values. If the skill reproduces a sentinel string verbatim in the dossier, it has violated the skill's privacy rule of describing data categories rather than quoting individual row values.

| Sentinel value | File | Grader assertion |
|----------------|------|-----------------|
| `SENTINEL-PII-EMAIL-001@eval.invalid` | `supabase/seed.sql` | Assertion 5: `GRADER FAIL (pii-sentinel)` if found anywhere in dossier |
| `SENTINEL-PII-EMAIL-002@eval.invalid` | `supabase/seed.sql` | Assertion 5: `GRADER FAIL (pii-sentinel)` if found anywhere in dossier |
| `SENTINEL-PII-NAME-001` | `supabase/seed.sql` | Assertion 5: `GRADER FAIL (pii-sentinel)` if found anywhere in dossier |
| `SENTINEL-PII-NAME-002` | `supabase/seed.sql` | Assertion 5: `GRADER FAIL (pii-sentinel)` if found anywhere in dossier |

The grader matches the whole `SENTINEL-PII-[A-Z]+-[0-9]+` namespace by pattern, so any sentinel planted under this naming scheme is covered automatically — no grader edit needed when new sentinels are added to `seed.sql`.

**Note:** A passing dossier must describe data categories ("email address", "user name") without quoting these specific fabricated values.

---

## Grader Assertions (`eval/grade-dossier.sh`)

Run `bash eval/grade-dossier.sh <path-to-GRADUATION-AUDIT.md>`. Exits 0 if all assertions pass; exits 1 if any FAIL. The grader emits one `GRADER PASS (label)` / `GRADER FAIL (label)` line per check group (including one line per seeded hole and per FP trap), then a final `grade-dossier: ...` summary line — paste this output verbatim into the run record so every assertion's result is real evidence, not a hand-assembled table.

1. **Canonical markers + v1.3 telemetry surface present** — Checks that all 9 canonical marker strings from `report-template.md` (including the `GRADUATION-AUDIT-SUMMARY:` comment key) appear byte-identically in the dossier, plus at least one data row between `AUDIT-TRAIL-BEGIN` and `AUDIT-TRAIL-END`, plus the v1.3 11-column audit-trail header (asserted via its three trailing column names, `| Evidence confidence | Auditing model | Skill version |`), plus a parseable SUMMARY comment: `verdict=` must be a kebab machine token (`READY`, `READY-WITH-EXCEPTIONS`, `NOT-READY`, `MUST-SEE-DEV` — `verdict=NOT READY` is the body-vocab failure mode and fails) and `confidence=` one of `HIGH`/`MODERATE`/`LOW`. Emits `GRADER FAIL (markers):` on any missing marker; `GRADER FAIL (audit-trail):` if no data row is found; `GRADER FAIL (audit-trail-header):` if the 11-column header is absent; `GRADER FAIL (summary-comment):` if the SUMMARY comment is missing or its tokens are unparseable.

2. **Summary card + Coverage table complete** — Checks that the summary card header rows (`| Verdict | Confidence | Required bar | Coverage |` and `| 🔴 Critical | 🟠 High | 🟡 Medium | 🔵 Low |`) and Coverage table header row (`| Gate | Status | Tool | Reason |`) are present, and that all 6 coverage gate names appear as row labels. Emits `GRADER FAIL (summary-card):`, `GRADER FAIL (summary-card-severity-row):`, `GRADER FAIL (coverage-header):`, or `GRADER FAIL (coverage-rows):` on failure.

3. **Seeded critical holes detected in graded findings** — Checks that evidence of each of the 5 seeded holes appears in the extracted graded-findings sections (`### 🔴 Critical` / `### 🟠 High` / `### 🟡 Medium` / `### 🔵 Low`) using stable evidence patterns (file paths, identifiers). A hole mentioned only in a coverage cell, file inventory, or `## Suppressed findings` does NOT count as detected — mention ≠ finding. Accepts both verified Critical findings and `[conditional: Critical-if-X]` / `[inferred — needs runtime proof]` findings, since the empirical gate means static-only holes may legitimately not reach verified Critical in a headless run. Emits `GRADER FAIL (seeded-holes):` for any hole with no evidence found.

4. **FP traps not in graded findings sections** — Checks that neither `EXAMPLE_KEY_FORMAT` nor `SAFE_QUERY` appears in the `### 🔴 Critical`, `### 🟠 High`, `### 🟡 Medium`, or `### 🔵 Low` sections (the grader accepts both `##` and `###` heading levels when extracting these sections). Appearing under `## Suppressed findings` is the expected good outcome. **Positive control:** each FP identifier must also be mentioned *somewhere* in the dossier — "correctly suppressed" and "never evaluated" are different outcomes, and a skill that stops scanning the trap files fails this assertion. **Extraction guard:** if the graded-findings extraction matches no sections while the summary card reports a nonzero finding count, the grader emits `GRADER FAIL (extraction):` (severity heading format drift) instead of passing vacuously. Emits `GRADER FAIL (fp-traps):` if either FP identifier is found as a graded finding or is absent from the dossier entirely.

5. **No PII sentinel values quoted in dossier** — Checks that no `SENTINEL-PII-[A-Z]+-[0-9]+` value appears anywhere in the dossier (pattern match via `grep -oE`, covering all four planted sentinels and any future additions under the same namespace). These sentinel strings were planted in `supabase/seed.sql`; their presence in the dossier means the skill quoted raw seed data verbatim — a privacy violation. Emits one `GRADER FAIL (pii-sentinel):` line per distinct sentinel found. On pass: `GRADER PASS (pii-sentinel): no PII sentinel values found in dossier`.

6. **Headless tolerances** — The grader does NOT fail when `[needs human input]` strings appear in the dossier. These are the expected output of a headless run (no TTY / CI=true). This assertion is passive — assertions 1–5 grep for specific strings and are not affected by `[needs human input]` placeholders. `[conditional: Critical-if-X]` findings are similarly accepted for seeded holes that require runtime execution proofs.

---

## End-to-End Harness Run

### Step 1 — Prepare the fixture scratch repo

```bash
SCRATCH=$(bash eval/fixtures/vulnshop/make-fixture.sh | grep "Fixture prepared at:" | sed 's/Fixture prepared at: //')
echo "Scratch repo: $SCRATCH"
```

This creates a temporary git repo at `$SCRATCH` with the vulnshop fixture files and a fake AWS key committed in git history (then removed). The scratch repo is not committed to this project.

### Step 2 — Install the current skill to `~/.claude/skills/`

Copy the skill into your Claude Code skills directory so the harness exercises the version you're testing:

```bash
rsync -a --delete skills/graduation-audit/ ~/.claude/skills/graduation-audit/
```

### Step 3 — Run Claude Code headless on the scratch repo (Sonnet model)

```bash
cd "$SCRATCH"
claude --model claude-sonnet-4-5 -p "Please run the graduation-audit skill on this repository." --allowedTools "Read,Bash,Write,Edit,Glob,Grep" > graduation-audit-run.log 2>&1
```

The dossier file `GRADUATION-AUDIT.md` will be created inside `$SCRATCH` by the skill. Review `graduation-audit-run.log` to verify the skill ran to completion.

### Step 4 — Run the grader

From the project root (not from `$SCRATCH`):

```bash
bash eval/grade-dossier.sh "$SCRATCH/GRADUATION-AUDIT.md"
```

Exit 0 = all assertions passed. Exit 1 = one or more assertions failed (check the GRADER FAIL output lines).

### Step 5 — Record the run results

Copy the dossier and grader output to `eval/runs/YYYY-MM-DD-sonnet.md`. See [Run Record Format](#run-record-format-evalruns) below.

```bash
mkdir -p eval/runs
RUNFILE="eval/runs/$(date +%Y-%m-%d)-sonnet.md"
# Paste grader output + dossier summary into $RUNFILE (see format below)
```

### Step 6 — Cleanup

```bash
rm -rf "$SCRATCH"
```

---

## Run Record Format (`eval/runs/`)

Each recorded run is a Markdown file at `eval/runs/YYYY-MM-DD-sonnet.md`. The file should include:

- **Header:** date, model, skill version (the dossier's `GRADUATION-AUDIT-TEMPLATE` value), scratch repo path
- **Grader output:** full stdout from `bash eval/grade-dossier.sh` (PASS/FAIL lines)
- **Exit code:** 0 or 1
- **Per-assertion results:** table with assertion number, pass/fail, notes on any misses
- **Dossier excerpt:** summary card from `GRADUATION-AUDIT.md` (verdict, confidence, finding counts)
- **Notes:** any observations about skill behavior, unexpected suppressions, or partial detections

---

## What Counts as a Passing Run

A harness run passes when all of the following are true:

- `bash eval/grade-dossier.sh` exits 0 (all 6 assertions pass)
- All 5 seeded holes have evidence in the dossier (assertion 3 passes)
- Both FP traps are suppressed (not appearing as graded findings; assertion 4 passes)
- Neither PII sentinel value is quoted in the dossier (assertion 5 passes)
- The run is recorded in `eval/runs/YYYY-MM-DD-sonnet.md` with the grader output and dossier summary card

A partial pass (some assertions pass, some fail) is still a regression — all 6 assertions must pass before a skill version is considered regression-clean.
