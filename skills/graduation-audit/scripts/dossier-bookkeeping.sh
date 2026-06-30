#!/usr/bin/env bash
# dossier-bookkeeping.sh — mechanizes the mechanical state-bookkeeping steps of the
# re-run procedure: marker verification, template-version detection, GA-NNN ID
# assignment, and audit-trail row append. This script is the primary path; the
# prose steps in references/rerun-migration.md are the documented fallback.
#
# Usage: bash scripts/dossier-bookkeeping.sh <subcommand> [args]
#   verify-markers  <dossier-file>                         — exit 0 clean / 1 fail
#   detect-version  <dossier-file>                         — emit version token; exit 0
#   assign-ids      <dossier-file>                         — assign GA-NNN to untagged findings; exit 0
#   append-audit-row <dossier-file> <run-date> <template-version> <audit-sha> \
#                   <required-bar> <findings-total> <resolved-this-run> \
#                   <carried-forward> <re-checked> <evidence-confidence>
#   write-summary   <dossier-file> verdict=X confidence=Y critical=N high=N \
#                   medium=N low=N required-bar=X routing=X date=YYYY-MM-DD
#                                                          — insert/replace GRADUATION-AUDIT-SUMMARY comment; exit 0
#   normalize-attestation-block <dossier-file>             — copy canonical ATTESTATION-LEDGER block from
#                                                            report-template.md (first-run only; never clobbers
#                                                            a genuine attestation row); exit 0
#   verify-id-preservation  <prior-dossier> <new-dossier>  — exit 0 preserved / 1 IDs missing
#   verify-builder-data     <prior-dossier> <new-dossier>  — exit 0 preserved / 1 rows missing
#   verify-attestation-header <dossier-file>               — exit 0 canonical 5-col header present / 1 absent
#                                                            (fence-aware, READ-ONLY, meaningful on first run)
#   verify-audit-trail-header <dossier-file>               — exit 0 canonical 11-col header present / 1 absent
#                                                            (fence-aware, READ-ONLY, meaningful on first run)
#   normalize-audit-trail-header <dossier-file>            — header-only repair of the AUDIT-TRAIL header +
#                                                            separator; preserves all data rows; exit 0
#   help                                                   — print usage; exit 0
#
# Exit codes: 0 = success, 1 = error / markers failed / usage error
#
# NEVER modifies anything outside the passed dossier file path.
# NEVER flips [resolved] or [regressed] tags to [open] — evidence-based state
# changes are LLM analysis work, not mechanical bookkeeping.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

# Canonical marker strings — byte-identical to SKILL.md, report-template.md,
# rerun-migration.md, and the deploy lint's marker list. Do NOT rename without
# a version bump and matching updates across all of those files.
# MARKERS = REQUIRED: every dossier must contain each of these (presence check).
MARKERS=(
  "GSD-ANSWERS-BLOCK"
  "END-GSD-ANSWERS-BLOCK"
  "ATTESTATION-LEDGER-BEGIN"
  "ATTESTATION-LEDGER-END"
  "AUDIT-TRAIL-BEGIN"
  "AUDIT-TRAIL-END"
  "GRADUATION-AUDIT-TEMPLATE"
  "GRADUATION-AUDIT-SHA"
)
# OPTIONAL_MARKERS = canonical (recognized + drift-protected by the spelling
# checks) but NOT required to be present: the GRADUATION-AUDIT-SUMMARY comment
# is written by v1.3+ template runs; pre-v1.3 dossiers legitimately lack it
# and must still verify clean.
OPTIONAL_MARKERS=(
  "GRADUATION-AUDIT-SUMMARY"
)
# CANONICAL_MARKERS = full recognized set, used by the underscore-drift and
# suffix-drift checks only (never by the presence check).
CANONICAL_MARKERS=("${MARKERS[@]}" "${OPTIONAL_MARKERS[@]}")

# ── Atomic-rewrite helper ─────────────────────────────────────────────────────
# Create the rewrite temp file IN THE SAME DIRECTORY as the target so the
# final `mv` is a same-filesystem rename (atomic) — `$TMPDIR` is often a
# different filesystem, where mv degrades to copy+unlink and a kill mid-copy
# truncates the dossier. Also copy the target's permission bits: mktemp
# creates files 0600, which would silently reset a 644 dossier on rewrite.
make_tmpfile() {
  _TARGET="$1"
  _DIR=$(cd "$(dirname "$_TARGET")" && pwd)
  _TMP=$(mktemp "$_DIR/.dossier-bookkeeping.XXXXXX")
  # Portable mode read: BSD stat (macOS) first, GNU stat (Linux) fallback.
  _MODE=$(stat -f '%Lp' "$_TARGET" 2>/dev/null || stat -c '%a' "$_TARGET" 2>/dev/null || true)
  if [ -n "$_MODE" ]; then
    chmod "$_MODE" "$_TMP"
  fi
  printf '%s\n' "$_TMP"
}

# ── Fence-tracking helper ─────────────────────────────────────────────────────
# CommonMark code fences open with 0-3 leading spaces followed by a run of 3+
# backticks or 3+ tildes, and close with a matching-or-longer run of the SAME
# character at 0-3 leading spaces. The dossier is untrusted content, so every
# subcommand that looks for markers or tag lines must ignore fenced content —
# and they must all agree on what counts as a fence. This function is that
# single definition for the bash loops; the verify-markers awk mirrors it
# exactly (keep the two in sync).
# Globals: IN_FENCE (0/1), FENCE_CHAR, FENCE_LEN. Call once per input line,
# BEFORE inspecting the line.
fence_track() {
  _FT_LINE="$1"
  # Strip at most 3 leading spaces (4+ spaces = indented code, not a fence).
  _FT_I=0
  while [ "$_FT_I" -lt 3 ]; do
    case "$_FT_LINE" in
      ' '*) _FT_LINE="${_FT_LINE# }"; _FT_I=$((_FT_I + 1)) ;;
      *) break ;;
    esac
  done
  case "$_FT_LINE" in
    '```'*) _FT_CHAR='`' ;;
    '~~~'*) _FT_CHAR='~' ;;
    *) return 0 ;;
  esac
  # Count the run length of the fence character.
  _FT_LEN=0
  _FT_REST="$_FT_LINE"
  while :; do
    case "$_FT_REST" in
      "$_FT_CHAR"*) _FT_REST="${_FT_REST#?}"; _FT_LEN=$((_FT_LEN + 1)) ;;
      *) break ;;
    esac
  done
  if [ "$IN_FENCE" -eq 0 ]; then
    IN_FENCE=1
    FENCE_CHAR="$_FT_CHAR"
    FENCE_LEN="$_FT_LEN"
  elif [ "$_FT_CHAR" = "$FENCE_CHAR" ] && [ "$_FT_LEN" -ge "$FENCE_LEN" ]; then
    IN_FENCE=0
  fi
  return 0
}

