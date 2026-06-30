# Restructure Constraints — Hard Invariants for the Layered Dossier

This is the single source of truth for what must NOT change when the dossier is reorganized into its layered, three-audience shape. However the dossier is laid out — plain-language layer first, dual-register findings, the developer record last — these invariants hold. The deploy lint (`scripts/pre-deploy-lint.sh`) and the dossier grader (`eval/grade-dossier.sh`) mechanically enforce a *subset* of these invariants today — specifically the marker byte-identity and the grader's exact-string assertions. The structural rules (the no-`<details>` rule, the never-collapse/content-placement list, and severity-prefix exactness) are enforced by the dedicated structural lint gates added alongside the template restructure; until those gates land they are human-reviewed contract rules checked against this file. This file is the human-readable contract behind all of them. Re-check this file before changing any template structure.

---

## Contents

- The 9 byte-identical markers (and the 5 files they span)
- Version-stamp coordination gate
- Grader exact-string assertions
- The four severity-heading prefixes + the no-sub-heading-inside-severity rule
- The no-collapsible-block rule
- Content that must never be collapsed or moved below the divider

## The 9 byte-identical markers (and the 5 files they span)

The dossier carries nine machine-greppable markers. Re-run migration, the bookkeeping script, the deploy lint, and the grader all locate content by grepping these strings, so each one must remain **byte-identical** everywhere it appears. The first eight are **required** in every dossier; `GRADUATION-AUDIT-SUMMARY` is **optional** (it is written by current template runs; older dossiers legitimately lack it and must still verify clean).

| # | Marker | Required? | Role |
|---|--------|-----------|------|
| 1 | `GSD-ANSWERS-BLOCK` | required | Opens the builder-answer block to preserve |
| 2 | `END-GSD-ANSWERS-BLOCK` | required | Closes the builder-answer block |
| 3 | `ATTESTATION-LEDGER-BEGIN` | required | Opens the attested-fixes ledger to preserve |
| 4 | `ATTESTATION-LEDGER-END` | required | Closes the attested-fixes ledger |
| 5 | `AUDIT-TRAIL-BEGIN` | required | Opens the accumulated run-history to preserve + append |
| 6 | `AUDIT-TRAIL-END` | required | Closes the audit-trail block |
| 7 | `GRADUATION-AUDIT-TEMPLATE` | required | Detects the template version for migration dispatch |
| 8 | `GRADUATION-AUDIT-SHA` | required | Diff base for the incremental re-run |
| 9 | `GRADUATION-AUDIT-SUMMARY` | optional | Machine-readable summary line (verdict, counts, routing) |

These nine markers must stay byte-identical across all **five** files that read or embed them:

1. `SKILL.md`
2. `references/report-template.md`
3. `references/rerun-migration.md`
4. `scripts/dossier-bookkeeping.sh`
5. `eval/grade-dossier.sh`

Renaming any marker — or shortening or paraphrasing the comment text that surrounds it — requires a template version bump, a matching migration sub-section in `references/rerun-migration.md`, and coordinated updates across all five files in one change. A marker that drifts in only one file silently breaks re-run migration, the bookkeeping script, the deploy lint, or the grader.

*Note: `GA-NNN` (e.g. `GA-001`) is a per-finding identity token on each finding's tag line, not a fenced block marker. Preserve it verbatim as the stable cross-run match key — it is matched per finding line, never grepped as a section boundary. The `verify-id-preservation` gate (`bash scripts/dossier-bookkeeping.sh verify-id-preservation <prior-snapshot> GRADUATION-AUDIT.md`) mechanically asserts that no prior GA-NNN is dropped or renumbered across re-runs.*

---

## ⛔ Version-stamp coordination gate (apply the version bump as one change)

The template-version stamp must be bumped in lockstep across every file that **writes or asserts** it. Whenever the current template version changes, that single change MUST update all of:

1. `SKILL.md` — the first-run stamp it writes into new dossiers
2. `references/report-template.md` — the stamped template body
3. `scripts/dossier-bookkeeping.sh` — the bookkeeping that writes/reads the stamp
4. `eval/grade-dossier.sh` — the grader's asserted version string

…together with the matching migration sub-section in `references/rerun-migration.md` that detects the prior version and stamps the new one.

**Never deploy a skill whose migration stamps a template version that the rest of the toolchain (template, bookkeeping, grader) does not yet write or accept.** If the migration map can stamp a version the template/bookkeeping/grader do not yet emit or assert, a re-run will produce a dossier that the grader then fails and the bookkeeping cannot round-trip. Treat the stamp bump as atomic across these five surfaces — do not ship a partial bump.

---

## Grader exact-string assertions (must survive any reorder)

The dossier grader matches these strings with an exact, fixed-string check (`grep -qF`). Paraphrasing, reformatting, or reordering the cells of any of them anywhere in the template breaks the grader. A reordered or restyled summary card may sit beside these, but each of these strings must still appear verbatim in the document.

**Summary-card header row** — must appear byte-for-byte:

```
| Verdict | Confidence | Required bar | Coverage |
```

**Severity-counts row** — must appear byte-for-byte (it is also the screen-reader-critical row; never collapse it to bare circles):

