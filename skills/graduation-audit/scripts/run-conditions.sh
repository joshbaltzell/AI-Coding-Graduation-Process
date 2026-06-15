#!/usr/bin/env bash
# run-conditions.sh — Detect and print run conditions for the graduation-audit skill.
# Exit 0 = detection complete (absent scanners/auth are informational, not failures).
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

# ── Scanner install dir ─────────────────────────────────────────────────────────
# Prepend the setup-scanners.sh install dir so (a) scanners it installed are
# detected even though its PATH export does not persist across processes, and
# (b) the pinned trivy there takes precedence over any older copy on PATH
# (pinned version + SHA checksums live in setup-scanners.sh; the supply-chain
# rationale for pinning lives in references/detection-patterns.md § Trivy pin note).
export PATH="$HOME/.graduation-audit/bin:$PATH"

# ── Argument parsing ────────────────────────────────────────────────────────────
# Optional first positional argument: path to an existing dossier file, or a
# directory to search for GRADUATION-AUDIT.md.
# Optional --deployed-url <URL>: URL to probe for network reachability.
# Only treat $1 as the path when it does not start with "-" — otherwise a
# flag-first invocation (e.g. `run-conditions.sh --deployed-url <URL>`)
# would swallow the flag as the search path.
DOSSIER_SEARCH_PATH="$(pwd)"
if [ $# -gt 0 ] && [ "${1#-}" = "$1" ]; then
  DOSSIER_SEARCH_PATH="$1"
  shift
fi
DEPLOYED_URL=""

# Parse named flags from remaining arguments
while [ $# -gt 0 ]; do
  case "$1" in
    --deployed-url)
      if [ -z "${2:-}" ]; then
        echo "ERROR: --deployed-url requires a URL argument"
        exit 1
      fi
      DEPLOYED_URL="$2"
      shift 2
      ;;
    *)
      echo "ERROR: unknown argument: $1"
      exit 1
      ;;
  esac
done

FAIL=0

# ── Probe timeout helper ────────────────────────────────────────────────────────
# Bound network probes to PROBE_TIMEOUT seconds so a stalled CLI (firebase and
# aws are network calls) cannot hang the detection step or a headless run.
# Uses coreutils `timeout` when available; otherwise a bash background
# watchdog (stock macOS ships no `timeout`).
PROBE_TIMEOUT=15
run_with_timeout() {
  # The probe's stdout is captured via a temp file, NOT inherited directly:
  # if the probe spawns a child that survives the watchdog kill (node CLIs
  # do this), an inherited pipe fd would keep the caller's $(...) command
  # substitution blocked until the orphan exits — defeating the timeout.
  _PROBE_OUT=$(mktemp)
  if command -v timeout >/dev/null 2>&1; then
    _PROBE_RC=0
    timeout "$PROBE_TIMEOUT" "$@" > "$_PROBE_OUT" || _PROBE_RC=$?
  else
    "$@" > "$_PROBE_OUT" &
    CMD_PID=$!
    # Watchdog: kill the probe if it outlives the budget. Output redirected
    # so the watchdog itself cannot hold open a command-substitution pipe.
    ( sleep "$PROBE_TIMEOUT"; kill "$CMD_PID" 2>/dev/null ) >/dev/null 2>&1 &
    WATCHDOG_PID=$!
    _PROBE_RC=0
    wait "$CMD_PID" 2>/dev/null || _PROBE_RC=$?
    kill "$WATCHDOG_PID" 2>/dev/null || true
  fi
  cat "$_PROBE_OUT"
  rm -f "$_PROBE_OUT"
  return $_PROBE_RC
}

# ── Header ──────────────────────────────────────────────────────────────────────
echo "Run conditions detected:"

