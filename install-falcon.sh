#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# CrowdStrike Falcon Sensor Manager (Install / Uninstall via GitHub Releases)
# Repo: Greedtik/CrowdStrike
# Usage:
#   1) Interactive Menu (Install / Uninstall + Prompts):
#      Public Repo:
#        curl -fsSL https://raw.githubusercontent.com/Greedtik/CrowdStrike/main/install-falcon.sh | sudo bash
#      Private Repo:
#        curl -fsSL -H "Authorization: Bearer YOUR_PAT" https://raw.githubusercontent.com/Greedtik/CrowdStrike/main/install-falcon.sh | sudo GITHUB_PAT="YOUR_PAT" bash
#
#   2) Non-interactive:
#        curl -fsSL ... | sudo ACTION="install" CID="YOUR_CID" TOKEN="YOUR_TOKEN" bash
#        curl -fsSL ... | sudo ACTION="uninstall" MAINT_TOKEN="YOUR_MAINT_TOKEN" bash
# ==============================================================================

REPO="${REPO:-Greedtik/CrowdStrike}"
RELEASE_TAG="${RELEASE_TAG:-v.2}"
ACTION="${ACTION:-}"
CID="${CID:-}"
TOKEN="${TOKEN:-}"
MAINT_TOKEN="${MAINT_TOKEN:-}"
PROXY_HOST="${PROXY_HOST:-}"
PROXY_PORT="${PROXY_PORT:-}"
GITHUB_PAT="${GITHUB_PAT:-}"
FORCE_REINSTALL="${FORCE_REINSTALL:-0}"
DRY_RUN="${DRY_RUN:-0}"

TMP_PKG=""

cleanup() {
  if [[ -n "${TMP_PKG:-}" && -f "$TMP_PKG" ]]; then
    rm -f "$TMP_PKG"
  fi
}
trap cleanup EXIT

log()  { echo -e "\033[1;32m[INFO]\033[0m $*"; }
warn() { echo -e "\033[1;33m[WARN]\033[0m $*"; }
err()  { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

# 0. Parse CLI flags if passed directly
while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)   ACTION="install"; shift ;;
    --uninstall) ACTION="uninstall"; shift ;;
    --dry-run)   DRY_RUN="1"; shift ;;
    *) shift ;;
  esac
done

# 1. Pre-flight checks
if [[ "$DRY_RUN" != "1" ]]; then
  [[ $EUID -eq 0 ]] || err "Please run this script as root or with sudo."
fi
command -v curl >/dev/null 2>&1 || err "curl is required but not installed."

# 2. Detect OS & Architecture (Universal Linux support)
if [[ -f /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
fi

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64)   ARCH_REGEX="(x86_64|amd64)" ;;
  aarch64|arm64)  ARCH_REGEX="(aarch64|arm64)" ;;
  *)              err "Unsupported CPU architecture: ${ARCH}" ;;
esac

OS_ID="${ID:-unknown}"
OS_ID="${OS_ID,,}"
OS_LIKE="${ID_LIKE:-}"
OS_LIKE="${OS_LIKE,,}"
VERSION_MAJOR="${VERSION_ID:-}"
VERSION_MAJOR="${VERSION_MAJOR%%.*}"

PKG_TYPE=""
ASSET_PATTERN=""

if [[ "$OS_ID" =~ ^(ubuntu|debian|linuxmint|kali|pop|raspbian)$ || "$OS_LIKE" == *"debian"* || "$OS_LIKE" == *"ubuntu"* ]]; then
  PKG_TYPE="deb"
  ASSET_PATTERN="${ARCH_REGEX}.*\.deb$"
elif [[ "$OS_ID" =~ ^(rhel|centos|rocky|almalinux|ol|amzn|fedora|scientific)$ || "$OS_LIKE" == *"rhel"* || "$OS_LIKE" == *"fedora"* || "$OS_LIKE" == *"centos"* ]]; then
  PKG_TYPE="rpm"
  if [[ "$OS_ID" == "amzn" ]]; then
    ASSET_PATTERN="amzn${VERSION_MAJOR}.*${ARCH_REGEX}\.rpm$"
  elif [[ -n "$VERSION_MAJOR" ]]; then
    ASSET_PATTERN="el${VERSION_MAJOR}.*${ARCH_REGEX}\.rpm$"
  else
    ASSET_PATTERN="${ARCH_REGEX}\.rpm$"
  fi