```
| 🔴 Critical | 🟠 High | 🟡 Medium | 🔵 Low |
```

**Coverage-table header row** — must appear byte-for-byte:

```
| Gate | Status | Tool | Reason |
```

**The six Coverage gate names** — each must appear verbatim as a row label; do not rename them even for a "cleaner" table:

- `Secrets — working tree`
- `Secrets — full history`
- `Dependency CVEs (SCA)`
- `Slopsquat / supply chain`
- `SAST`
- `Container/IaC scan`

**The 11-column audit-trail header's trailing cells** — the audit-trail header must remain the 11-column form; assert its three trailing cells byte-for-byte (a renderer silently drops cells beyond the header's column count, hiding the model and version telemetry):

```
| Evidence confidence | Auditing model | Skill version |
```

**The machine-readable summary-comment vocabulary** — the `GRADUATION-AUDIT-SUMMARY` comment's `verdict=` and `confidence=` tokens are parsed against a fixed kebab-case vocabulary (space-delimited `key=value`, never a space inside a value):

- `verdict=` one of: `READY-WITH-EXCEPTIONS`, `NOT-READY`, `MUST-SEE-DEV`, `READY`
- `confidence=` one of: `HIGH`, `MODERATE`, `LOW`

These kebab tokens are the machine values, NOT the body vocabulary. The body says `NOT READY` / `MUST SEE A DEVELOPER`; the comment says `NOT-READY` / `MUST-SEE-DEV`. Keep the mapping intact.

---

## The four severity-heading prefixes + the no-sub-heading-inside-severity rule

The graded findings live under four severity headings. The grader's section extractor anchors on the heading **prefix only**:

- `### 🔴 Critical`
- `### 🟠 High`
- `### 🟡 Medium`
- `### 🔵 Low`

**Trailing descriptive text after the prefix is permitted and expected.** The extractor matches the prefix and ignores everything after it on the heading line, so the template's descriptive suffixes are fine — for example `### 🔴 Critical — fix before ANY further sharing`, `### 🟡 Medium *(...)*`, and `### 🔵 Low / informational *(...)*`. Only `### 🟠 High` is bare. Keep each prefix byte-exact (the emoji + the severity word); the trailing text is free.

**No-sub-heading-inside-severity rule:** Inside a severity section — from its `###` prefix down to the next `###` heading — no `#`, `##`, or `###` heading may appear. The extractor runs each section from its severity prefix to the **next** `###` heading; a `###` inside the section truncates the extraction at that point and silently empties (or partially empties) the graded findings, so the seeded-hole and false-positive assertions can pass vacuously. Finding titles must therefore be **bold text** (e.g. `**GA-003 · Cross-tenant reads**`) or a leading bullet — or at most `####` — never `###`. The same applies to any content nested under a finding: the extractor is line-based and does not understand nesting, so a stray `###` anywhere in the section breaks it.

---

## The no-collapsible-block rule

No `<details>` element or HTML accordion may wrap any finding or any content in the published template. A count of `<details>` occurrences in the published template must be zero.

Rationale (locked decision): collapsibles break in-page text search (Ctrl+F) in some browsers, break anchor navigation and nested callouts, add parse noise for the AI reader, and render unreliably in the Claude Code viewer. The mechanism for progressive disclosure is a `> Technical detail:` blockquote beneath the plain lead — never a `<details>` block, and never a `###` sub-heading (see the severity rule above).

---

## Content that must never be collapsed or moved below the divider

The following content stays fully visible and stays in its correct layer. Any of it placed inside a collapsible block, or moved below the "builders can stop here" divider except in its correct later-layer position, is a structural defect. (Content that belongs in the developer record must be the **first** thing there, not buried at the bottom.)

| Content | Why it stays visible |
|---|---|
| Verdict banner + open finding counts by severity | The headline; collapsing it defeats the purpose |
| The two-axis label key (severity vs. fix-lane) | Without it, all emoji labels are uninterpretable |
| The Triage list (🟢/🔧/🛑 buckets with counts) | The builder's primary action list |
| "Builders can stop here" divider + Builder checkpoint verdict | The hard boundary that routes the builder correctly |
| AI-Ops Review Signal + its Basis line | Mandatory for the fleet-triage workflow |
| Handoff → Outstanding (🛑 needs-dev list) | The developer's primary entry point — must be visible on scroll |
| Attestation ledger | Human-rotation records; must be findable without expanding |
| Audit trail | Re-run provenance; must persist byte-identically |
| Load-bearing assumptions | Changes the grade of every finding that depends on them; the developer must see these |
| Dangerous-paths map (Reviewer-time column) | The developer's time-budgeting tool |
| Suppressed findings section | The trust-earning list — if it's collapsed, the developer doesn't know what was checked |
| Runtime authz tests block | The runtime authorization probe block |

---

*Enforcement: the deploy lint and the dossier grader mechanically enforce only the marker byte-identity and the grader's exact-string assertions above. The structural rules (the no-`<details>` rule, the never-collapse/content-placement list, and severity-prefix exactness) are enforced by the dedicated structural lint gates added alongside the template restructure; until those land they are human-reviewed contract rules. Every restructuring of the template must re-check this file before changing structure, and must run the deploy lint and the eval harness before the change ships.*