# ── Interactive detection ────────────────────────────────────────────────────────
# This script can only see TERMINAL-level signals: TTYs on stdin/stdout and
# CI-ish env vars. It CANNOT see whether an agent session has a human present —
# an agent's shell tool never has a TTY (in EVERY session, interactive or not),
# so "no TTY" here does NOT mean "no human". The key is three-valued and
# labeled honestly; SKILL.md Phase 0 owns the headless decision. Detection
# never sets FAIL=1 (exit-0-always contract is preserved).
#   yes      — stdin AND stdout are TTYs and no CI signal: a human terminal.
#   no (CI)  — CI=true or TERM=dumb: genuinely non-interactive.
#   no (terminal); agent session may still be interactive
#            — no TTY but no CI signal either: expected whenever an agent runs
#              this script; the chat session may well have a human. This value
#              alone must NOT trigger headless mode.
if [ -n "${CI:-}" ] || [ "${TERM:-}" = "dumb" ]; then
  INTERACTIVE_MODE="no (CI)"
elif [ -t 0 ] && [ -t 1 ]; then
  INTERACTIVE_MODE=yes
else
  INTERACTIVE_MODE="no (terminal); agent session may still be interactive"
fi
echo "- Interactive: $INTERACTIVE_MODE"

# ── Repo detection ──────────────────────────────────────────────────────────────
if test -d .git; then
  echo "- Repo: present"
  # Repo sizing — tracked-file count and LOC estimate
  TRACKED_FILES=$(git ls-files 2>/dev/null | wc -l | tr -d ' ')
  # Stream all tracked content through a single wc: a missing tracked file
  # (deleted-but-not-committed, sparse checkout) must not abort the run under
  # set -euo pipefail, and xargs batching must not mis-total (each batch of
  # `xargs wc -l` emits its own "total" line; tail -1 would report only the
  # last batch). The trailing `|| true` absorbs the pipefail from cat's
  # nonzero exit on unreadable files; wc's count of the readable content
  # is still captured.
  TOTAL_LOC=$(git ls-files -z 2>/dev/null | xargs -0 cat 2>/dev/null | wc -l | tr -d ' ' || true)
  echo "- Repo tracked files: ${TRACKED_FILES:-unknown}"
  echo "- Repo LOC estimate: ${TOTAL_LOC:-unknown}"
  # Large = ≥1500 tracked files OR ≥150k LOC (matches SKILL.md Phase 0 and
  # detection-patterns.md § Large-repo sampling budget — both halves tested).
  REPO_LARGE=0
  if [ -n "$TRACKED_FILES" ] && [ "$TRACKED_FILES" -ge 1500 ] 2>/dev/null; then
    REPO_LARGE=1
  fi
  if [ -n "$TOTAL_LOC" ] && [ "$TOTAL_LOC" -ge 150000 ] 2>/dev/null; then
    REPO_LARGE=1
  fi
  if [ "$REPO_LARGE" -eq 1 ]; then
    echo "- Repo size: LARGE (≥1500 tracked files or ≥150k LOC) — sampling budget applies; see detection-patterns.md § Large-repo sampling budget"
  elif [ -n "$TRACKED_FILES" ] && [ "$TRACKED_FILES" -gt 0 ] 2>/dev/null; then
    echo "- Repo size: normal (${TRACKED_FILES} tracked files) — full sweep"
  else
    echo "- Repo size: unknown — full sweep"
  fi
else
  echo "- Repo: absent — running on a snapshot, git history checks degraded"
fi

# ── Network probe ───────────────────────────────────────────────────────────────
if [ -n "$DEPLOYED_URL" ]; then
  # --max-time bounds the whole transfer (a server that accepts the connection
  # then stalls would otherwise hold curl forever). On failure curl's -w still
  # emits "000" — do NOT append another fallback echo, or the failure path
  # yields "000000" which falsely passes the != "000" check.
  HTTP_CODE=$(curl --connect-timeout 5 --max-time "$PROBE_TIMEOUT" -s -o /dev/null -w '%{http_code}' "$DEPLOYED_URL" 2>/dev/null || true)
  if [ -n "$HTTP_CODE" ] && [ "$HTTP_CODE" != "000" ]; then
    echo "- Network to deployed app: reachable ($HTTP_CODE)"
  else
    echo "- Network to deployed app: unreachable — Phase 2.5 runtime probes skipped; auth findings will be [inferred]"
  fi
