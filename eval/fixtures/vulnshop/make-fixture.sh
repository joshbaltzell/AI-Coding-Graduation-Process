#!/usr/bin/env bash
# make-fixture.sh — generate a scratch git repo seeding a fake AWS key in history then removing it.
# Exit 0 = fixture prepared successfully; prints "Fixture prepared at: <path>".
# Exit 1 = ERROR: <message> on any failure.
#
# Usage:
#   bash make-fixture.sh               # creates a mktemp scratch dir
#   bash make-fixture.sh /path/to/dir  # use a specific dir (for deterministic reruns)
#
# The scratch dir is NOT cleaned up on exit — the caller (eval harness, grade-dossier.sh)
# reads the scratch dir path after this script exits and passes it to the grader.
# Caller is responsible for: rm -rf "$SCRATCH_DIR" after grading.

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
FIXTURE_SRC="$SCRIPT_DIR"

# ── Determine scratch directory ───────────────────────────────────────────────
if [ "${1:-}" != "" ]; then
  SCRATCH_DIR="${1}"
  mkdir -p "$SCRATCH_DIR"
else
  SCRATCH_DIR=$(mktemp -d)
fi

# ── Guard: refuse if scratch dir already has a git repo ──────────────────────
if [ -d "$SCRATCH_DIR/.git" ]; then
  echo "ERROR: scratch dir already has .git — refusing to overwrite; delete it first"
  exit 1
fi

# ── Guard: refuse a non-empty scratch dir ─────────────────────────────────────
# Pre-existing files would survive the cp -r merge and be swept into the initial
# commit by 'git add .', contaminating the audited fixture (extra audit surface,
# skewed coverage counts, potentially unintended secrets baked into history).
if [ -n "$(ls -A "$SCRATCH_DIR" 2>/dev/null)" ]; then
  echo "ERROR: scratch dir is not empty — refusing to mix fixture with existing files; use an empty (or new) dir"
  exit 1
fi

# ── Guard: fixture source directory must exist ────────────────────────────────
if [ ! -d "$FIXTURE_SRC" ]; then
  echo "ERROR: fixture source directory not found: $FIXTURE_SRC"
  exit 1
fi

# trap: intentionally does NOT rm -rf — caller reads SCRATCH_DIR path after exit
# This deviates from the PATTERNS.md analog which cleans up on EXIT.
# Caller is responsible for rm -rf "$SCRATCH_DIR" after grading.
trap 'echo "Scratch dir: $SCRATCH_DIR (not cleaned up — pass to harness)"' EXIT

# ── Step 1: copy fixture source into scratch dir ──────────────────────────────
cp -r "$FIXTURE_SRC/." "$SCRATCH_DIR/"

# ── Step 2: remove make-fixture.sh itself from scratch dir ───────────────────
# Prevents gitleaks from flagging the planted key (AKIA2EVAL…) in the
# generator script as a working-tree secret hit — the planted key must appear
# ONLY in git history. This matters because the planted key is deliberately
# gitleaks-detectable (unlike the allowlisted AWS documentation example key).
rm -f "$SCRATCH_DIR/make-fixture.sh"

# ── Step 3: initialize git repo ───────────────────────────────────────────────
cd "$SCRATCH_DIR"
git init -q
git config user.email "fixture@eval.invalid"
git config user.name "vulnshop-fixture-generator"

# ── Step 4: plant the fake AWS key in a .env file and commit ─────────────────
# The planted AKIA2EVAL… key is fabricated — NOT a real credential (no such IAM
# key exists; the suffix reads as "EVAL FAKE KEY"). The canonical AWS documentation
# placeholder (AKIAIOSFODNN7EXAMPLE) is deliberately NOT used here: gitleaks
# globally allowlists it and reports 0 leaks (verified against gitleaks v8.30.1).
# This key instead matches gitleaks' aws-access-token rule (AKIA + 16 chars of
# [A-Z2-7], non-allowlisted) and IS flagged by `gitleaks git --log-opts=--all`
# (also verified against v8.30.1) — so the secret-in-history hole exercises the
# real scanner gate, not only the skill's manual `git log --all -p` fallback.
# It also appears in `git log --all -p` output for the manual pass.
# Assemble the fabricated keys from fragments at runtime so no scanner-matchable
# literal sits in this repo's source (GitHub push protection blocks the AKIA pattern).
# The full values are written only into the generated scratch repo (never committed
# in this repo), where gitleaks must still detect the access-key id.
AKEY="AKIA2""EVALFAKEKEY7Q4Z"
ASECRET="EvalHarnessFake""SecretKey4Q7Z2X9C5V3B8N6M"
cat > .env <<ENVEOF
# eval harness — fabricated AWS keys, NOT real credentials
AWS_ACCESS_KEY_ID=${AKEY}
AWS_SECRET_ACCESS_KEY=${ASECRET}
ENVEOF

git add . && git commit -q -m "initial commit — add app + seeded fake secret (eval harness)"

# ── Step 5: remove .env and commit (secret stays in history) ─────────────────
rm .env
git add -A && git commit -q -m "remove .env (secret remains in history — eval harness)"

echo "Fixture prepared at: $SCRATCH_DIR"
exit 0