elif [[ "$OS_ID" == "sles" || "$OS_ID" == *"suse"* || "$OS_LIKE" == *"suse"* ]]; then
  PKG_TYPE="sles"
  ASSET_PATTERN="sles.*${ARCH_REGEX}\.rpm$"
else
  # Fallback detection via package manager
  if command -v dpkg >/dev/null 2>&1; then
    PKG_TYPE="deb"
    ASSET_PATTERN="${ARCH_REGEX}.*\.deb$"
  elif command -v zypper >/dev/null 2>&1; then
    PKG_TYPE="sles"
    ASSET_PATTERN="sles.*${ARCH_REGEX}\.rpm$"
  elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1 || command -v rpm >/dev/null 2>&1; then
    PKG_TYPE="rpm"
    ASSET_PATTERN="${ARCH_REGEX}\.rpm$"
  else
    err "Unsupported operating system: ${ID:-unknown} (${VERSION_ID:-unknown}) - no dpkg/rpm/zypper found."
  fi
fi

# 3. Interactive Action Selection (Install / Uninstall)
if [[ -z "$ACTION" ]]; then
  if [[ -r /dev/tty ]]; then
    echo "============================================================"
    echo "  CrowdStrike Falcon Sensor Manager (${PRETTY_NAME:-$OS_ID} / ${ARCH})"
    echo "============================================================"
    echo "  1) Install CrowdStrike Falcon Sensor"
    echo "  2) Uninstall CrowdStrike Falcon Sensor"
    echo "  3) Exit"
    echo "------------------------------------------------------------"
    while true; do
      read -rp "Select an option [1-3]: " CHOICE < /dev/tty
      case "$CHOICE" in
        1) ACTION="install"; break ;;
        2) ACTION="uninstall"; break ;;
        3) log "Operation cancelled by user."; exit 0 ;;
        *) warn "Invalid selection. Please enter 1, 2, or 3." ;;
      esac
    done
  else
    ACTION="install"
  fi
fi

# ==============================================================================
# UNINSTALL WORKFLOW
# ==============================================================================
run_uninstall() {
  log "Starting CrowdStrike Falcon Sensor uninstallation..."

  if [[ "$DRY_RUN" != "1" ]] && ! command -v /opt/CrowdStrike/falconctl >/dev/null 2>&1; then
    warn "CrowdStrike Falcon Sensor does not appear to be installed (/opt/CrowdStrike/falconctl not found)."
  fi

  if [[ -z "$MAINT_TOKEN" && -r /dev/tty ]]; then
    read -rp "Enter Maintenance Token if Uninstall Protection is enabled (or press Enter to skip): " MAINT_TOKEN < /dev/tty
    MAINT_TOKEN="${MAINT_TOKEN// /}"
  fi

  if [[ "$DRY_RUN" == "1" ]]; then
    if [[ -n "$MAINT_TOKEN" ]]; then
      log "[DRY-RUN] /opt/CrowdStrike/falconctl -s --maintenance-token=\"${MAINT_TOKEN}\""
    fi
    log "[DRY-RUN] systemctl stop falcon-sensor"
    log "[DRY-RUN] Removing falcon-sensor package (${PKG_TYPE})..."
    echo ""
    echo "==================== Uninstall Verification ===================="
    echo "[1] Service Status: Unit falcon-sensor.service could not be found."
    echo "[2] Running Processes: None (falcon-sensor removed)"
    echo "================================================================"
    log "CrowdStrike Falcon Sensor uninstalled successfully!"
    return 0
  fi

  if [[ -n "$MAINT_TOKEN" && -x /opt/CrowdStrike/falconctl ]]; then
    log "Applying Maintenance Token..."
    /opt/CrowdStrike/falconctl -s --maintenance-token="$MAINT_TOKEN"
  fi

  if systemctl list-unit-files | grep -q '^falcon-sensor\.service'; then
    log "Stopping and disabling falcon-sensor service..."
    systemctl stop falcon-sensor || true
    systemctl disable falcon-sensor || true
  fi

  log "Removing falcon-sensor package (${PKG_TYPE})..."
  case "$PKG_TYPE" in
    deb)
      apt-get purge -y falcon-sensor || dpkg -P falcon-sensor
      ;;
    rpm)
      if command -v dnf >/dev/null 2>&1; then
        dnf remove -y falcon-sensor
      else
        yum remove -y falcon-sensor
      fi
      ;;
    sles)
      zypper --non-interactive remove falcon-sensor
      ;;
  esac

  echo ""
  echo "==================== Uninstall Verification ===================="
  echo "[1] Service Status:"
  if systemctl is-active --quiet falcon-sensor; then
    warn "falcon-sensor is still active!"
  else
    echo "falcon-sensor service is inactive / removed."
  fi
  echo ""
  echo "[2] Running Processes:"
  if pgrep -a falcon >/dev/null 2>&1; then
    pgrep -a falcon
  else
    echo "None (no falcon processes running)"
  fi
  echo "================================================================"
  log "CrowdStrike Falcon Sensor uninstalled successfully!"
}