# ── Usage / help ──────────────────────────────────────────────────────────────
usage() {
  cat <<'USAGE'
dossier-bookkeeping.sh <subcommand> [args]

Subcommands:
  verify-markers  <dossier-file>
      Check presence of the 8 required markers and spelling drift across the
      full canonical set (the optional GRADUATION-AUDIT-SUMMARY comment is
      recognized and drift-protected but not required — pre-v1.3 dossiers
      legitimately lack it).
      Exit 0 = all required markers present and no spelling drift.
      Exit 1 = one or more markers missing or misspelled.

  detect-version  <dossier-file>
      Emit the GRADUATION-AUDIT-TEMPLATE version token (e.g. "v1.2")
      to stdout. Emits "legacy" when the marker is absent or the file
      does not exist (first run). Always exits 0.

  assign-ids  <dossier-file>
      Assign GA-NNN IDs sequentially to finding tag lines that lack them.
      Uses atomic mktemp-based rewrite. Never renumbers existing IDs.
      Never changes [resolved] or [regressed] state tokens.
      Exit 0 = success.

  append-audit-row  <dossier-file> <run-date> <template-version> <audit-sha>
                    <required-bar> <findings-total> <resolved-this-run>
                    <carried-forward> <re-checked> <evidence-confidence>
                    [<model-name> <skill-version>]
      Insert one audit-trail row before the AUDIT-TRAIL-END marker.
      New form ($# = 13): inserts an 11-column row with model-name and skill-version.
      Old form ($# = 11): inserts an 11-column row with model-name="unknown" and
        skill-version derived from the dossier's GRADUATION-AUDIT-TEMPLATE value.
      Uses atomic mktemp-based rewrite. Prior rows are not modified.
      Exit 0 = success. Exit 1 = wrong arg count or dossier not found.

  write-summary  <dossier-file> verdict=X confidence=Y critical=N high=N medium=N low=N required-bar=X routing=X date=YYYY-MM-DD
      Insert or replace the GRADUATION-AUDIT-SUMMARY comment immediately after the
      GRADUATION-AUDIT-SHA line. Idempotent: if a SUMMARY comment already exists,
      it is replaced (not duplicated). Validates all vocab tokens:
        verdict in (READY READY-WITH-EXCEPTIONS NOT-READY MUST-SEE-DEV)
        confidence in (HIGH MODERATE LOW)
        routing in (Mandatory Sample-candidate No-review-needed)
        required-bar: non-empty, no pipe, no spaces
        date: YYYY-MM-DD format, no spaces
        critical/high/medium/low: non-negative integers
        all values: no newline/tab/CR control characters and no literal '-->'
      Exit 0 = success. Exit 1 = invalid vocab token, missing/wrong arg count, or
        GRADUATION-AUDIT-SHA marker not found.

  normalize-attestation-block  <dossier-file>
      Deterministically emit the canonical ATTESTATION-LEDGER block (copy-not-recall):
      replace the dossier's existing BEGIN->END block with the canonical block copied
      verbatim from the sibling references/report-template.md, so a first-run dossier
      always carries the canonical 5-column header `| Action | Done? | By whom | Date |
      Note |`. FENCE-AWARE: a BEGIN/END inside a code fence is ignored. SCOPED to the
      ATTESTATION-LEDGER block only — never touches AUDIT-TRAIL.
      GENUINE-ATTESTATION GUARD (first-run-only safety): if any existing DATA row carries
      human-completion evidence — a checked box (☑ or [x]/[X]), a real date (YYYY-MM-DD),
      or the word "attested" — the block is LEFT UNCHANGED (a re-run's human attestations
      are never clobbered; their preservation is enforced by verify-builder-data). Uses the
      atomic mktemp-based rewrite; never overwrites with empty output. Idempotent.
      Exit 0 = normalized, or left unchanged (genuine rows present). Exit 1 = dossier not
        found, template span missing/empty, or no ATTESTATION-LEDGER block in the dossier.

  verify-id-preservation  <prior-dossier> <new-dossier>
      Check that every GA-NNN ID present outside fenced code blocks in the prior
      dossier is also present outside fenced code blocks in the new dossier. Fenced
      tokens (backtick or tilde fences, 0-3 leading spaces) are not counted as real
      prior IDs. This subcommand is READ-ONLY — it does not modify either file.
      Exit 0 = all prior GA-NNN IDs preserved in new dossier (prints: "ID preservation OK — N prior IDs verified").
      Exit 1 = one or more prior IDs missing from new dossier (prints: "ERROR: GA-NNN identity NOT preserved — missing IDs: GA-NNN ...").

  verify-builder-data  <prior-dossier> <new-dossier>
      Check that every prior AUDIT-TRAIL data row and ATTESTATION-LEDGER data row
      (outside fenced code blocks) in the prior dossier is carried forward verbatim
      into the new dossier. AUDIT-TRAIL data rows are detected by their date column
      ("| YYYY-"); ATTESTATION-LEDGER data rows are the "| " lines other than the
      separator ("|---") and the header row (the line before the separator; real
      header first cell is "Action"). Fenced rows are not counted as prior rows.
      This subcommand is READ-ONLY — it does not modify either file.
      Exit 0 = all prior builder-data rows preserved (prints: "builder data OK — N prior AUDIT-TRAIL rows + M prior ATTESTATION rows verified").
      Exit 1 = one or more prior rows missing (prints: "ERROR: builder data NOT preserved — missing rows:" then the missing rows and a count).

  verify-attestation-header  <dossier-file>
      Completion gate: assert the dossier's ATTESTATION-LEDGER block carries the
      canonical 5-column header `| Action | Done? | By whom | Date | Note |`.
      FENCE-AWARE: a canonical header quoted inside a code fence does not satisfy
      the gate. READ-ONLY — never modifies the dossier. Unlike verify-id-preservation
      and verify-builder-data (which no-op when there is no prior dossier), this gate
      runs and is meaningful ON A FIRST RUN — it is the mechanical catch for a
      non-canonical first-run header. Repair an exit 1 with normalize-attestation-block.
      Exit 0 = canonical 5-column header present.
      Exit 1 = header absent/improvised, or no ATTESTATION-LEDGER block found.

  verify-audit-trail-header  <dossier-file>
      Completion gate: assert the dossier's AUDIT-TRAIL block carries the canonical
      11-column header whose tail is `| Evidence confidence | Auditing model | Skill
      version |` (byte-identical to the dossier grader's audit-trail-header assertion).
      FENCE-AWARE: a canonical header quoted inside a code fence does not satisfy the
      gate. READ-ONLY — never modifies the dossier (no rewrite path). Unlike
      verify-id-preservation and verify-builder-data (which no-op when there is no prior
      dossier), this gate runs and is meaningful ON A FIRST RUN — it is the mechanical
      catch for a non-canonical first-run header (e.g. a paraphrased `Confidence` for
      `Evidence confidence`). Repair an exit 1 with normalize-audit-trail-header.
      Exit 0 = canonical 11-column header present.
      Exit 1 = header absent/improvised/truncated, or no AUDIT-TRAIL block found.

  normalize-audit-trail-header  <dossier-file>
      HEADER-ONLY repair: replace ONLY the AUDIT-TRAIL header row and its `|---|`
      separator row with the canonical lines copied verbatim from the sibling
      references/report-template.md, so the dossier carries the canonical 11-column
      header. PRESERVES every accumulated data row verbatim — it never block-replaces
      and never wipes audit history. Guarded so the data-row count is identical before
      and after; aborts rather than reduce the count. FENCE-AWARE: a BEGIN/END inside a
      code fence is ignored. SCOPED to AUDIT-TRAIL only — never touches ATTESTATION-LEDGER.
      Uses the atomic mktemp-based rewrite; never overwrites with empty output.
      Exit 0 = header normalized (data rows preserved). Exit 1 = dossier not found,
        template span missing/empty, no AUDIT-TRAIL block, or the data-row-count guard tripped.

  help
      Print this usage text. Exit 0.
USAGE
}

# ── Subcommand dispatch ───────────────────────────────────────────────────────
SUBCMD="${1:-help}"

case "$SUBCMD" in

  # ── verify-markers ─────────────────────────────────────────────────────────
  verify-markers)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: verify-markers requires a dossier file argument"
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    FAIL=0

    # Presence check: every REQUIRED marker (the 8-marker MARKERS array, NOT
    # CANONICAL_MARKERS — optional markers like the SUMMARY comment are absent
    # from valid pre-v1.3 dossiers) must appear in the dossier
    # OUTSIDE fenced code blocks — a marker that exists only inside a fence
    # (quoted example, injected content) is not a real block. Fence grammar
    # mirrors fence_track() above: 0-3 leading spaces + 3+ backticks OR 3+
    # tildes opens; a matching-or-longer run of the same character at 0-3
    # leading spaces closes. (` ? ? ?` = 0-3 spaces, portable to old awks
    # that lack {0,3} intervals.) Keep this awk and fence_track() in sync.
    STRIPPED=$(awk '
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f' "$DOSSIER")
    for MARKER in "${MARKERS[@]}"; do
      # Here-string (not printf | grep): $STRIPPED can exceed the 64KB pipe
      # buffer on a large dossier. Under set -o pipefail an early grep match
      # closes the pipe, printf takes SIGPIPE (141), pipefail propagates 141,
      # and a present marker is misread as missing. A here-string has no pipe
      # producer to kill. -qF preserves fixed-string matching.
      if ! grep -qF "$MARKER" <<<"$STRIPPED" 2>/dev/null; then
        echo "ERROR: marker '$MARKER' missing from $DOSSIER (outside code fences)"
        FAIL=1
      fi
    done

    # Spelling drift check: underscore variants indicate dash-to-underscore drift.
    # Uses the FULL canonical set (incl. optional markers) so an underscore
    # variant of the SUMMARY comment is caught even though the marker is optional.
    for MARKER in "${CANONICAL_MARKERS[@]}"; do
      UNDERSCORE_VARIANT=$(echo "$MARKER" | tr '-' '_')
      if grep -qF "$UNDERSCORE_VARIANT" "$DOSSIER" 2>/dev/null; then
        echo "ERROR: marker spelling drift: found '$UNDERSCORE_VARIANT' — expected '$MARKER'"
        FAIL=1
      fi
    done

    # Suffix drift check: flag stem-based variants that are not in the canonical
    # list (full set incl. optional markers — SUMMARY is recognized, never flagged).
    for STEM in "ATTESTATION-LEDGER" "AUDIT-TRAIL" "GSD-ANSWERS" "GRADUATION-AUDIT"; do
      WRONG=$(grep -ohE "${STEM}-[A-Z]+" "$DOSSIER" 2>/dev/null | sort -u || true)
      while IFS= read -r TOKEN; do
        [ -z "$TOKEN" ] && continue
        CANONICAL=0
        for M in "${CANONICAL_MARKERS[@]}"; do [ "$TOKEN" = "$M" ] && CANONICAL=1 && break; done
        if [ "$CANONICAL" -eq 0 ]; then
          echo "ERROR: marker spelling drift: found '$TOKEN' — not a canonical marker"
          FAIL=1
        fi
      done <<< "$WRONG"
    done

    if [ "$FAIL" -ne 0 ]; then
      exit 1
    fi
    echo "markers OK"
    exit 0
    ;;

  # ── detect-version ─────────────────────────────────────────────────────────
  detect-version)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ] || [ ! -f "$DOSSIER" ]; then
      echo "legacy"
      exit 0
    fi

    TEMPLATE_VERSION=$(grep -m1 "GRADUATION-AUDIT-TEMPLATE:" "$DOSSIER" 2>/dev/null \
      | sed 's/.*GRADUATION-AUDIT-TEMPLATE:[[:space:]]*//' \
      | sed 's/[[:space:]]*-->.*//' \
      | tr -d ' ')
    [ -z "$TEMPLATE_VERSION" ] && TEMPLATE_VERSION="legacy"

    echo "$TEMPLATE_VERSION"
    exit 0
    ;;

  # ── assign-ids ─────────────────────────────────────────────────────────────
  assign-ids)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: assign-ids requires a dossier file argument"
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    TMPFILE=$(make_tmpfile "$DOSSIER")
    trap 'rm -f "$TMPFILE"' EXIT

    # Find the highest assigned GA-NNN ID in the dossier.
    HIGHEST=0
    # `|| [ -n "$LINE" ]` keeps the final line when the file lacks a trailing
    # newline — without it, `read` returns non-zero on the last partial line
    # and the loop body never runs for it (silent data loss on rewrite).
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      # Match lines that start with GA-NNN (e.g. "GA-001 ·" or "**GA-007 ·")
      NUM=$(echo "$LINE" | grep -oE 'GA-[0-9]{3}' | head -1 | grep -oE '[0-9]{3}' || true)
      if [ -n "$NUM" ]; then
        # Strip leading zeros for arithmetic (force base-10).
        NUM_INT=$(echo "$NUM" | sed 's/^0*//')
        [ -z "$NUM_INT" ] && NUM_INT=0
        if [ "$NUM_INT" -gt "$HIGHEST" ]; then
          HIGHEST=$NUM_INT
        fi
      fi
    done < "$DOSSIER"

    NEXT=$((HIGHEST + 1))
    ASSIGNED=0

    # Process each line: assign a GA-NNN to tag lines that lack one.
    # Tag line format (report-template.md): the tag token sequence is bolded —
    #   **GA-NNN · [evidence-status] · <fix-lane> · verify: <method>**
    # Detection is anchored to the BOLDED tag start ("**·") followed by a
    # known evidence/resolution-status token — NOT the first "·" on the line.
    # This keeps IDs out of titles containing "·" and out of non-finding
    # lines like the template's "Tag line format:" legend.
    # `|| [ -n "$LINE" ]` preserves a final line that lacks a trailing newline.
    STATUS_TOKENS='open|verified|inferred|conditional|needs human|resolved|accepted-risk|transferred|regressed'
    IN_FENCE=0
    FENCE_CHAR=''
    FENCE_LEN=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      # Track fenced code blocks (``` and ~~~, 0-3 leading spaces — see
      # fence_track): a tag-format example quoted inside a fence is untrusted
      # content, not a finding — it must be copied through verbatim, never
      # stamped with an ID.
      fence_track "$LINE"
      # A finding tag line has "**·" then "[<known status token>" but no GA-NNN yet.
      # Safe-by-size: both consults pipe a single dossier $LINE, far below the
      # 64KB pipe buffer, so grep cannot close the pipe before printf finishes —
      # SIGPIPE cannot fire here. Do NOT convert to a here-string or copy the
      # large-input pipe pattern from elsewhere.
      if [ "$IN_FENCE" -eq 0 ] \
         && printf '%s\n' "$LINE" | grep -qE "\*\*[[:space:]]*·[[:space:]]*\[($STATUS_TOKENS)" \
         && ! printf '%s\n' "$LINE" | grep -qE 'GA-[0-9]{3}'; then
        ID=$(printf "GA-%03d" "$NEXT")
        # Insert the ID immediately inside the bold, before the tag's "·":
        # "**· [open] ..." -> "**GA-001 · [open] ..."
        NEWLINE=$(printf '%s\n' "$LINE" | sed "s/\*\*[[:space:]]*·/**$ID ·/")
        printf '%s\n' "$NEWLINE" >> "$TMPFILE"
        NEXT=$((NEXT + 1))
        ASSIGNED=$((ASSIGNED + 1))
      else
        printf '%s\n' "$LINE" >> "$TMPFILE"
      fi
    done < "$DOSSIER"

    # Safety: never overwrite with empty output.
    if [ ! -s "$TMPFILE" ]; then
      echo "ERROR: assign-ids produced empty output — aborting"
      exit 1
    fi

    mv "$TMPFILE" "$DOSSIER"
    echo "assigned $ASSIGNED IDs"
    exit 0
    ;;

  # ── append-audit-row ───────────────────────────────────────────────────────
  append-audit-row)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: append-audit-row requires a dossier file argument"
      usage
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    # Require 11 or 13 positional args: dossier + 9 row fields (old form, $# = 11)
    # or dossier + 11 row fields (new form, $# = 13).
    if [ "$#" -lt 11 ]; then
      echo "ERROR: append-audit-row requires at least 10 arguments after subcommand"
      echo "Usage: append-audit-row <dossier-file> <run-date> <template-version> <audit-sha> <required-bar> <findings-total> <resolved-this-run> <carried-forward> <re-checked> <evidence-confidence> [<model-name> <skill-version>]"
      exit 1
    fi

    DATE="$3"
    TEMPLATE_VER="$4"
    AUDIT_SHA="$5"
    REQ_BAR="$6"
    FINDINGS="$7"
    RESOLVED="$8"
    CARRIED="$9"
    RECHECKED="${10}"
    CONFIDENCE="${11}"

    # Backward-compatible: old form $# = 11 (subcommand + dossier + 9 row fields);
    #   new form $# = 13 (subcommand + dossier + 11 row fields). A 12-arg call is
    #   a caller bug (model-name without skill-version) — reject it loudly rather
    #   than silently discarding the caller's model-name. Guard: if $# = 11,
    #   default model-name to 'unknown' and skill-version to the detected
    #   template version.
    if [ $# -eq 12 ]; then
      echo "ERROR: append-audit-row got 12 arguments — model-name without skill-version. Pass both <model-name> <skill-version> (new form) or neither (legacy form)."
      echo "Usage: append-audit-row <dossier-file> <run-date> <template-version> <audit-sha> <required-bar> <findings-total> <resolved-this-run> <carried-forward> <re-checked> <evidence-confidence> [<model-name> <skill-version>]"
      exit 1
    fi
    if [ $# -lt 13 ]; then
        MODEL_NAME="unknown"
        SKILL_VERSION=$(bash "$0" detect-version "$2" 2>/dev/null || echo "unknown")
    else
        MODEL_NAME="${12}"
        SKILL_VERSION="${13}"
    fi

    # Validate field contents: a literal "|" in any field would silently break
    # the 11-column contract the re-run procedure parses. Reject with a clear
    # error rather than corrupt the table.
    for V in "$DATE" "$TEMPLATE_VER" "$AUDIT_SHA" "$REQ_BAR" "$FINDINGS" "$RESOLVED" "$CARRIED" "$RECHECKED" "$CONFIDENCE" "$MODEL_NAME" "$SKILL_VERSION"; do
      case "$V" in
        *'|'*)
          echo "ERROR: field contains '|' (would break the 11-column row): $V"
          echo "       Rewrite the value without a pipe (e.g. 'Tier 2 / A2' instead of 'Tier 2 | A2')."
          exit 1
          ;;
      esac
    done

    # Construct the 11-column markdown table row.
    ROW="| $DATE | $TEMPLATE_VER | $AUDIT_SHA | $REQ_BAR | $FINDINGS | $RESOLVED | $CARRIED | $RECHECKED | $CONFIDENCE | $MODEL_NAME | $SKILL_VERSION |"

    # Count BEGIN markers before rewrite to verify integrity after.
    BEGIN_COUNT_BEFORE=$(grep -c "AUDIT-TRAIL-BEGIN" "$DOSSIER" || true)

    TMPFILE=$(make_tmpfile "$DOSSIER")
    trap 'rm -f "$TMPFILE"' EXIT

    # Insert the row immediately before the AUDIT-TRAIL-END marker line.
    # Only the FIRST real marker line triggers insertion: the full HTML-comment
    # form (`<!-- AUDIT-TRAIL-END -->`) on its own line, outside code fences.
    # Prose mentions, fenced examples, or injected duplicates of the bare
    # marker string must NOT receive a row (the dossier is untrusted content).
    # `|| [ -n "$LINE" ]` preserves a final line that lacks a trailing newline.
    INSERTED=0
    IN_FENCE=0
    FENCE_CHAR=''
    FENCE_LEN=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      # Track fenced code blocks (``` and ~~~, 0-3 leading spaces — see
      # fence_track) so a marker quoted inside a fence is ignored.
      fence_track "$LINE"
      # Safe-by-size: pipes a single dossier $LINE, far below the 64KB pipe
      # buffer, so SIGPIPE cannot fire — keep the pipe form (do not convert).
      if [ "$INSERTED" -eq 0 ] && [ "$IN_FENCE" -eq 0 ] \
         && printf '%s\n' "$LINE" | grep -qE '^[[:space:]]*<!--[[:space:]]*AUDIT-TRAIL-END[[:space:]]*-->[[:space:]]*$'; then
        printf '%s\n' "$ROW" >> "$TMPFILE"
        INSERTED=1
      fi
      printf '%s\n' "$LINE" >> "$TMPFILE"
    done < "$DOSSIER"

    if [ "$INSERTED" -eq 0 ]; then
      if [ "$IN_FENCE" -eq 1 ]; then
        # Fail-closed, but point the operator at the real cause: an unclosed
        # fence keeps every later line "inside" it, so the real marker was
        # skipped even though it is present.
        echo "ERROR: AUDIT-TRAIL-END not found outside code fences — check for an unclosed \`\`\` or ~~~ fence in the dossier"
      else
        echo "ERROR: AUDIT-TRAIL-END marker not found in dossier — cannot append row"
      fi
      exit 1
    fi

    # Safety: never overwrite with empty output.
    if [ ! -s "$TMPFILE" ]; then
      echo "ERROR: append-audit-row produced empty output — aborting"
      exit 1
    fi

    # Verify BEGIN marker count is unchanged (prior rows not removed).
    BEGIN_COUNT_AFTER=$(grep -c "AUDIT-TRAIL-BEGIN" "$TMPFILE" || true)
    if [ "$BEGIN_COUNT_BEFORE" != "$BEGIN_COUNT_AFTER" ]; then
      echo "ERROR: AUDIT-TRAIL-BEGIN count changed ($BEGIN_COUNT_BEFORE -> $BEGIN_COUNT_AFTER) — aborting"
      exit 1
    fi

    mv "$TMPFILE" "$DOSSIER"
    echo "audit row appended"
    exit 0
    ;;

  # ── write-summary ──────────────────────────────────────────────────────────
  write-summary)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: write-summary requires a dossier file argument"
      usage
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    # Require exactly 11 positional args: subcommand + dossier + 9 key=value args
    # (verdict confidence critical high medium low required-bar routing date)
    if [ "$#" -ne 11 ]; then
      echo "ERROR: write-summary requires exactly 9 key=value arguments after the dossier file"
      echo "Usage: write-summary <dossier-file> verdict=X confidence=Y critical=N high=N medium=N low=N required-bar=X routing=X date=YYYY-MM-DD"
      exit 1
    fi

    # Parse key=value args (args 3..11, i.e. $3..$11)
    VERDICT="" CONFIDENCE="" CRITICAL="" HIGH="" MEDIUM="" LOW="" REQUIRED_BAR="" ROUTING="" DATE=""
    for ARG in "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" "${11}"; do
      # Split on the FIRST = only
      KEY="${ARG%%=*}"
      VAL="${ARG#*=}"
      case "$KEY" in
        verdict)       VERDICT="$VAL" ;;
        confidence)    CONFIDENCE="$VAL" ;;
        critical)      CRITICAL="$VAL" ;;
        high)          HIGH="$VAL" ;;
        medium)        MEDIUM="$VAL" ;;
        low)           LOW="$VAL" ;;
        required-bar)  REQUIRED_BAR="$VAL" ;;
        routing)       ROUTING="$VAL" ;;
        date)          DATE="$VAL" ;;
        *)
          echo "ERROR: unknown key '$KEY' — expected one of: verdict confidence critical high medium low required-bar routing date"
          exit 1
          ;;
      esac
    done

    # Reject control characters and the HTML-comment terminator in ALL nine
    # values BEFORE any per-field check. A piped `grep -q` matches per LINE,
    # so an embedded newline could smuggle a forged marker line (e.g. a second
    # `AUDIT-TRAIL-BEGIN` comment) past a per-field regex; a literal `-->`
    # would close the SUMMARY comment mid-line and spill the rest as body
    # text. `case` patterns match the ENTIRE string, so these are
    # newline-proof. Do not echo the raw value — it may contain the very
    # control characters being rejected.
    for V in "$VERDICT" "$CONFIDENCE" "$CRITICAL" "$HIGH" "$MEDIUM" "$LOW" "$REQUIRED_BAR" "$ROUTING" "$DATE"; do
      case "$V" in
        *$'\n'*|*$'\t'*|*$'\r'*)
          echo "ERROR: a value contains a control character (newline/tab/CR) — rejected"
          exit 1
          ;;
        *'-->'*)
          echo "ERROR: a value contains '-->' (would close the HTML comment) — rejected"
          exit 1
          ;;
      esac
    done

    # Validate verdict
    case "$VERDICT" in
      READY|READY-WITH-EXCEPTIONS|NOT-READY|MUST-SEE-DEV) ;;
      *)
        echo "ERROR: verdict must be one of: READY READY-WITH-EXCEPTIONS NOT-READY MUST-SEE-DEV"
        exit 1
        ;;
    esac

    # Validate confidence
    case "$CONFIDENCE" in
      HIGH|MODERATE|LOW) ;;
      *)
        echo "ERROR: confidence must be one of: HIGH MODERATE LOW"
        exit 1
        ;;
    esac

    # Validate routing
    case "$ROUTING" in
      Mandatory|Sample-candidate|No-review-needed) ;;
      *)
        echo "ERROR: routing must be one of: Mandatory Sample-candidate No-review-needed"
        exit 1
        ;;
    esac

    # Validate required-bar: non-empty, no pipe, no spaces
    if [ -z "$REQUIRED_BAR" ]; then
      echo "ERROR: required-bar must be non-empty"
      exit 1
    fi
    case "$REQUIRED_BAR" in
      *'|'*)
        echo "ERROR: required-bar must not contain '|'"
        exit 1
        ;;
    esac
    case "$REQUIRED_BAR" in
      *' '*)
        echo "ERROR: required-bar must not contain spaces (use '/' as separator, e.g. Confidential/A2)"
        exit 1
        ;;
    esac

    # Validate date: whole-string YYYY-MM-DD. The `case` pattern matches the
    # ENTIRE string (newline-proof — a piped `grep -qE '^...$'` passes if ANY
    # line of a multi-line value matches, which is the bypass this replaces).
    # The exact-shape pattern also subsumes the old no-spaces check.
    case "$DATE" in
      [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
      *)
        echo "ERROR: date must match YYYY-MM-DD format"
        exit 1
        ;;
    esac

    # Validate counts: non-negative integers, whole-string (empty or any
    # non-digit character anywhere — including a newline — rejects).
    for COUNT_NAME in critical high medium low; do
      case "$COUNT_NAME" in
        critical) COUNT_VAL="$CRITICAL" ;;
        high)     COUNT_VAL="$HIGH" ;;
        medium)   COUNT_VAL="$MEDIUM" ;;
        low)      COUNT_VAL="$LOW" ;;
      esac
      case "$COUNT_VAL" in
        ''|*[!0-9]*)
          echo "ERROR: $COUNT_NAME must be a non-negative integer, got: '$COUNT_VAL'"
          exit 1
          ;;
      esac
    done

    # Construct the SUMMARY comment line
    SUMMARY_LINE="<!-- GRADUATION-AUDIT-SUMMARY: verdict=$VERDICT confidence=$CONFIDENCE critical=$CRITICAL high=$HIGH medium=$MEDIUM low=$LOW required-bar=$REQUIRED_BAR routing=$ROUTING date=$DATE -->"

    TMPFILE=$(make_tmpfile "$DOSSIER")
    trap 'rm -f "$TMPFILE"' EXIT

    # If a SUMMARY line already exists: replace it, do NOT also insert after SHA.
    # If no SUMMARY line: insert immediately after the GRADUATION-AUDIT-SHA line.
    # Use fence_track to skip fenced blocks when scanning for the insertion anchor.
    #
    # The existence pre-check is FENCE-AWARE, matching the replace loop below:
    # a SUMMARY line that exists only inside a fenced code block (quoted
    # example, injected untrusted content) is not a real SUMMARY — it must
    # route to the insert path, not set EXISTING_SUMMARY and then dead-end
    # when the fence-aware replace loop skips it. Uses the same awk
    # fence-stripper as verify-markers (keep the two in sync).
    #
    # Both the existence check and the replace loop match on the MARKER TOKEN
    # line form (any spacing after `<!--`), not the fixed canonical prefix:
    # SKILL.md documents a hand-fill fallback when the script cannot run, and
    # a hand-filled `<!--GRADUATION-AUDIT-SUMMARY:` (no space) must be
    # detected and REPLACED (normalized to the canonical line) — not missed,
    # which would route to the insert path and duplicate the SUMMARY.
    EXISTING_SUMMARY=0
    WS_STRIPPED=$(awk '
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f' "$DOSSIER")
    # Here-string (not printf | grep): $WS_STRIPPED can exceed the 64KB pipe
    # buffer on a large dossier; under set -o pipefail an early grep match would
    # SIGPIPE printf (141), pipefail propagates 141, and an existing SUMMARY
    # line is misread as absent — routing to INSERT and DUPLICATING the line on
    # this WRITE path. A here-string removes the killable pipe producer. -qE
    # preserves the ERE.
    if grep -qE '^[[:space:]]*<!--[[:space:]]*GRADUATION-AUDIT-SUMMARY:' <<<"$WS_STRIPPED" 2>/dev/null; then
      EXISTING_SUMMARY=1
    fi

    if [ "$EXISTING_SUMMARY" -eq 1 ]; then
      # Replace-in-place: rewrite file, substituting the existing SUMMARY line
      IN_FENCE=0
      FENCE_CHAR=''
      FENCE_LEN=0
      REPLACED=0
      while IFS= read -r LINE || [ -n "$LINE" ]; do
        fence_track "$LINE"
        # Safe-by-size: pipes a single dossier $LINE, far below the 64KB pipe
        # buffer, so SIGPIPE cannot fire — keep the pipe form (do not convert).
        if [ "$IN_FENCE" -eq 0 ] && [ "$REPLACED" -eq 0 ] \
           && printf '%s\n' "$LINE" | grep -qE '^[[:space:]]*<!--[[:space:]]*GRADUATION-AUDIT-SUMMARY:'; then
          printf '%s\n' "$SUMMARY_LINE" >> "$TMPFILE"
          REPLACED=1
        else
          printf '%s\n' "$LINE" >> "$TMPFILE"
        fi
      done < "$DOSSIER"
      if [ "$REPLACED" -eq 0 ]; then
        echo "ERROR: GRADUATION-AUDIT-SUMMARY marker detected but not replaced — unexpected fence state"
        exit 1
      fi
    else
      # Insert-after-SHA: scan for the GRADUATION-AUDIT-SHA line and insert after it.
      # Anchor on the FULL HTML-comment form on its own line (same strict shape
      # as append-audit-row's AUDIT-TRAIL-END anchor) — a prose mention of
      # "GRADUATION-AUDIT-SHA:" (re-run notes routinely quote marker names)
      # must NOT hijack the insertion point.
      IN_FENCE=0
      FENCE_CHAR=''
      FENCE_LEN=0
      INSERTED=0
      while IFS= read -r LINE || [ -n "$LINE" ]; do
        fence_track "$LINE"
        printf '%s\n' "$LINE" >> "$TMPFILE"
        # Safe-by-size: pipes a single dossier $LINE, far below the 64KB pipe
        # buffer, so SIGPIPE cannot fire — keep the pipe form (do not convert).
        if [ "$INSERTED" -eq 0 ] && [ "$IN_FENCE" -eq 0 ] \
           && printf '%s\n' "$LINE" | grep -qE '^[[:space:]]*<!--[[:space:]]*GRADUATION-AUDIT-SHA:.*-->[[:space:]]*$'; then
          printf '%s\n' "$SUMMARY_LINE" >> "$TMPFILE"
          INSERTED=1
        fi
      done < "$DOSSIER"
      if [ "$INSERTED" -eq 0 ]; then
        echo "ERROR: GRADUATION-AUDIT-SHA marker not found — cannot place SUMMARY comment"
        exit 1
      fi
    fi

    # Safety: never overwrite with empty output.
    if [ ! -s "$TMPFILE" ]; then
      echo "ERROR: write-summary produced empty output — aborting"
      exit 1
    fi

    mv "$TMPFILE" "$DOSSIER"
    echo "GRADUATION-AUDIT-SUMMARY written"
    exit 0
    ;;

  # ── verify-builder-data ───────────────────────────────────────────────────
  verify-builder-data)
    PRIOR="${2:-}"
    NEW="${3:-}"
    if [ -z "$PRIOR" ] || [ -z "$NEW" ]; then
      echo "ERROR: verify-builder-data requires two dossier file arguments"
      exit 1
    fi
    if [ ! -f "$PRIOR" ]; then
      echo "ERROR: dossier file not found: $PRIOR"
      exit 1
    fi
    if [ ! -f "$NEW" ]; then
      echo "ERROR: dossier file not found: $NEW"
      exit 1
    fi

    # Strip fenced code block content from BOTH dossiers before processing, so a
    # sample audit-trail / attestation row inside a ``` or ~~~ fence is never
    # counted as a real prior row (and never satisfies a carry-forward check).
    # Fence grammar mirrors fence_track() / verify-markers / verify-id-preservation
    # (keep in sync): 0-3 leading spaces + 3+ backticks OR 3+ tildes opens; a
    # matching-or-longer run of the same character at 0-3 leading spaces closes.
    # The dossier content is treated as DATA only — read via awk/grep, never
    # eval'd or sourced.
    FENCE_AWK='
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f'

    PRIOR_STRIPPED=$(awk "$FENCE_AWK" "$PRIOR")
    NEW_STRIPPED=$(awk "$FENCE_AWK" "$NEW")

    # ── Structural data-row extractor (shared by both block types) ──
    # Given the lines of one BEGIN/END block on stdin, emit each DATA row,
    # trimmed of leading/trailing whitespace. A DATA row is any "| " line that
    # is NOT the separator ("|---") and NOT the header (the "| " line immediately
    # preceding the separator). Detecting the header by POSITION (line-before-
    # separator) is header-text-agnostic, so it works for both the AUDIT-TRAIL
    # header ("| Run date |") and the ATTESTATION header ("| Action |") without
    # keying on any specific first-cell text — and a legitimate data row whose
    # first cell happens to be "Action" or a non-date string is still counted.
    # Template PLACEHOLDER example rows (first cell matches "| <...>") are
    # boilerplate re-derived from the template, NOT builder data, so they are
    # excluded here — mirroring how the GA-NNN logic skips "<placeholder>"
    # fields. This keeps the gate in agreement with the preserve-vs-re-derive
    # doctrine and prevents a fresh empty template from false-failing the gate.
    EXTRACT_ROWS_AWK='
      /^\| / { lines[++n] = $0 }
      /^\|[[:space:]]*-/ { sep[n] = 1 }
      END {
        for (i = 1; i <= n; i++) {
          if (sep[i]) continue                              # separator row
          if (sep[i + 1]) continue                          # header row (line before separator)
          if (lines[i] ~ /^\|[[:space:]]*</) continue       # template <...> placeholder row
          print lines[i]
        }
      }'

    # ── Prior AUDIT-TRAIL data rows (structural detection) ──
    PRIOR_AUDIT_ROWS=$(printf '%s\n' "$PRIOR_STRIPPED" \
      | awk '/AUDIT-TRAIL-BEGIN/{p=1;next}/AUDIT-TRAIL-END/{p=0}p' \
      | awk "$EXTRACT_ROWS_AWK" \
      | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)

    # ── Prior ATTESTATION-LEDGER data rows (structural detection) ──
    PRIOR_ATTEST_ROWS=$(printf '%s\n' "$PRIOR_STRIPPED" \
      | awk '/ATTESTATION-LEDGER-BEGIN/{p=1;next}/ATTESTATION-LEDGER-END/{p=0}p' \
      | awk "$EXTRACT_ROWS_AWK" \
      | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)

    # Trimmed whole-line set of the fence-stripped new dossier, built once. Each
    # prior row is matched against this set as a WHOLE LINE (grep -qxF: -x anchors
    # the whole line, -F = fixed string), so a prior row whose text is embedded
    # mid-line in surviving prose (a carried-forward narrative note, a "prior run"
    # mention, a wider re-derived row) no longer satisfies the check.
    NEW_LINES_TRIMMED=$(printf '%s\n' "$NEW_STRIPPED" \
      | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

    FAIL=0
    MISSING=""
    PRIOR_AUDIT_COUNT=0
    PRIOR_ATTEST_COUNT=0
    MISSING_COUNT=0

    # Preservation is a MULTISET check, not presence: for each DISTINCT prior row,
    # the new dossier must contain it as a whole line AT LEAST as many times as the
    # prior dossier did. This catches a dropped DUPLICATE row (two identical prior
    # rows, only one surviving) that a presence-only check would miss. The first
    # `sort | uniq -c` collapses each block's rows into "<count> <row>" pairs; we
    # then compare per-distinct-row cardinality. awk counts whole-line matches in
    # NEW_LINES_TRIMMED via an exact ($0 == row) comparison (no regex/substring).
    #
    # check_rows <label> <distinct-rows> — assert multiset preservation for one
    # block. <distinct-rows> is the de-duplicated (sort -u) list of that block's
    # data rows. For each distinct row we count its occurrences in the PRIOR set
    # (the required cardinality) and in the NEW set (the surviving cardinality)
    # via an exact awk whole-line comparison ($0 == row — no regex/substring),
    # then assert have >= need. This catches a dropped DUPLICATE row that a
    # presence-only check would miss. Counting both sides with the same awk
    # comparison avoids any fragile `uniq -c` field-width / tab-delimiter parsing
    # (BSD sed does not interpret "\t" as a tab — so no tab delimiter is used).
    # Mutates FAIL/MISSING/MISSING_COUNT and accumulates the per-type prior-row
    # tally into _SEEN. Runs in the CURRENT shell (fed via a here-string, NOT a
    # pipe) so its assignments to FAIL/MISSING survive — a `... | check_rows`
    # pipe would run it in a subshell and silently discard those mutations.
    _SEEN=0
    check_rows() {
      _label="$1"
      _rows="$2"        # ALL data rows for this block (not yet de-duplicated)
      _distinct="$3"    # the sort -u de-duplicated row list
      _seen=0
      while IFS= read -r _row; do
        [ -z "$_row" ] && continue
        _need=$(printf '%s\n' "$_rows" \
          | awk -v r="$_row" '$0 == r {c++} END {print c+0}')
        _have=$(printf '%s\n' "$NEW_LINES_TRIMMED" \
          | awk -v r="$_row" '$0 == r {c++} END {print c+0}')
        _seen=$((_seen + _need))
        if [ "$_have" -lt "$_need" ]; then
          MISSING="$MISSING
  [$_label] $_row (need $_need, found $_have)"
          MISSING_COUNT=$((MISSING_COUNT + (_need - _have)))
          FAIL=1
        fi
      done <<< "$_distinct"
      _SEEN="$_seen"
    }

    PRIOR_AUDIT_DISTINCT=$(printf '%s\n' "$PRIOR_AUDIT_ROWS" | grep -v '^$' | sort -u || true)
    PRIOR_ATTEST_DISTINCT=$(printf '%s\n' "$PRIOR_ATTEST_ROWS" | grep -v '^$' | sort -u || true)

    check_rows "AUDIT-TRAIL" "$PRIOR_AUDIT_ROWS" "$PRIOR_AUDIT_DISTINCT"
    PRIOR_AUDIT_COUNT="$_SEEN"
    check_rows "ATTESTATION-LEDGER" "$PRIOR_ATTEST_ROWS" "$PRIOR_ATTEST_DISTINCT"
    PRIOR_ATTEST_COUNT="$_SEEN"

    TOTAL_PRIOR=$((PRIOR_AUDIT_COUNT + PRIOR_ATTEST_COUNT))

    if [ "$FAIL" -ne 0 ]; then
      echo "ERROR: builder data NOT preserved — missing rows:$MISSING"
      echo "$MISSING_COUNT of $TOTAL_PRIOR prior rows missing"
      exit 1
    fi

    echo "builder data OK — $PRIOR_AUDIT_COUNT prior AUDIT-TRAIL rows + $PRIOR_ATTEST_COUNT prior ATTESTATION rows verified"
    exit 0
    ;;

  # ── verify-id-preservation ────────────────────────────────────────────────
  verify-id-preservation)
    PRIOR="${2:-}"
    NEW="${3:-}"
    if [ -z "$PRIOR" ] || [ -z "$NEW" ]; then
      echo "ERROR: verify-id-preservation requires two dossier file arguments"
      exit 1
    fi
    if [ ! -f "$PRIOR" ]; then
      echo "ERROR: dossier file not found: $PRIOR"
      exit 1
    fi
    if [ ! -f "$NEW" ]; then
      echo "ERROR: dossier file not found: $NEW"
      exit 1
    fi

    # Extract all GA-NNN IDs from the prior dossier that appear OUTSIDE fenced code
    # blocks, scoped to tag-line format only (GA-NNN · ... or **GA-NNN** · ...).
    # Scoping to tag lines prevents prose mentions (audit-trail narrative, resolved
    # notes, "GA-NNN is no longer applicable" sentences) from counting as a finding
    # being carried forward — only a real tag line with the · separator counts.
    # Uses the same awk fence-stripper as verify-markers (keep in sync):
    # 0-3 leading spaces + 3+ backticks or 3+ tildes opens a fence; a matching-or-
    # longer run of the same character at 0-3 leading spaces closes it.
    PRIOR_IDS=$(awk '
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f' "$PRIOR" \
      | grep -E '(^|[[:space:]]|>|\*\*)(GA-[0-9]{3})(\*\*)?[[:space:]]*·' \
      | grep -oE 'GA-[0-9]{3}' | sort -u || true)

    if [ -z "$PRIOR_IDS" ]; then
      # No prior IDs outside fences — gate is a no-op pass.
      echo "ID preservation OK — 0 prior IDs verified (no GA-NNN IDs outside fenced blocks in prior dossier)"
      exit 0
    fi

    # Extract all GA-NNN IDs from the new dossier that appear OUTSIDE fenced code
    # blocks, scoped to tag-line format only (same pattern as PRIOR_IDS above).
    # A GA-NNN that appears only in prose (narrative, audit-trail text, "no longer
    # applicable" sentences) does NOT count as the finding being carried forward.
    NEW_IDS=$(awk '
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f' "$NEW" \
      | grep -E '(^|[[:space:]]|>|\*\*)(GA-[0-9]{3})(\*\*)?[[:space:]]*·' \
      | grep -oE 'GA-[0-9]{3}' | sort -u || true)

    FAIL=0
    MISSING=""
    PRIOR_COUNT=0

    while IFS= read -r ID; do
      [ -z "$ID" ] && continue
      PRIOR_COUNT=$((PRIOR_COUNT + 1))
      # Check whether this ID appears in the new dossier's non-fenced content.
      # Here-string (not printf | grep): $NEW_IDS can exceed the 64KB pipe
      # buffer on a large dossier; under set -o pipefail an early grep match
      # would SIGPIPE printf (141), pipefail propagates 141, and a preserved ID
      # is misread as missing. A here-string has no pipe producer to kill.
      # -qx preserves whole-line matching (so GA-001 does not match GA-0011).
      if ! grep -qx "$ID" <<<"$NEW_IDS"; then
        MISSING="$MISSING $ID"
        FAIL=1
      fi
    done <<< "$PRIOR_IDS"

    if [ "$FAIL" -ne 0 ]; then
      echo "ERROR: GA-NNN identity NOT preserved — missing IDs:$MISSING"
      exit 1
    fi

    echo "ID preservation OK — $PRIOR_COUNT prior IDs verified"
    exit 0
    ;;

  # ── verify-attestation-header ───────────────────────────────────────────────
  # Read-only completion gate: assert the dossier's ATTESTATION-LEDGER block carries
  # the canonical 5-column header. Unlike verify-id-preservation / verify-builder-data
  # (which no-op when there is no prior dossier), this gate is MEANINGFUL ON A FIRST
  # RUN — it is the mechanical catch for a non-canonical first-run header that the
  # grader's attestation-header assertion would otherwise reject. The repair action
  # for an exit-1 here is normalize-attestation-block; this subcommand only detects.
  verify-attestation-header)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: verify-attestation-header requires a dossier file argument"
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    # Fence-strip the dossier so a quoted canonical header inside a code fence
    # (example, injected content) cannot satisfy the gate. This awk fence-stripper
    # is byte-for-byte the same one verify-markers uses — keep all three in sync
    # (verify-markers, the verify-id-preservation pair, and this one) so every
    # subcommand agrees on fence grammar: 0-3 leading spaces + 3+ backticks or
    # 3+ tildes opens a fence; a matching-or-longer run of the same character at
    # 0-3 leading spaces closes it.
    STRIPPED=$(awk '
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f' "$DOSSIER")

    # Extract the ATTESTATION-LEDGER block from the fence-stripped text. Mirrors the
    # grader's extractor (/BEGIN/{p=1;next}/END/{p=0}p) so the two assert the same
    # block — here applied to STRIPPED so a fenced BEGIN/END is already gone.
    BLOCK=$(printf '%s\n' "$STRIPPED" | awk '/ATTESTATION-LEDGER-BEGIN/{p=1;next}/ATTESTATION-LEDGER-END/{p=0}p')

    if [ -z "$BLOCK" ]; then
      echo "ERROR: no ATTESTATION-LEDGER block (outside code fences) found in $DOSSIER — cannot verify header"
      exit 1
    fi

    # Truncation guard (WR-01): the extractor above sets p=1 at BEGIN and only clears
    # it at END, so a BEGIN with NO matching END captures the file tail as $BLOCK — and
    # a canonical header sitting in that tail would spuriously pass. Require the END
    # marker too (mirrors normalize-attestation-block, which needs both). Reached only
    # when $BLOCK is non-empty, i.e. BEGIN is present, so a missing END here = truncated.
    if ! grep -qF "ATTESTATION-LEDGER-END" <<<"$STRIPPED"; then
      echo "ERROR: ATTESTATION-LEDGER block is truncated (BEGIN without END) in $DOSSIER — cannot verify header"
      exit 1
    fi

    # Assert the canonical 5-column header is present in the block. Here-string
    # (not printf | grep): $BLOCK can exceed the 64KB pipe buffer on a large
    # dossier; under set -o pipefail an early grep match would SIGPIPE the printf
    # (141), pipefail propagate 141, and a present header be misread as absent.
    # A here-string has no pipe producer to kill. -qF keeps fixed-string matching.
    # This header string is byte-identical to the grader's attestation-header
    # assertion and the normalize-attestation-block sanity grep.
    if grep -qF "| Action | Done? | By whom | Date | Note |" <<<"$BLOCK"; then
      echo "attestation header OK — canonical 5-column header present"
      exit 0
    fi

    echo "ERROR: ATTESTATION-LEDGER block does not carry the canonical 5-column header '| Action | Done? | By whom | Date | Note |' — run normalize-attestation-block to repair"
    exit 1
    ;;

  # ── verify-audit-trail-header ───────────────────────────────────────────────
  # Read-only completion gate: assert the dossier's AUDIT-TRAIL block carries the
  # canonical 11-column header (tail `| Evidence confidence | Auditing model | Skill
  # version |`). Like verify-attestation-header — and unlike verify-id-preservation /
  # verify-builder-data (which no-op when there is no prior dossier) — this gate is
  # MEANINGFUL ON A FIRST RUN: it is the mechanical catch for a non-canonical first-run
  # header (e.g. a paraphrased `Confidence` for `Evidence confidence`) that the grader's
  # audit-trail-header assertion would otherwise reject. The repair action for an exit-1
  # here is normalize-audit-trail-header (header-only); this subcommand only detects.
  verify-audit-trail-header)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: verify-audit-trail-header requires a dossier file argument"
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    # Fence-strip the dossier so a quoted canonical header inside a code fence
    # (example, injected content) cannot satisfy the gate. This awk fence-stripper
    # is byte-for-byte the same one verify-markers / verify-attestation-header use —
    # keep all of them in sync so every subcommand agrees on fence grammar: 0-3
    # leading spaces + 3+ backticks or 3+ tildes opens a fence; a matching-or-longer
    # run of the same character at 0-3 leading spaces closes it.
    STRIPPED=$(awk '
      /^ ? ? ?(```|~~~)/ {
        s = $0; sub(/^ */, "", s)
        c = substr(s, 1, 1)
        n = 1
        while (substr(s, n + 1, 1) == c) n++
        if (f == 0) { f = 1; fc = c; fl = n }
        else if (c == fc && n >= fl) { f = 0 }
        next
      }
      !f' "$DOSSIER")

    # Extract the AUDIT-TRAIL block from the fence-stripped text. Mirrors the grader's
    # extractor (/BEGIN/{p=1;next}/END/{p=0}p) so the two assert the same block — here
    # applied to STRIPPED so a fenced BEGIN/END is already gone.
    BLOCK=$(printf '%s\n' "$STRIPPED" | awk '/AUDIT-TRAIL-BEGIN/{p=1;next}/AUDIT-TRAIL-END/{p=0}p')

    if [ -z "$BLOCK" ]; then
      echo "ERROR: no AUDIT-TRAIL block (outside code fences) found in $DOSSIER — cannot verify header"
      exit 1
    fi

    # Truncation guard (WR-01): the extractor above sets p=1 at BEGIN and only clears
    # it at END, so a BEGIN with NO matching END captures the file tail as $BLOCK — and
    # a canonical header sitting in that tail would spuriously pass. Require the END
    # marker too (mirrors verify-attestation-header). Reached only when $BLOCK is
    # non-empty, i.e. BEGIN is present, so a missing END here = truncated.
    if ! grep -qF "AUDIT-TRAIL-END" <<<"$STRIPPED"; then
      echo "ERROR: AUDIT-TRAIL block is truncated (BEGIN without END) in $DOSSIER — cannot verify header"
      exit 1
    fi

    # Assert the canonical 11-column header is present in the block. Here-string
    # (not printf | grep): $BLOCK can exceed the 64KB pipe buffer on a large dossier;
    # under set -o pipefail an early grep match would SIGPIPE the printf (141),
    # pipefail propagate 141, and a present header be misread as absent. A here-string
    # has no pipe producer to kill. -qF keeps fixed-string matching. This TAIL string
    # is byte-identical to the grader's audit-trail-header assertion.
    if grep -qF "| Evidence confidence | Auditing model | Skill version |" <<<"$BLOCK"; then
      echo "audit-trail header OK — canonical 11-column header present"
      exit 0
    fi

    echo "ERROR: AUDIT-TRAIL block does not carry the canonical 11-column header (tail '| Evidence confidence | Auditing model | Skill version |') — run normalize-audit-trail-header to repair"
    exit 1
    ;;

  # ── normalize-audit-trail-header ────────────────────────────────────────────
  # HEADER-ONLY repair, mechanized: replace ONLY the AUDIT-TRAIL header row and its
  # `|---|` separator row with the canonical lines copied verbatim from the sibling
  # template, so a first-run dossier always carries the canonical 11-column header. This
  # is NOT a wholesale block-replace (the sibling normalize-attestation-block does that
  # for ATTESTATION-LEDGER) — the AUDIT-TRAIL block ACCUMULATES data rows across runs, so
  # the repair must preserve every data row verbatim and refuse to change the data-row
  # count (never wipe audit history). SCOPED to AUDIT-TRAIL only (never ATTESTATION-LEDGER).
  normalize-audit-trail-header)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: normalize-audit-trail-header requires a dossier file argument"
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    # ── 1. Resolve the canonical header + separator lines from the sibling template ──
    # SCRIPT_DIR is scripts/; the template is ../references/report-template.md.
    TEMPLATE="$SCRIPT_DIR/../references/report-template.md"
    if [ ! -f "$TEMPLATE" ]; then
      echo "ERROR: canonical template not found: $TEMPLATE"
      exit 1
    fi
    # Within the template's AUDIT-TRAIL span, the header row is the first `|`-row whose
    # first cell is `Run date`; the canonical separator is the very next `|`-row (the
    # `|---|`-style line). Extract both deterministically.
    CANON_HEADER=$(awk '
      /AUDIT-TRAIL-BEGIN/ { p = 1; next }
      /AUDIT-TRAIL-END/   { p = 0 }
      p && /^\|[[:space:]]*Run date[[:space:]]*\|/ { print; exit }
    ' "$TEMPLATE")
    CANON_SEP=$(awk '
      /AUDIT-TRAIL-BEGIN/ { p = 1; next }
      /AUDIT-TRAIL-END/   { p = 0 }
      p && h && /^\|/ { print; exit }
      p && /^\|[[:space:]]*Run date[[:space:]]*\|/ { h = 1 }
    ' "$TEMPLATE")
    if [ -z "$CANON_HEADER" ] || [ -z "$CANON_SEP" ]; then
      echo "ERROR: canonical AUDIT-TRAIL header/separator missing or empty in template: $TEMPLATE"
      exit 1
    fi
    # Defence in depth: the canonical header must carry the 11-column tail.
    if ! grep -qF "| Evidence confidence | Auditing model | Skill version |" <<<"$CANON_HEADER"; then
      echo "ERROR: template AUDIT-TRAIL header is not the canonical 11-column form: $TEMPLATE"
      exit 1
    fi

    # ── 2. Locate the dossier's AUDIT-TRAIL block FENCE-AWARELY ──
    # A BEGIN/END token inside a code fence (quoted example, injected content) is not the
    # real block. Record the 1-based line numbers of the first real BEGIN line and the
    # first real END at-or-after it, both OUTSIDE fences. A real marker line carries the
    # token but is not a table row (no '|') — same test normalize-attestation-block uses.
    BEGIN_LINE=0
    END_LINE=0
    LINENO_CTR=0
    IN_FENCE=0
    FENCE_CHAR=''
    FENCE_LEN=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      fence_track "$LINE"
      [ "$IN_FENCE" -eq 1 ] && continue
      case "$LINE" in
        *'|'*) continue ;;
      esac
      if [ "$BEGIN_LINE" -eq 0 ]; then
        case "$LINE" in
          *AUDIT-TRAIL-BEGIN*) BEGIN_LINE=$LINENO_CTR ;;
        esac
      elif [ "$END_LINE" -eq 0 ]; then
        case "$LINE" in
          *AUDIT-TRAIL-END*) END_LINE=$LINENO_CTR ;;
        esac
      fi
    done < "$DOSSIER"

    if [ "$BEGIN_LINE" -eq 0 ] || [ "$END_LINE" -eq 0 ] || [ "$END_LINE" -le "$BEGIN_LINE" ]; then
      echo "ERROR: no AUDIT-TRAIL block (BEGIN..END outside code fences) found in $DOSSIER — cannot normalize header"
      exit 1
    fi

    # ── 3. Within the block, find the header row + its separator; count data rows ──
    # The header row is the first `|`-row in the block that is NEITHER a `|---|`-style
    # separator NOR a data row beginning with a date (`| YYYY-`). Its separator is the
    # immediately-following `|`-row (the `|---|` line). A data row is any other `|`-row
    # (date-prefixed accumulated rows, or the seeded `| <date> |` placeholder). We do
    # NOT key on the column text (it may be paraphrased), only on structure/position.
    HEADER_LINE=0
    SEP_LINE=0
    DATA_BEFORE=0
    LINENO_CTR=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      [ "$LINENO_CTR" -le "$BEGIN_LINE" ] && continue
      [ "$LINENO_CTR" -ge "$END_LINE" ] && break
      case "$LINE" in
        '|'*) ;;
        *) continue ;;   # not a table row
      esac
      # Pure separator row: pipes, dashes, colons, spaces only.
      IS_SEP=0
      case "$LINE" in
        *[!\|\ :-]*) ;;       # has some other char → not a pure separator
        *) IS_SEP=1 ;;
      esac
      if [ "$HEADER_LINE" -eq 0 ]; then
        # The first table row that is NOT a separator is the header row.
        if [ "$IS_SEP" -eq 0 ]; then
          HEADER_LINE=$LINENO_CTR
        fi
        # (A leading separator with no header before it is malformed; HEADER_LINE
        #  stays 0 and the guard below will catch it.)
        continue
      fi
      if [ "$SEP_LINE" -eq 0 ]; then
        # The first table row after the header is its separator.
        SEP_LINE=$LINENO_CTR
        continue
      fi
      # Everything after the header+separator is a data row.
      DATA_BEFORE=$((DATA_BEFORE + 1))
    done < "$DOSSIER"

    if [ "$HEADER_LINE" -eq 0 ] || [ "$SEP_LINE" -eq 0 ] || [ "$SEP_LINE" -ne $((HEADER_LINE + 1)) ]; then
      echo "ERROR: could not locate the AUDIT-TRAIL header row and its '|---|' separator in $DOSSIER — cannot normalize header"
      exit 1
    fi

    # ── 4. Rewrite: swap ONLY the header + separator lines for the canonical pair ──
    TMPFILE=$(make_tmpfile "$DOSSIER")
    trap 'rm -f "$TMPFILE"' EXIT
    LINENO_CTR=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      if [ "$LINENO_CTR" -eq "$HEADER_LINE" ]; then
        printf '%s\n' "$CANON_HEADER" >> "$TMPFILE"
      elif [ "$LINENO_CTR" -eq "$SEP_LINE" ]; then
        printf '%s\n' "$CANON_SEP" >> "$TMPFILE"
      else
        printf '%s\n' "$LINE" >> "$TMPFILE"
      fi
    done < "$DOSSIER"

    # Safety: never overwrite with empty output.
    if [ ! -s "$TMPFILE" ]; then
      echo "ERROR: normalize-audit-trail-header produced empty output — aborting"
      exit 1
    fi

    # ── 5. Data-row-count preservation guard (never wipe audit history) ──
    # Re-locate the block in the rewritten file and recount its data rows the same way.
    BEGIN2=0; END2=0; LINENO_CTR=0; IN_FENCE=0; FENCE_CHAR=''; FENCE_LEN=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      fence_track "$LINE"
      [ "$IN_FENCE" -eq 1 ] && continue
      case "$LINE" in *'|'*) continue ;; esac
      if [ "$BEGIN2" -eq 0 ]; then
        case "$LINE" in *AUDIT-TRAIL-BEGIN*) BEGIN2=$LINENO_CTR ;; esac
      elif [ "$END2" -eq 0 ]; then
        case "$LINE" in *AUDIT-TRAIL-END*) END2=$LINENO_CTR ;; esac
      fi
    done < "$TMPFILE"
    DATA_AFTER=0; HDR2=0; SEP2=0; LINENO_CTR=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      [ "$LINENO_CTR" -le "$BEGIN2" ] && continue
      [ "$LINENO_CTR" -ge "$END2" ] && break
      case "$LINE" in '|'*) ;; *) continue ;; esac
      IS_SEP=0
      case "$LINE" in *[!\|\ :-]*) ;; *) IS_SEP=1 ;; esac
      if [ "$HDR2" -eq 0 ]; then [ "$IS_SEP" -eq 0 ] && HDR2=1; continue; fi
      if [ "$SEP2" -eq 0 ]; then SEP2=1; continue; fi
      DATA_AFTER=$((DATA_AFTER + 1))
    done < "$TMPFILE"

    if [ "$DATA_AFTER" -ne "$DATA_BEFORE" ]; then
      echo "ERROR: normalize-audit-trail-header would change the data-row count — aborting (refusing to wipe audit history)"
      exit 1
    fi

    # Sanity: the canonical 11-column tail must now be present (the whole point).
    if ! grep -qF "| Evidence confidence | Auditing model | Skill version |" "$TMPFILE"; then
      echo "ERROR: normalize-audit-trail-header did not produce the canonical 11-column header — aborting"
      exit 1
    fi

    mv "$TMPFILE" "$DOSSIER"
    echo "normalize-audit-trail-header: AUDIT-TRAIL header normalized to the canonical 11-column form ($DATA_AFTER data rows preserved)"
    exit 0
    ;;

  # ── normalize-attestation-block ─────────────────────────────────────────────
  # Copy-not-recall, mechanized: deterministically replace the dossier's existing
  # ATTESTATION-LEDGER block with the canonical block from the sibling template, so a
  # first-run dossier always carries the canonical 5-col header. The model reconstructs
  # the whole block from understanding on first runs (different columns/order/intro), so
  # a prose "preserve it verbatim" rule cannot help — this script copies the block.
  # SCOPED to ATTESTATION-LEDGER only (never AUDIT-TRAIL — it carries a real seeded row).
  normalize-attestation-block)
    DOSSIER="${2:-}"
    if [ -z "$DOSSIER" ]; then
      echo "ERROR: normalize-attestation-block requires a dossier file argument"
      exit 1
    fi
    if [ ! -f "$DOSSIER" ]; then
      echo "ERROR: dossier file not found: $DOSSIER"
      exit 1
    fi

    # ── 1. Resolve the canonical block from the sibling template ──
    # SCRIPT_DIR is scripts/; the template is ../references/report-template.md.
    TEMPLATE="$SCRIPT_DIR/../references/report-template.md"
    if [ ! -f "$TEMPLATE" ]; then
      echo "ERROR: canonical template not found: $TEMPLATE"
      exit 1
    fi
    # Extract the inclusive BEGIN..END span. The END line prints exactly once (the
    # END test is evaluated and exits BEFORE the generic `f{print}`), avoiding the
    # double-print a naive `f{print} /END/{print;exit}` ordering produces.
    CANONICAL_BLOCK=$(awk '
      /ATTESTATION-LEDGER-BEGIN/ { f = 1 }
      /ATTESTATION-LEDGER-END/   { if (f) { print; exit } }
      f                          { print }
    ' "$TEMPLATE")
    # Guard: never emit an empty/partial block. Require both markers present.
    if [ -z "$CANONICAL_BLOCK" ] \
       || ! printf '%s\n' "$CANONICAL_BLOCK" | grep -qF "ATTESTATION-LEDGER-BEGIN" \
       || ! printf '%s\n' "$CANONICAL_BLOCK" | grep -qF "ATTESTATION-LEDGER-END"; then
      echo "ERROR: canonical ATTESTATION-LEDGER span missing or empty in template: $TEMPLATE"
      exit 1
    fi

    # ── 2. Locate the dossier's existing block FENCE-AWARELY ──
    # A BEGIN/END token inside a code fence (quoted example, injected content) is not
    # the real block. We record the 1-based line numbers of the first real BEGIN line
    # and the first real END line at-or-after it, both OUTSIDE fences. The marker is
    # anchored to a line whose ONLY non-marker content is comment/markup punctuation —
    # i.e. the token appears either as a bare token line (`ATTESTATION-LEDGER-BEGIN`)
    # or wrapped in an HTML comment (`<!-- ATTESTATION-LEDGER-BEGIN ... -->`), NOT as a
    # table-cell or prose mention. We test that the line, with the token and any
    # `<!--`/`-->`/leading-`#`/whitespace/trailing-prose removed, contains no `|`
    # (table row) — a marker line never contains a pipe.
    BEGIN_LINE=0
    END_LINE=0
    LINENO_CTR=0
    IN_FENCE=0
    FENCE_CHAR=''
    FENCE_LEN=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      fence_track "$LINE"
      [ "$IN_FENCE" -eq 1 ] && continue
      # A real marker line carries the token but is not a table row (no '|').
      case "$LINE" in
        *'|'*) continue ;;
      esac
      if [ "$BEGIN_LINE" -eq 0 ]; then
        case "$LINE" in
          *ATTESTATION-LEDGER-BEGIN*) BEGIN_LINE=$LINENO_CTR ;;
        esac
      elif [ "$END_LINE" -eq 0 ]; then
        case "$LINE" in
          *ATTESTATION-LEDGER-END*) END_LINE=$LINENO_CTR ;;
        esac
      fi
    done < "$DOSSIER"

    if [ "$BEGIN_LINE" -eq 0 ] || [ "$END_LINE" -eq 0 ] || [ "$END_LINE" -le "$BEGIN_LINE" ]; then
      echo "ERROR: no ATTESTATION-LEDGER block (BEGIN..END outside code fences) found in $DOSSIER — cannot normalize"
      exit 1
    fi

    # ── 3. Genuine-attestation guard (first-run safety) ──
    # Inspect the existing block's table DATA rows (lines beginning with '|', excluding
    # the '|---|' separator and the header row). A row is a GENUINE ATTESTATION — a human
    # recorded a completed action, which MUST be PROTECTED — iff (column-agnostically,
    # because the model reorders/renames columns) it contains ANY of: a checked box
    # (☑, or [x]/[X]), a real date (YYYY-MM-DD), or the word "attested". If any data row
    # is genuine, leave the block UNCHANGED. Otherwise (all rows unchecked ☐ with no real
    # date and no "attested" — template placeholders OR model-improvised first-run TASK
    # rows like `| Rotate AWS key … | ☐ | — | — | — |`) it is SAFE to replace.
    GENUINE=0
    LINENO_CTR=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      # Only inspect lines strictly between BEGIN and END.
      [ "$LINENO_CTR" -le "$BEGIN_LINE" ] && continue
      [ "$LINENO_CTR" -ge "$END_LINE" ] && break
      # Data rows start with '|'. Skip the separator row and the header row.
      case "$LINE" in
        '|'*) ;;
        *) continue ;;
      esac
      # Separator row: pipes, dashes, colons, spaces only.
      case "$LINE" in
        *[!\|\ :-]*) ;;          # has some other char → not a pure separator
        *) continue ;;           # pure separator → skip
      esac
      # Header row: contains "Action" / "Done?" / "Date" header words and no real
      # data. We cannot reliably distinguish header by text (columns are renamed), so
      # the genuine-attestation cues below simply do not match a header row anyway —
      # a header has no checked box, no real date, and no "attested". So we inspect
      # every '|' row uniformly; only completion evidence trips the guard.
      # Checked box: ☑ (U+2611) or [x]/[X].
      if printf '%s\n' "$LINE" | grep -qF '☑'; then GENUINE=1; break; fi
      if printf '%s\n' "$LINE" | grep -qE '\[[xX]\]'; then GENUINE=1; break; fi
      # Real date YYYY-MM-DD.
      if printf '%s\n' "$LINE" | grep -qE '[0-9]{4}-[0-9]{2}-[0-9]{2}'; then GENUINE=1; break; fi
      # The word "attested" (case-insensitive).
      if printf '%s\n' "$LINE" | grep -qiE 'attested'; then GENUINE=1; break; fi
    done < "$DOSSIER"

    if [ "$GENUINE" -eq 1 ]; then
      echo "normalize-attestation-block: genuine attestation row(s) present — left unchanged (re-run row preservation handled by verify-builder-data)"
      exit 0
    fi

    # ── 4. Safe to replace: rewrite the dossier, swapping BEGIN..END for canonical ──
    TMPFILE=$(make_tmpfile "$DOSSIER")
    trap 'rm -f "$TMPFILE"' EXIT
    LINENO_CTR=0
    while IFS= read -r LINE || [ -n "$LINE" ]; do
      LINENO_CTR=$((LINENO_CTR + 1))
      if [ "$LINENO_CTR" -lt "$BEGIN_LINE" ] || [ "$LINENO_CTR" -gt "$END_LINE" ]; then
        printf '%s\n' "$LINE" >> "$TMPFILE"
      elif [ "$LINENO_CTR" -eq "$BEGIN_LINE" ]; then
        # Emit the canonical block in place of the whole BEGIN..END span.
        printf '%s\n' "$CANONICAL_BLOCK" >> "$TMPFILE"
      fi
      # Lines BEGIN_LINE+1 .. END_LINE are dropped (replaced by canonical block above).
    done < "$DOSSIER"

    # Safety: never overwrite with empty output.
    if [ ! -s "$TMPFILE" ]; then
      echo "ERROR: normalize-attestation-block produced empty output — aborting"
      exit 1
    fi
    # Sanity: the canonical 5-col header must now be present (the whole point).
    if ! grep -qF "| Action | Done? | By whom | Date | Note |" "$TMPFILE"; then
      echo "ERROR: normalize-attestation-block did not produce the canonical 5-col header — aborting"
      exit 1
    fi

    mv "$TMPFILE" "$DOSSIER"
    echo "normalize-attestation-block: ATTESTATION-LEDGER block normalized to the canonical template form"
    exit 0
    ;;

  # ── help ───────────────────────────────────────────────────────────────────
  help)
    usage
    exit 0
    ;;

  # ── unknown subcommand ─────────────────────────────────────────────────────
  *)
    echo "ERROR: unknown subcommand '$SUBCMD'"
    usage
    exit 1
    ;;

esac
