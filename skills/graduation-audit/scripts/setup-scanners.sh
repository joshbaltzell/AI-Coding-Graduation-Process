#!/usr/bin/env bash
# setup-scanners.sh — Install audit scanners at pinned, checksum-verified versions.
# Exit 0 = all scanners installed. Exit 1 = SHA mismatch or install failure. Exit 2 = unsupported platform.
set -euo pipefail

# shellcheck disable=SC2034  # SCRIPT_DIR follows project bash style pattern; kept for consistency
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

# ── Constants ────────────────────────────────────────────────────────────────────
TRIVY_VERSION="0.69.3"
INSTALL_DIR="$HOME/.graduation-audit/bin"

# ── Hardcoded SHA256 checksums for Trivy v0.69.3 ────────────────────────────────
# Source: https://github.com/aquasecurity/trivy/releases/download/v0.69.3/trivy_0.69.3_checksums.txt
# Fetched and embedded at script creation time — never trust a remote checksum file.
TRIVY_SHA_macOS_ARM64="a2f2179afd4f8bb265ca3c7aefb56a666bc4a9a411663bc0f22c3549fbc643a5"
TRIVY_SHA_macOS_64bit="fec4a9f7569b624dd9d044fca019e5da69e032700edbb1d7318972c448ec2f4e"
TRIVY_SHA_Linux_64bit="1816b632dfe529869c740c0913e36bd1629cb7688bd5634f4a858c1d57c88b75"
TRIVY_SHA_Linux_ARM64="7e3924a974e912e57b4a99f65ece7931f8079584dae12eb7845024f97087bdfd"

# ── Usage ────────────────────────────────────────────────────────────────────────
usage() {
  cat <<'USAGE'
setup-scanners.sh — Install graduation-audit scanners at pinned versions.

Usage:
  bash setup-scanners.sh [OPTIONS]

Options:
  --help, -h    Print this usage message and exit 0
  --dry-run     Print what would be installed (versions, URLs, install path)
                without downloading anything; exit 0

Exit codes:
  0  All scanners installed and verified (or already present at pinned version)
  1  SHA mismatch or install failure
  2  Unsupported platform (Windows/MSYS or unknown OS/arch)

Scanners managed by this script:
  trivy v0.69.3  — direct binary download with SHA256 verification

Other scanners (gitleaks, semgrep, opengrep, pip-audit):
  This script emits install hints for these; it does not auto-install them.
  See references/detection-patterns.md section "Tool install one-liners" for
  the exact commands. Run them manually when prompted by the skill.

Install path: ~/.graduation-audit/bin/

Security: never run as root; no package-manager install; checksums are hardcoded
  in this script and verified before any extraction. HTTPS downloads only.
USAGE
}

# ── Parse flags ───────────────────────────────────────────────────────────────────
DRY_RUN=0
for ARG in "$@"; do
  case "$ARG" in
    --help|-h) usage; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    *) echo "ERROR: unknown argument: $ARG"; exit 1 ;;
  esac
done

# ── Platform detection ────────────────────────────────────────────────────────────
OS=$(uname -s)
ARCH=$(uname -m)

# Map OS and ARCH to Trivy binary URL components and checksum key
case "$OS" in
  Darwin)
    case "$ARCH" in
      arm64)
        TRIVY_FILENAME="trivy_${TRIVY_VERSION}_macOS-ARM64.tar.gz"
        TRIVY_SHA="$TRIVY_SHA_macOS_ARM64"
        SHASUM_CMD="shasum -a 256"
        ;;
      x86_64)
        TRIVY_FILENAME="trivy_${TRIVY_VERSION}_macOS-64bit.tar.gz"
        TRIVY_SHA="$TRIVY_SHA_macOS_64bit"
        SHASUM_CMD="shasum -a 256"
        ;;
      *)
        echo "ERROR: unsupported platform: $OS/$ARCH — run the scanner install manually; see references/detection-patterns.md section \"Tool install one-liners\" for the commands"
        exit 2
        ;;
    esac
    ;;
  Linux)
    case "$ARCH" in
      x86_64)
        TRIVY_FILENAME="trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
        TRIVY_SHA="$TRIVY_SHA_Linux_64bit"
        SHASUM_CMD="sha256sum"
        ;;
      aarch64|arm64)
        TRIVY_FILENAME="trivy_${TRIVY_VERSION}_Linux-ARM64.tar.gz"
        TRIVY_SHA="$TRIVY_SHA_Linux_ARM64"
        SHASUM_CMD="sha256sum"
        ;;
      *)
        echo "ERROR: unsupported platform: $OS/$ARCH — run the scanner install manually; see references/detection-patterns.md section \"Tool install one-liners\" for the commands"
        exit 2
        ;;
    esac
    ;;
  *)
    echo "ERROR: unsupported platform: $OS/$ARCH — run the scanner install manually; see references/detection-patterns.md section \"Tool install one-liners\" for the commands"
    exit 2
    ;;
esac

TRIVY_URL="https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/${TRIVY_FILENAME}"

