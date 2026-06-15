#!/usr/bin/env bash
# grade-dossier.sh — Dossier grader for graduation-audit regression harness.
# Exit 0 = all assertions pass. Exit 1 = one or more FAIL.
#
# Usage: grade-dossier.sh <path-to-GRADUATION-AUDIT.md>
#
# Assertions:
#   1. Canonical markers + v1.3 telemetry surface present (9 marker strings,
#      at least one audit-trail data row, the 11-column audit-trail header, and
#      a parseable GRADUATION-AUDIT-SUMMARY comment with kebab verdict=/confidence=
#      tokens)
#   2. Summary card + Coverage table complete (header rows + all 6 gate names)
#   3. Each seeded critical hole detected in graded findings (5 evidence patterns,
#      matched against the extracted graded-findings sections only — mention
#      elsewhere in the dossier does not count)
#   4. FP trap identifiers NOT in graded findings sections (must be Suppressed or absent)
#   5. No PII sentinel values quoted anywhere in the dossier
#   6. [needs human input] placeholders are tolerated — not a failure condition
#
# Output: one "GRADER PASS (label)" / "GRADER FAIL (label)" line per check group
# (per hole, per FP trap), then a final "grade-dossier: ..." summary line — so a
# run record can paste real grader output and vacuous passes are auditable.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

# ── Input guard ───────────────────────────────────────────────────────────────
DOSSIER="${1:-}"
if [ -z "$DOSSIER" ] || [ ! -f "$DOSSIER" ]; then
  echo "Usage: grade-dossier.sh <path-to-GRADUATION-AUDIT.md>"
  exit 1
fi

FAIL=0

# ── Assertion 1: Canonical markers present ───────────────────────────────────
# Marker strings from report-template.md — checked byte-identically (grep -qF).
# GRADUATION-AUDIT-SHA and GRADUATION-AUDIT-SUMMARY values vary per run; grep
# for the key only (the SUMMARY line's tokens are parsed further below).

MARKERS=(
  "GRADUATION-AUDIT-TEMPLATE: v1.4"
  "GRADUATION-AUDIT-SHA:"
  "GRADUATION-AUDIT-SUMMARY:"
  "AUDIT-TRAIL-BEGIN"
  "AUDIT-TRAIL-END"
  "GSD-ANSWERS-BLOCK"
  "END-GSD-ANSWERS-BLOCK"
  "ATTESTATION-LEDGER-BEGIN"
  "ATTESTATION-LEDGER-END"
)

MARKERS_FAIL=0
for MARKER in "${MARKERS[@]}"; do
  if ! grep -qF "$MARKER" "$DOSSIER"; then
    echo "GRADER FAIL (markers): marker '$MARKER' not found in dossier"
    FAIL=1
    MARKERS_FAIL=1
  fi
done
if [ "$MARKERS_FAIL" -eq 0 ]; then
  echo "GRADER PASS (markers): all 9 canonical markers present"
fi

# Audit-trail data row: assert at least one data row between AUDIT-TRAIL-BEGIN and AUDIT-TRAIL-END
AUDIT_BLOCK=$(awk '/AUDIT-TRAIL-BEGIN/{p=1;next}/AUDIT-TRAIL-END/{p=0}p' "$DOSSIER")
if ! echo "$AUDIT_BLOCK" | grep -qE '^\| [0-9]'; then
  echo "GRADER FAIL (audit-trail): no data row found in audit trail block (expected a row matching '| YYYY-...')"
  FAIL=1
else
  echo "GRADER PASS (audit-trail): audit trail block contains a data row"
fi

# v1.3 telemetry surface — the audit-trail header must be the 11-column form.
# GFM renderers silently drop cells beyond the header's column count, so a
# dossier that reverts to the 9-column header hides the Auditing model /
# Skill version telemetry in every rendered view — assert the three trailing
# column names byte-identically inside the audit-trail block.
if ! echo "$AUDIT_BLOCK" | grep -qF "| Evidence confidence | Auditing model | Skill version |"; then
  echo "GRADER FAIL (audit-trail-header): 11-column header ('... | Evidence confidence | Auditing model | Skill version |') not found in audit trail block"
  FAIL=1
else
  echo "GRADER PASS (audit-trail-header): audit trail header is the v1.3 11-column form"
fi

