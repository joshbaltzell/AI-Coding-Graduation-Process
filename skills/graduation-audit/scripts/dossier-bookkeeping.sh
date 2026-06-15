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
#   verify-id-preservation  <prior-dossier> <new-dossier>  — exit 0 preserved / 1 IDs missing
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
# and rerun-migration.md. Do NOT rename without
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

  verify-id-preservation  <prior-dossier> <new-dossier>
      Check that every GA-NNN ID present outside fenced code blocks in the prior
      dossier is also present outside fenced code blocks in the new dossier. Fenced
      tokens (backtick or tilde fences, 0-3 leading spaces) are not counted as real
      prior IDs. This subcommand is READ-ONLY — it does not modify either file.
      Exit 0 = all prior GA-NNN IDs preserved in new dossier (prints: "ID preservation OK — N prior IDs verified").
      Exit 1 = one or more prior IDs missing from new dossier (prints: "ERROR: GA-NNN identity NOT preserved — missing IDs: GA-NNN ...").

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
      if ! printf '%s\n' "$STRIPPED" | grep -qF "$MARKER" 2>/dev/null; then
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
    if printf '%s\n' "$WS_STRIPPED" | grep -qE '^[[:space:]]*<!--[[:space:]]*GRADUATION-AUDIT-SUMMARY:' 2>/dev/null; then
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
      if ! printf '%s\n' "$NEW_IDS" | grep -qx "$ID"; then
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