else
  echo "- Network to deployed app: not checked — pass --deployed-url to probe"
fi

# ── Cloud read (GCP) ─────────────────────────────────────────────────────────────
GCP_ACCOUNT=$(gcloud auth list --format='value(account)' 2>/dev/null | head -1 || true)
if [ -n "$GCP_ACCOUNT" ]; then
  echo "- Cloud read (GCP): authenticated as $GCP_ACCOUNT"
else
  echo "- Cloud read (GCP): not authenticated — cloud config checks degraded"
fi

# ── Cloud read (AWS) ─────────────────────────────────────────────────────────────
AWS_ACCOUNT=$(run_with_timeout aws sts get-caller-identity --output text --query Account 2>/dev/null || true)
if [ -n "$AWS_ACCOUNT" ]; then
  echo "- Cloud read (AWS): authenticated ($AWS_ACCOUNT)"
else
  echo "- Cloud read (AWS): not authenticated"
fi

# ── Firebase CLI ─────────────────────────────────────────────────────────────────
# A logged-out firebase CLI emits error JSON ({"status":"error",...}) to stdout
# and exits non-zero — so require BOTH exit 0 AND "status":"success" in the
# payload. Do not truncate the output (the keys may sit deep in pretty-printed
# JSON).
FIREBASE_OK=0
if FIREBASE_OUT=$(run_with_timeout firebase projects:list --json 2>/dev/null); then
  if printf '%s\n' "$FIREBASE_OUT" | grep -q '"status"[[:space:]]*:[[:space:]]*"success"'; then
    FIREBASE_OK=1
  fi
fi
if [ "$FIREBASE_OK" -eq 1 ]; then
  echo "- Firebase CLI: authenticated"
else
  echo "- Firebase CLI: not authenticated"
fi

# ── Scanner inventory ────────────────────────────────────────────────────────────
# Build the "- Scanners: ..." line listing each scanner present/absent, plus a
# required-vs-optional tier label per scanner so the Phase-0 "Optional tools"
# block can tell which scanners strengthen which gate. Labels follow the tiers
# in detection-patterns.md § Tool install one-liners — but install commands and
# the Trivy-pin warning are NEVER restated here; they stay canonical in that file.
#   required (Tier 1): gitleaks (secrets), pip-audit (the pkg-manager-matched SCA)
#   optional (Tier 2+): semgrep, opengrep (SAST); trivy (container/IaC); plus the
#                       two supplemental tools below (Socket.dev, checkov)
# The label is emitted unconditionally per scanner (present OR absent) so the
# classification is stable whether the runner has all tools or none.
declare_tier() {
  # Echo "required" or "optional" for a given scanner name.
  # GUARD: the default arm below maps every unlisted tool to "optional". If a
  # NEW required (Tier 1) SCA/gate tool is ever added to the scanner loop, name
  # it in the required arm here — otherwise it will be silently mislabeled
  # [optional].
  case "$1" in
    gitleaks|pip-audit) echo "required" ;;
    *) echo "optional" ;;
  esac
}

SCANNERS_LINE="- Scanners:"
OPTIONAL_LINE="- Optional tools:"