# ── Dry-run mode ──────────────────────────────────────────────────────────────────
if [ "$DRY_RUN" -eq 1 ]; then
  echo "Dry-run mode — nothing will be downloaded or installed."
  echo ""
  echo "Install path: $INSTALL_DIR"
  echo ""
  echo "Trivy v${TRIVY_VERSION}:"
  echo "  Platform: $OS/$ARCH"
  echo "  URL:      $TRIVY_URL"
  echo "  SHA256:   $TRIVY_SHA"
  echo "  Checksum tool: $SHASUM_CMD"
  echo ""
  echo "Other scanners (install hints only — not auto-installed):"
  echo "  gitleaks, semgrep, opengrep, pip-audit:"
  echo "  See references/detection-patterns.md section \"Tool install one-liners\" for the exact commands."
  exit 0
fi

# ── Create install directory and export PATH ──────────────────────────────────────
# NOTE: this export affects only this script's own process — the completion
# message below tells the builder how to make it persist, and run-conditions.sh
# prepends the same dir before detection.
mkdir -p "$INSTALL_DIR"
export PATH="$INSTALL_DIR:$PATH"

FAIL=0

# ── Trivy install block ───────────────────────────────────────────────────────────
# Idempotent check: if the pinned version is already present, skip the download.
TRIVY_ALREADY_INSTALLED=0
if command -v trivy >/dev/null 2>&1; then
  TRIVY_CURRENT=$(trivy --version 2>/dev/null | grep -oE 'Version: [0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/Version: //' || true)
  if [ "$TRIVY_CURRENT" = "$TRIVY_VERSION" ]; then
    echo "trivy: v${TRIVY_VERSION} already installed — skipping"
    TRIVY_ALREADY_INSTALLED=1
  else
    echo "trivy: found v${TRIVY_CURRENT:-unknown} — need v${TRIVY_VERSION}; installing..."
  fi
else
  echo "trivy: not found — installing v${TRIVY_VERSION}..."
fi

if [ "$TRIVY_ALREADY_INSTALLED" -eq 0 ]; then
  # Create temp dir; clean it up on exit regardless of success or failure.
  TMPDIR_WORK=$(mktemp -d)
  trap 'rm -rf "$TMPDIR_WORK"' EXIT

  DOWNLOAD_PATH="$TMPDIR_WORK/$TRIVY_FILENAME"

  echo "  Downloading: $TRIVY_URL"
  if ! curl -sSfL "$TRIVY_URL" -o "$DOWNLOAD_PATH"; then
    echo "ERROR: download failed for $TRIVY_URL"
    FAIL=1
  fi

  if [ "$FAIL" -eq 0 ]; then
    # SHA256 verification — compare against the hardcoded checksum.
    ACTUAL_SHA=$($SHASUM_CMD "$DOWNLOAD_PATH" | awk '{print $1}')
    if [ "$ACTUAL_SHA" != "$TRIVY_SHA" ]; then
      echo "ERROR: SHA mismatch for ${TRIVY_FILENAME} — aborting install; do not use the downloaded file"
      echo "  Expected: $TRIVY_SHA"
      echo "  Actual:   $ACTUAL_SHA"
      rm -f "$DOWNLOAD_PATH"
      FAIL=1
    else
      echo "  SHA256 verified: $ACTUAL_SHA"

      # Extract, make executable, and install.
      tar -xzf "$DOWNLOAD_PATH" -C "$TMPDIR_WORK" trivy
      chmod +x "$TMPDIR_WORK/trivy"
      mv "$TMPDIR_WORK/trivy" "$INSTALL_DIR/trivy"
      echo "  Installed: $INSTALL_DIR/trivy"

      # Verify the installed binary reports the expected version.
      INSTALLED_VER=$("$INSTALL_DIR/trivy" --version 2>/dev/null | grep -oE 'Version: [0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/Version: //' || true)
      if [ "$INSTALLED_VER" = "$TRIVY_VERSION" ]; then
        echo "trivy: v${TRIVY_VERSION} installed successfully"
      else
        echo "ERROR: installed trivy reports version '$INSTALLED_VER' — expected '$TRIVY_VERSION'"
        FAIL=1
      fi
    fi
  fi
fi

# ── Other scanner install hints ───────────────────────────────────────────────────
# Only Trivy gets the full pinned-binary treatment here (it is the only scanner with
# a confirmed pinned version and SHA requirement). For the others, emit human-readable
# install hints pointing back to the detection-patterns.md reference.
echo ""
echo "Other scanners — install hints (run these yourself if absent):"

for TOOL in gitleaks semgrep opengrep pip-audit; do
  if command -v "$TOOL" >/dev/null 2>&1; then
    TOOL_VERSION=$("$TOOL" --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    if [ -n "$TOOL_VERSION" ]; then
      echo "  $TOOL: present (v$TOOL_VERSION) — no action needed"
    else
      echo "  $TOOL: present — no action needed"
    fi
  else
    echo "  $TOOL: absent — see references/detection-patterns.md section \"Tool install one-liners\""
  fi
done

# ── Result ────────────────────────────────────────────────────────────────────────
if [ "$FAIL" -ne 0 ]; then
  exit 1
fi
echo ""
echo "setup complete — scanners installed to $INSTALL_DIR"
echo ""
echo "IMPORTANT: $INSTALL_DIR is not on your PATH automatically."
echo "Run this in each shell (or add it to your shell profile) so the pinned"
echo "trivy is found — and takes precedence over any older copy on your PATH:"
echo ""
echo "  export PATH=\"\$HOME/.graduation-audit/bin:\$PATH\""
echo ""
echo "(run-conditions.sh prepends this directory itself, so detection works"
echo "either way — but direct trivy invocations need the export.)"
exit 0