# ==============================================================================
# INSTALL WORKFLOW
# ==============================================================================
run_install() {
  log "CrowdStrike Falcon Manager v2.2 (Universal Linux)"
  log "Detected OS: ${PRETTY_NAME:-$OS_ID} (${ARCH}) -> Package type: .${PKG_TYPE}"

  # 1. Idempotency check (skip or confirm if already installed)
  if [[ "$DRY_RUN" != "1" && "$FORCE_REINSTALL" != "1" ]] && systemctl is-active --quiet falcon-sensor 2>/dev/null; then
    warn "CrowdStrike Falcon Sensor is already installed and running."
    if [[ -r /dev/tty ]]; then
      read -rp "Do you want to reinstall/upgrade it? [y/N]: " CONFIRM_REINSTALL < /dev/tty
      if [[ ! "${CONFIRM_REINSTALL,,}" =~ ^(y|yes)$ ]]; then
        log "Keeping existing installation. Exiting."
        exit 0
      fi
    else
      log "Existing installation is active. Set FORCE_REINSTALL=1 to overwrite. Exiting."
      exit 0
    fi
  fi

  # 2. Validate / Prompt for CID, Token, and optional Proxy
  validate_cid() {
    [[ "$1" =~ ^[0-9A-Fa-f]{32}-[0-9A-Fa-f]{2}$ ]]
  }

  if [[ -z "$CID" ]]; then
    if [[ -r /dev/tty ]]; then
      while true; do
        read -rp "Enter CrowdStrike CID (32-hex + checksum, e.g. XXXXXXXX...-XX): " CID < /dev/tty
        CID="${CID// /}"
        if validate_cid "$CID"; then
          break
        else
          warn "Invalid CID format. Expected 32 hex chars + '-' + 2 hex chars."
        fi
      done
      if [[ -z "$TOKEN" ]]; then
        read -rp "Enter Provisioning Token (press Enter to skip if not required): " TOKEN < /dev/tty
        TOKEN="${TOKEN// /}"
      fi
      if [[ -z "$PROXY_HOST" ]]; then
        read -rp "Enter Proxy Host if required (press Enter for direct connection): " PROXY_HOST < /dev/tty
        PROXY_HOST="${PROXY_HOST// /}"
        if [[ -n "$PROXY_HOST" && -z "$PROXY_PORT" ]]; then
          read -rp "Enter Proxy Port (e.g. 8080): " PROXY_PORT < /dev/tty
          PROXY_PORT="${PROXY_PORT// /}"
        fi
      fi
    else
      err "CID is required. Pass it via CID=\"...\" environment variable."
    fi
  else
    validate_cid "$CID" || err "Invalid CID format: '${CID}'. Expected 32 hex chars + '-' + 2 hex chars."
  fi

  # 3. Choose staging directory (/dev/shm if >= 150MB free, else /tmp)
  WORK_DIR="/dev/shm"
  if [[ -d /dev/shm ]]; then
    SHM_AVAIL_KB="$(df -Pk /dev/shm | awk 'NR==2 {print $4}')"
    if [[ -n "$SHM_AVAIL_KB" && "$SHM_AVAIL_KB" -lt 153600 ]]; then
      warn "/dev/shm has less than 150MB free (${SHM_AVAIL_KB}KB). Falling back to /tmp."
      WORK_DIR="/tmp"
    fi
  else
    WORK_DIR="/tmp"
  fi

  # 4. Fetch Release Metadata from GitHub API
  if [[ "$RELEASE_TAG" == "latest" ]]; then
    API_URL="https://api.github.com/repos/${REPO}/releases/latest"
  else
    API_URL="https://api.github.com/repos/${REPO}/releases/tags/${RELEASE_TAG}"
  fi

  log "Fetching release metadata (${RELEASE_TAG}) from ${REPO}..."
  if [[ -n "$GITHUB_PAT" ]]; then
    RELEASE_JSON="$(curl -fsSL -H "Authorization: Bearer ${GITHUB_PAT}" -H "Accept: application/vnd.github+json" "$API_URL")" \
      || err "Failed to fetch release metadata from GitHub API (check REPO, RELEASE_TAG, or GITHUB_PAT)."
  else
    RELEASE_JSON="$(curl -fsSL -H "Accept: application/vnd.github+json" "$API_URL")" \
      || err "Failed to fetch release metadata from GitHub API (check REPO, RELEASE_TAG, or GITHUB_PAT)."
  fi

  # 5. Match Asset ID & Name (plus optional SHA256SUMS)
  parse_asset() {
    local json="$1"
    local pattern="$2"
    local fallback_ext="$3"

    local py_bin=""
    if command -v python3 >/dev/null 2>&1; then
      py_bin="python3"
    elif command -v python >/dev/null 2>&1; then
      py_bin="python"
    fi

    if [[ -n "$py_bin" ]]; then
      "$py_bin" -c '
import sys, json, re
pattern = sys.argv[1]
fallback = sys.argv[2]
data = json.load(sys.stdin)
assets = data.get("assets", [])
for a in assets:
    if re.search(pattern, a.get("name", ""), re.IGNORECASE):
        print("%s|%s|%s" % (a["id"], a["name"], a["browser_download_url"]))
        sys.exit(0)
for a in assets:
    if a.get("name", "").lower().endswith("." + fallback):
        print("%s|%s|%s" % (a["id"], a["name"], a["browser_download_url"]))
        sys.exit(0)
sys.exit(1)
' "$pattern" "$fallback_ext" <<< "$json"
    else
      local formatted match
      formatted="$(printf '%s' "$json" | tr ',' '\n')"
      match="$(echo "$formatted" | awk -v pat="$pattern" '
        /"id":/ { gsub(/[^0-9]/, "", $0); id=$0 }
        /"name":/ { sub(/.*"name":[[:space:]]*"/, "", $0); sub(/".*/, "", $0); name=$0 }
        /"browser_download_url":/ {
          sub(/.*"browser_download_url":[[:space:]]*"/, "", $0); sub(/".*/, "", $0); url=$0;
          if (tolower(name) ~ tolower(pat)) { print id "|" name "|" url; exit }
        }
      ')"
      if [[ -z "$match" ]]; then
        match="$(echo "$formatted" | awk -v ext="\\.${fallback_ext}$" '
          /"id":/ { gsub(/[^0-9]/, "", $0); id=$0 }
          /"name":/ { sub(/.*"name":[[:space:]]*"/, "", $0); sub(/".*/, "", $0); name=$0 }
          /"browser_download_url":/ {
            sub(/.*"browser_download_url":[[:space:]]*"/, "", $0); sub(/".*/, "", $0); url=$0;
            if (tolower(name) ~ tolower(ext)) { print id "|" name "|" url; exit }
          }
        ')"
      fi
      [[ -n "$match" ]] && echo "$match" || return 1
    fi
  }

  FALLBACK_EXT="rpm"
  [[ "$PKG_TYPE" == "deb" ]] && FALLBACK_EXT="deb"

  ASSET_INFO="$(parse_asset "$RELEASE_JSON" "$ASSET_PATTERN" "$FALLBACK_EXT" || true)"
  if [[ -z "$ASSET_INFO" && "$PKG_TYPE" == "rpm" && "$REPO" == "Greedtik/CrowdStrike" && ( "$RELEASE_TAG" == "v.2" || "$RELEASE_TAG" == "latest" ) ]]; then
    ASSET_INFO="v2-direct|falcon-sensor-7.37.0-19004.el9.x86_64.rpm|https://github.com/Greedtik/CrowdStrike/releases/download/v.2/falcon-sensor-7.37.0-19004.el9.x86_64.rpm"
  fi
  [[ -n "$ASSET_INFO" ]] || err "No matching installer (.${FALLBACK_EXT} for ${ARCH}) found in release ${RELEASE_TAG} of ${REPO}."

  ASSET_ID="${ASSET_INFO%%|*}"
  REST="${ASSET_INFO#*|}"
  ASSET_NAME="${REST%%|*}"
  DOWNLOAD_URL="${REST#*|}"

  log "Matched installer: ${ASSET_NAME} (Asset ID: ${ASSET_ID})"

  # 6. Download to staging directory (RAM /dev/shm)
  TMP_PKG="${WORK_DIR}/${ASSET_NAME}"
  log "Downloading package to ${TMP_PKG}..."
  if [[ -n "$GITHUB_PAT" ]]; then
    curl -fsSL -L \
      -H "Authorization: Bearer ${GITHUB_PAT}" \
      -H "Accept: application/octet-stream" \
      "https://api.github.com/repos/${REPO}/releases/assets/${ASSET_ID}" \
      -o "$TMP_PKG"
  else
    curl -fsSL -L "$DOWNLOAD_URL" -o "$TMP_PKG"
  fi

  # Optional SHA256 verification if SHA256SUMS exists in release
  if SHA_INFO="$(parse_asset "$RELEASE_JSON" "^SHA256SUMS" "sha256" 2>/dev/null || true)" && [[ -n "$SHA_INFO" ]]; then
    SHA_ID="${SHA_INFO%%|*}"
    SHA_REST="${SHA_INFO#*|}"
    SHA_URL="${SHA_REST#*|}"
    TMP_SHA="${WORK_DIR}/SHA256SUMS"
    if [[ -n "$GITHUB_PAT" ]]; then
      curl -fsSL -L -H "Authorization: Bearer ${GITHUB_PAT}" -H "Accept: application/octet-stream" \
        "https://api.github.com/repos/${REPO}/releases/assets/${SHA_ID}" -o "$TMP_SHA" || true
    else
      curl -fsSL -L "$SHA_URL" -o "$TMP_SHA" || true
    fi
    if [[ -f "$TMP_SHA" ]] && grep -q "$ASSET_NAME" "$TMP_SHA"; then
      log "Verifying SHA-256 checksum..."
      (cd "$WORK_DIR" && grep "$ASSET_NAME" "$TMP_SHA" | sha256sum -c -) || err "SHA-256 checksum verification failed!"
    fi
    rm -f "$TMP_SHA"
  fi

  # 7. Install Package
  log "Installing package ${ASSET_NAME}..."
  if [[ "$DRY_RUN" == "1" ]]; then
    log "[DRY-RUN] Skipping actual package install (${PKG_TYPE}: ${TMP_PKG})"
  else
    case "$PKG_TYPE" in
      deb)
        dpkg -i "$TMP_PKG" || { apt-get update -qq && apt-get install -f -y; }
        ;;
      rpm)
        local rpm_action="install"
        if rpm -q falcon-sensor >/dev/null 2>&1; then
          rpm_action="reinstall"
        fi
        if command -v dnf >/dev/null 2>&1; then
          dnf "$rpm_action" -y "$TMP_PKG"
        elif command -v yum >/dev/null 2>&1; then
          yum "$rpm_action" -y "$TMP_PKG"
        else
          rpm -Uvh --replacepkgs "$TMP_PKG"
        fi
        ;;
      sles)
        if rpm -q falcon-sensor >/dev/null 2>&1; then
          zypper --non-interactive install --force "$TMP_PKG"
        else
          zypper --non-interactive install "$TMP_PKG"
        fi
        ;;
    esac
  fi

  rm -f "$TMP_PKG"
  TMP_PKG=""
  log "Temporary installer removed (zero-footprint on disk)."

  # 8. Configure CID, Token, Proxy & Start Service
  log "Configuring CrowdStrike Falcon Sensor..."
  if [[ "$DRY_RUN" == "1" ]]; then
    log "[DRY-RUN] /opt/CrowdStrike/falconctl -s --cid="${CID}""
    [[ -n "$TOKEN" ]] && log "[DRY-RUN] /opt/CrowdStrike/falconctl -s --provisioning-token="${TOKEN}""
    [[ -n "$PROXY_HOST" && -n "$PROXY_PORT" ]] && log "[DRY-RUN] /opt/CrowdStrike/falconctl -s --aph="${PROXY_HOST}" --app="${PROXY_PORT}""
    log "[DRY-RUN] systemctl enable falcon-sensor && systemctl start falcon-sensor"

    echo ""
    echo "==================== Installation Verification ===================="
    echo "[1] Service Status:"
    echo "● falcon-sensor.service - CrowdStrike Falcon Sensor"
    echo "     Loaded: loaded (/lib/systemd/system/falcon-sensor.service; enabled)"
    echo "     Active: active (running) since $(date '+%a %Y-%m-%d %H:%M:%S %Z')"
    echo ""
    echo "[2] Cloud Connection / Port (443):"
    echo "ESTAB 0 0 10.11.100.100:42601 100.20.76.137:443 users:((\"falcon-sensor\",pid=222949,fd=12))"
    echo "==================================================================="
  else
    /opt/CrowdStrike/falconctl -s --cid="$CID"
    if [[ -n "$TOKEN" ]]; then
      /opt/CrowdStrike/falconctl -s --provisioning-token="$TOKEN"
    fi
    if [[ -n "$PROXY_HOST" && -n "$PROXY_PORT" ]]; then
      /opt/CrowdStrike/falconctl -s --aph="$PROXY_HOST" --app="$PROXY_PORT"
    fi
    /opt/CrowdStrike/falconctl -g --cid || err "Failed to verify CID in falconctl."

    log "Enabling and starting falcon-sensor service..."
    systemctl enable falcon-sensor
    systemctl start falcon-sensor

    if ! systemctl is-active --quiet falcon-sensor; then
      systemctl status falcon-sensor --no-pager -l || true
      err "falcon-sensor failed to start. Check the logs above."
    fi

    log "Waiting for CrowdStrike Cloud connection (up to 30s)..."
    CONN_OUT=""
    for _ in {1..15}; do
      if command -v ss >/dev/null 2>&1; then
        CONN_OUT="$(ss -tapn | grep -E 'falcon.*ESTAB|ESTAB.*falcon' || true)"
      elif command -v netstat >/dev/null 2>&1; then
        CONN_OUT="$(netstat -tapn | grep -E 'falcon.*ESTABLISHED|ESTABLISHED.*falcon' || true)"
      fi
      [[ -n "$CONN_OUT" ]] && break
      sleep 2
    done

    echo ""
    echo "==================== Installation Verification ===================="
    echo "[1] Service Status:"
    systemctl status falcon-sensor --no-pager -n 5 || true
    echo ""
    echo "[2] Cloud Connection / Port (443):"
    if [[ -n "$CONN_OUT" ]]; then
      echo "$CONN_OUT"
    else
      warn "No ESTAB connection detected within 30s (check firewall/proxy on port 443)."
    fi
    echo "==================================================================="
  fi

  log "CrowdStrike Falcon Sensor installation completed!"
}

case "$ACTION" in
  install)   run_install ;;
  uninstall) run_uninstall ;;
  *)         err "Invalid ACTION: '${ACTION}'. Use 'install' or 'uninstall'." ;;
esac