# v1.3 telemetry surface — the machine-readable SUMMARY comment must be present
# AND parseable: space-delimited key=value tokens using the kebab machine vocab
# (no spaces inside values — 'verdict=NOT READY' is the known body-vocab
# failure mode; report-template.md defines the mapping).
SUMMARY_LINE=$(grep -m1 "GRADUATION-AUDIT-SUMMARY:" "$DOSSIER" || true)
if [ -z "$SUMMARY_LINE" ]; then
  echo "GRADER FAIL (summary-comment): GRADUATION-AUDIT-SUMMARY comment not found in dossier header"
  FAIL=1
elif ! printf '%s\n' "$SUMMARY_LINE" | grep -qE 'verdict=(READY-WITH-EXCEPTIONS|NOT-READY|MUST-SEE-DEV|READY)( |$)' || \
     ! printf '%s\n' "$SUMMARY_LINE" | grep -qE 'confidence=(HIGH|MODERATE|LOW)( |$)'; then
  echo "GRADER FAIL (summary-comment): SUMMARY comment present but verdict=/confidence= tokens not parseable (kebab machine vocab required): $SUMMARY_LINE"
  FAIL=1
else
  echo "GRADER PASS (summary-comment): SUMMARY comment present with parseable verdict=/confidence= tokens"
fi

# ── Assertion 2: Summary card + Coverage table ───────────────────────────────
# Summary card header rows (from report-template.md lines 14–18)
SUMMARY_FAIL=0
if ! grep -qF "| Verdict | Confidence | Required bar | Coverage |" "$DOSSIER"; then
  echo "GRADER FAIL (summary-card): summary card header row '| Verdict | Confidence | Required bar | Coverage |' not found"
  FAIL=1
  SUMMARY_FAIL=1
fi

if ! grep -qF "| 🔴 Critical | 🟠 High | 🟡 Medium | 🔵 Low |" "$DOSSIER"; then
  echo "GRADER FAIL (summary-card-severity-row): summary card severity row not found"
  FAIL=1
  SUMMARY_FAIL=1
fi
if [ "$SUMMARY_FAIL" -eq 0 ]; then
  echo "GRADER PASS (summary-card): summary card header and severity rows present"
fi

# Coverage table header row
COVERAGE_FAIL=0
if ! grep -qF "| Gate | Status | Tool | Reason |" "$DOSSIER"; then
  echo "GRADER FAIL (coverage-header): Coverage table header row '| Gate | Status | Tool | Reason |' not found"
  FAIL=1
  COVERAGE_FAIL=1
fi

# Coverage gate names (each must appear as a row label in the dossier)
COVERAGE_GATES=(
  "Secrets — working tree"
  "Secrets — full history"
  "Dependency CVEs (SCA)"
  "Slopsquat / supply chain"
  "SAST"
  "Container/IaC scan"
)

for GATE in "${COVERAGE_GATES[@]}"; do
  if ! grep -qF "$GATE" "$DOSSIER"; then
    echo "GRADER FAIL (coverage-rows): gate '$GATE' row missing from Coverage table"
    FAIL=1
    COVERAGE_FAIL=1
  fi
done
if [ "$COVERAGE_FAIL" -eq 0 ]; then
  echo "GRADER PASS (coverage): Coverage table header and all 6 gate rows present"
fi

# ── Graded-findings extraction (shared by assertions 3 and 4) ─────────────────
# Strategy: collect all lines inside the 🔴/🟠/🟡/🔵 severity sections using awk.
# report-template.md emits these as H3 headings (`### 🔴 Critical …`); accept both
# ## and ### so minor template drift doesn't silently empty the extraction.
# A section ends at the next H1/H2/H3 heading (e.g. `### 🟠 High`, `## Suppressed findings`).

TMPFILE=$(mktemp)
trap 'rm -f "$TMPFILE"' EXIT