# Base 5 scanners (with version detection when present).
for TOOL in gitleaks semgrep opengrep trivy pip-audit; do
  TOOL_TIER=$(declare_tier "$TOOL")
  TOOL_PATH=$(command -v "$TOOL" 2>/dev/null || true)
  if [ -n "$TOOL_PATH" ]; then
    # Try to get version; suppress errors if --version isn't supported
    TOOL_VERSION=$("$TOOL" --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    if [ -n "$TOOL_VERSION" ]; then
      SCANNERS_LINE="$SCANNERS_LINE $TOOL present (v$TOOL_VERSION) [$TOOL_TIER] ·"
    else
      SCANNERS_LINE="$SCANNERS_LINE $TOOL present [$TOOL_TIER] ·"
    fi
  else
    SCANNERS_LINE="$SCANNERS_LINE $TOOL absent [$TOOL_TIER] ·"
  fi
  # Mirror the optional/extra scanners onto a dedicated companion line so a reader
  # can see the optional set at a glance (Tier 2+ SAST + container/IaC).
  if [ "$TOOL_TIER" = "optional" ]; then
    [ -n "$TOOL_PATH" ] && OPT_STATE=present || OPT_STATE=absent
    OPTIONAL_LINE="$OPTIONAL_LINE $TOOL $OPT_STATE ·"
  fi
done

# Supplemental optional/extra tools the base loop does not cover — detect the same
# present/absent way; both Tier 2+ (Socket.dev = supply-chain; checkov = container/IaC).
# The Socket CLI ships as `socket`; checkov as `checkov`.
for TOOL in socket checkov; do
  TOOL_PATH=$(command -v "$TOOL" 2>/dev/null || true)
  [ -n "$TOOL_PATH" ] && OPT_STATE=present || OPT_STATE=absent
  SCANNERS_LINE="$SCANNERS_LINE $TOOL $OPT_STATE [optional] ·"
  OPTIONAL_LINE="$OPTIONAL_LINE $TOOL $OPT_STATE ·"
done

# Trim trailing " ·" separators
SCANNERS_LINE="${SCANNERS_LINE% ·}"
OPTIONAL_LINE="${OPTIONAL_LINE% ·}"
echo "$SCANNERS_LINE"
echo "$OPTIONAL_LINE"

# ── Template version detection ──────────────────────────────────────────────────
# The path argument may be the dossier file itself, or a directory containing
# GRADUATION-AUDIT.md.
DOSSIER_FILE=""
if [ -f "$DOSSIER_SEARCH_PATH" ]; then
  DOSSIER_FILE="$DOSSIER_SEARCH_PATH"
elif [ -f "$DOSSIER_SEARCH_PATH/GRADUATION-AUDIT.md" ]; then
  DOSSIER_FILE="$DOSSIER_SEARCH_PATH/GRADUATION-AUDIT.md"
fi

TEMPLATE_VERSION=""
if [ -n "$DOSSIER_FILE" ] && [ -f "$DOSSIER_FILE" ]; then
  TEMPLATE_VERSION=$(grep -m1 'GRADUATION-AUDIT-TEMPLATE:' "$DOSSIER_FILE" 2>/dev/null \
    | sed 's/.*GRADUATION-AUDIT-TEMPLATE:[[:space:]]*//' \
    | sed 's/[[:space:]]*-->.*//' \
    | tr -d ' ' || true)
fi

if [ -n "$TEMPLATE_VERSION" ]; then
  echo "- Template version: $TEMPLATE_VERSION"
else
  echo "- Template version: none — first run"
fi

# ── Coverage row stubs ──────────────────────────────────────────────────────────
# Emit pipe-delimited Coverage table row stubs in the format from report-template.md.
# The model pastes these into the dossier Coverage table (one row per gate).
echo ""
echo "Coverage row stubs (paste into dossier):"
echo "| Gate | Status | Tool | Reason |"
echo "|---|---|---|---|"
echo "| Secrets — working tree | <✅/⚠️/❌> | gitleaks / fallback grep | <reason> |"
echo "| Secrets — full history | <✅/⚠️/❌> | gitleaks --log-opts=--all | <reason> |"
echo "| Dependency CVEs (SCA) | <✅/⚠️/❌> | <detected pkg manager + tool, e.g. pnpm audit> | <e.g. 'pnpm detected; pnpm audit ran'> |"
echo "| Slopsquat / supply chain | <✅/⚠️/❌> | lockfile check + npm/pip view | <reason> |"
echo "| SAST | <✅/⚠️/❌> | semgrep / opengrep / fallback grep | <reason> |"
echo "| Container/IaC scan | <✅/⚠️/❌/N/A> | trivy / checkov / — | <reason; or 'N/A — no Dockerfile/IaC detected'> |"

# ── Result ──────────────────────────────────────────────────────────────────────
if [ "$FAIL" -ne 0 ]; then
  exit 1
fi
echo ""
echo "run-conditions detection complete"
exit 0