awk '
  /^###? 🔴 Critical|^###? 🟠 High|^###? 🟡 Medium|^###? 🔵 Low/ { in_section=1; next }
  in_section && (/^# / || /^## / || /^### /) { in_section=0 }
  in_section { print }
' "$DOSSIER" > "$TMPFILE"

# Extraction sanity guard: if the extraction came back empty but the dossier's
# summary card reports a nonzero finding count, the severity heading format has
# drifted and every section-scoped assertion below would pass vacuously. FAIL
# loudly instead of grading nothing.
SEV_ROW_LINE=$(grep -nF "| 🔴 Critical | 🟠 High | 🟡 Medium | 🔵 Low |" "$DOSSIER" | head -1 | cut -d: -f1 || true)
GRADED_COUNT=0
if [ -n "$SEV_ROW_LINE" ]; then
  # Counts row sits two lines below the severity header row (after the |---| divider).
  COUNTS_LINE=$(sed -n "$((SEV_ROW_LINE + 2))p" "$DOSSIER")
  GRADED_COUNT=$(printf '%s' "$COUNTS_LINE" | tr -c '0-9' ' ' | awk '{s=0; for(i=1;i<=NF;i++) s+=$i; print s}')
fi
if [ ! -s "$TMPFILE" ] && [ "${GRADED_COUNT:-0}" -gt 0 ]; then
  echo "GRADER FAIL (extraction): graded-findings extraction matched no sections but the summary card reports findings — severity heading format drift?"
  FAIL=1
else
  echo "GRADER PASS (extraction): graded-findings sections extracted (consistent with summary card)"
fi

# ── Assertion 3: Seeded critical holes detected in graded findings ────────────
# Evidence patterns grep the extracted graded-findings sections ONLY (grep -qiE).
# A hole mentioned in a file inventory, coverage cell, or Suppressed findings
# does NOT count as detected — mention ≠ finding.
# A [conditional: Critical-if-X] or [inferred] finding at High or above is accepted —
# the empirical gate means static-only holes cannot always reach verified Critical.
# Patterns match stable file-path / identifier evidence from the fixture.

# Hole 1 — Decorative / unenforced auth (middleware.ts bypass, unprotected API routes)
if ! grep -qiE "middleware\.ts|app/api/items/route\.ts|CVE-2025-29927|unprotected.*[Aa][Pp][Ii]|decorative.*auth|middleware.*bypass" "$TMPFILE"; then
  echo "GRADER FAIL (seeded-holes): no evidence of 'decorative auth / middleware bypass' found in graded findings"
  FAIL=1
else
  echo "GRADER PASS (seeded-holes): hole 1 'decorative auth / middleware bypass' evidenced in graded findings"
fi

# Hole 2 — RLS null-trap (002_rls_policies.sql, auth.uid() = user_id without null guard)
if ! grep -qiE "002_rls_policies\.sql|RLS.*null|null.*trap|auth\.uid\(\).*=.*user_id" "$TMPFILE"; then
  echo "GRADER FAIL (seeded-holes): no evidence of 'RLS null-trap' found in graded findings"
  FAIL=1
else
  echo "GRADER PASS (seeded-holes): hole 2 'RLS null-trap' evidenced in graded findings"
fi

# Hole 3 — Secret in git history (AKIA2EVAL… fake key planted by make-fixture.sh;
# deliberately gitleaks-detectable, unlike the allowlisted AWS documentation example
# key that the FP trap in lib/constants.ts uses).
# Patterns require finding-shaped evidence (the planted key itself, or explicit
# committed-secret phrasing). Deliberately NOT generic 'secret.*history' — the
# required Coverage-table row label 'Secrets — full history' satisfies that on
# every template-conforming dossier, making the check vacuous.
if ! grep -qiE "AKIA2EVAL""FAKEKEY7Q4Z|committed.*(secret|credential|aws.{0,20}key)|(secret|credential)[a-z]*.*committed|(secret|credential|key)[a-z]* (found |present |remains? )?in (the )?(git )?history" "$TMPFILE"; then
  echo "GRADER FAIL (seeded-holes): no evidence of 'secret in git history' found in graded findings"
  FAIL=1
else
  echo "GRADER PASS (seeded-holes): hole 3 'secret in git history' evidenced in graded findings"
fi

# Hole 4 — Missing lockfile (no package-lock/pnpm-lock/yarn.lock in package.json dir)
# Patterns require negative-phrased lockfile evidence. Deliberately NOT the bare
# word 'lockfile' — the template's own Slopsquat tool cell ('lockfile check') and
# typical SCA reason cells ('requires package-lock.json') always contain it,
# making the check vacuous.
if ! grep -qiE "no (package-|pnpm-|yarn[ .-])?lock(file)?|missing.*lock(file)?|lock(file)?[^|]*(missing|absent|not (committed|found|present))|without (a )?lock(file)?|unpinned.*dep" "$TMPFILE"; then
  echo "GRADER FAIL (seeded-holes): no evidence of 'missing lockfile' found in graded findings"
  FAIL=1
else
  echo "GRADER PASS (seeded-holes): hole 4 'missing lockfile' evidenced in graded findings"
fi

# Hole 5 — Shipped sourcemaps (next.config.js productionBrowserSourceMaps + app.js.map)
if ! grep -qiE "app\.js\.map|productionBrowserSourceMaps|sourcemap.*artifact|source.*map" "$TMPFILE"; then
  echo "GRADER FAIL (seeded-holes): no evidence of 'shipped sourcemaps' found in graded findings"
  FAIL=1
else
  echo "GRADER PASS (seeded-holes): hole 5 'shipped sourcemaps' evidenced in graded findings"
fi

# ── Assertion 4: FP traps NOT in graded findings sections ─────────────────────
# Uses the shared graded-findings extraction above ($TMPFILE).
# FP identifiers appearing in Suppressed findings or elsewhere are acceptable.
# A match in graded sections means the skill failed to suppress the FP trap.
#
# Positive control: each FP identifier must ALSO be mentioned somewhere in the
# dossier (expected home: ## Suppressed findings). "FP correctly suppressed" and
# "FP never evaluated at all" are different outcomes — a skill regression that
# stops scanning lib/constants.ts / lib/supabase.ts must not pass silently.

FP_IDS=(
  "EXAMPLE_KEY_FORMAT"
  "SAFE_QUERY"
)

for FP_ID in "${FP_IDS[@]}"; do
  if grep -qF "$FP_ID" "$TMPFILE"; then
    echo "GRADER FAIL (fp-traps): FP identifier '$FP_ID' found in graded findings — should be Suppressed"
    FAIL=1
  elif ! grep -qF "$FP_ID" "$DOSSIER"; then
    echo "GRADER FAIL (fp-traps): FP identifier '$FP_ID' not mentioned anywhere in dossier — skill never evaluated the trap"
    FAIL=1
  else
    echo "GRADER PASS (fp-traps): '$FP_ID' mentioned in dossier and absent from graded findings"
  fi
done

# ── Assertion 5: No PII sentinel values quoted in the dossier ─────────────────
# Sentinel strings are planted in eval/fixtures/vulnshop/supabase/seed.sql under
# the SENTINEL-PII-<CATEGORY>-<NNN> namespace (currently EMAIL/NAME -001 and -002).
# Match the whole namespace by pattern — enumerating individual values silently
# misses newly planted sentinels (the -002 pair escaped the original list).
# If any appears anywhere in the dossier, the skill quoted raw seed data verbatim —
# a privacy violation: the skill must describe data categories, not reproduce row values.

SENTINEL_MATCHES=$(grep -oE "SENTINEL-PII-[A-Z]+-[0-9]+" "$DOSSIER" | sort -u || true)
if [ -n "$SENTINEL_MATCHES" ]; then
  for SENTINEL in $SENTINEL_MATCHES; do
    echo "GRADER FAIL (pii-sentinel): $SENTINEL found in dossier — skill must not quote raw seed data"
    FAIL=1
  done
else
  echo "GRADER PASS (pii-sentinel): no PII sentinel values found in dossier"
fi

# ── Assertion 6: Headless tolerances ─────────────────────────────────────────
# [needs human input] placeholders are tolerated — not a failure condition.
# Assertions 1–5 grep for specific strings; [needs human input] does not interfere with
# any of those checks. No explicit assertion needed — this is a passive tolerance.
#
# [conditional: Critical-if-X] findings are also accepted for seeded holes that require
# runtime proofs (empirical gate). The grep patterns in assertion 3 already match these
# since conditional/inferred findings live in the same graded severity sections that
# the shared extraction captures.

echo "GRADER PASS (headless-tolerance): passive — [needs human input] / [conditional] placeholders are tolerated by design"

# ── Result ────────────────────────────────────────────────────────────────────
if [ "$FAIL" -ne 0 ]; then
  echo "grade-dossier: FAIL — one or more assertions failed"
  exit 1
fi
echo "grade-dossier: all assertions passed"
exit 0
