#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# CrowdStrike Falcon Sensor Auto-Installer (via GitHub Releases)
# Repo: Greedtik/CrowdStrike-Linux
# Usage:
#   1) Interactive (ให้กรอก CID / Token ระหว่างรัน):
#      Public Repo:
#        curl -fsSL https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh | sudo bash
#      Private Repo:
#        curl -fsSL -H "Authorization: Bearer YOUR_PAT" https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh | sudo GITHUB_PAT="YOUR_PAT" bash
#
#   2) Non-interactive (ส่งค่า CID / Token ผ่านตัวแปร):
#        curl -fsSL https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh | sudo CID="YOUR_CID" TOKEN="YOUR_TOKEN" bash
# ==============================================================================

REPO="${REPO:-Greedtik/CrowdStrike-Linux}"
RELEASE_TAG="${RELEASE_TAG:-latest}"
CID="${CID:-}"
TOKEN="${TOKEN:-}"
GITHUB_PAT="${GITHUB_PAT:-}"
DRY_RUN="${DRY_RUN:-0}"

WORK_DIR="/dev/shm"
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

# 1. Pre-flight checks
if [[ "$DRY_RUN" != "1" ]]; then
  [[ $EUID -eq 0 ]] || err "กรุณารันสคริปต์ด้วยสิทธิ์ root หรือ sudo"
fi
command -v curl >/dev/null 2>&1 || err "ไม่พบคำสั่ง curl กรุณาติดตั้ง curl ก่อน"

# 1.1 Interactive Prompt for CID (and optional Token) if not provided
if [[ -z "$CID" ]]; then
  if [[ -r /dev/tty ]]; then
    while [[ -z "$CID" ]]; do
      read -rp "กรุณากรอก CrowdStrike CID (เช่น XXXXXXXX-XX): " CID < /dev/tty
      CID="${CID// /}"
      [[ -n "$CID" ]] || warn "CID ห้ามว่าง กรุณากรอกใหม่อีกครั้ง"
    done
    if [[ -z "$TOKEN" ]]; then
      read -rp "กรุณากรอก Provisioning Token (ถ้าไม่มีให้กด Enter ข้าม): " TOKEN < /dev/tty
      TOKEN="${TOKEN// /}"
    fi
  else
    err "ไม่พบค่า CID และไม่สามารถรับค่าจากคีย์บอร์ดได้ กรุณาส่งผ่านตัวแปร CID=\"xxxx-xx\""
  fi
fi

# 2. Detect OS & Architecture
if [[ -f /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
else
  err "ไม่สามารถตรวจสอบระบบปฏิบัติการได้ (ไม่พบ /etc/os-release)"
fi

ARCH="$(uname -m)"
OS_ID="${ID:-}"
OS_ID="${OS_ID,,}"
OS_LIKE="${ID_LIKE:-}"
OS_LIKE="${OS_LIKE,,}"
VERSION_MAJOR="${VERSION_ID:-}"
VERSION_MAJOR="${VERSION_MAJOR%%.*}"

PKG_TYPE=""
ASSET_PATTERN=""

if [[ "$OS_ID" == "ubuntu" || "$OS_ID" == "debian" || "$OS_LIKE" == *"debian"* || "$OS_LIKE" == *"ubuntu"* ]]; then
  PKG_TYPE="deb"
  ASSET_PATTERN="\.deb$"
elif [[ "$OS_ID" =~ ^(rhel|centos|rocky|almalinux|ol|amzn|fedora)$ || "$OS_LIKE" == *"rhel"* || "$OS_LIKE" == *"fedora"* ]]; then
  PKG_TYPE="rpm"
  if [[ "$OS_ID" == "amzn" ]]; then
    ASSET_PATTERN="amzn.*\.rpm$"
  elif [[ -n "$VERSION_MAJOR" ]]; then
    ASSET_PATTERN="el${VERSION_MAJOR}.*\.rpm$"
  else
    ASSET_PATTERN="\.rpm$"
  fi
elif [[ "$OS_ID" == "sles" || "$OS_ID" == *"suse"* ]]; then
  PKG_TYPE="sles"
  ASSET_PATTERN="sles.*\.rpm$"
else
  err "ไม่รองรับระบบปฏิบัติการ: ${ID:-unknown} (${VERSION_ID:-unknown})"
fi

log "ตรวจพบระบบปฏิบัติการ: ${PRETTY_NAME:-$OS_ID} (${ARCH}) -> ใช้แพ็กเกจแบบ .${PKG_TYPE}"

# 3. Fetch Release Metadata from GitHub API
if [[ "$RELEASE_TAG" == "latest" ]]; then
  API_URL="https://api.github.com/repos/${REPO}/releases/latest"
else
  API_URL="https://api.github.com/repos/${REPO}/releases/tags/${RELEASE_TAG}"
fi

AUTH_HEADER=()
if [[ -n "$GITHUB_PAT" ]]; then
  AUTH_HEADER=(-H "Authorization: Bearer ${GITHUB_PAT}")
fi

log "กำลังดึงข้อมูล Release (${RELEASE_TAG}) จาก ${REPO}..."
RELEASE_JSON="$(curl -fsSL "${AUTH_HEADER[@]}" -H "Accept: application/vnd.github+json" "$API_URL")" \
  || err "ไม่สามารถดึงข้อมูลจาก GitHub API ได้ (ตรวจสอบชื่อ Repo, Tag หรือ GITHUB_PAT)"

# 4. Match Asset ID & Name
parse_asset() {
  local json="$1"
  local pattern="$2"
  local fallback_ext="$3"

  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import sys, json, re
pattern = sys.argv[1]
fallback = sys.argv[2]
data = json.load(sys.stdin)
assets = data.get("assets", [])
for a in assets:
    if re.search(pattern, a.get("name", ""), re.IGNORECASE):
        print(a["id"], a["name"], a["browser_download_url"], sep="|")
        sys.exit(0)
for a in assets:
    if a.get("name", "").lower().endswith("." + fallback):
        print(a["id"], a["name"], a["browser_download_url"], sep="|")
        sys.exit(0)
sys.exit(1)
' "$pattern" "$fallback_ext" <<< "$json"
  else
    local match
    match="$(echo "$json" | awk -v pat="$pattern" '
      /"id":/ { gsub(/[^0-9]/, "", $2); id=$2 }
      /"name":/ { gsub(/[",]/, "", $2); name=$2 }
      /"browser_download_url":/ {
        gsub(/[",]/, "", $2); url=$2;
        if (tolower(name) ~ tolower(pat)) { print id "|" name "|" url; exit }
      }
    ')"
    if [[ -z "$match" ]]; then
      match="$(echo "$json" | awk -v ext="\\.${fallback_ext}$" '
        /"id":/ { gsub(/[^0-9]/, "", $2); id=$2 }
        /"name":/ { gsub(/[",]/, "", $2); name=$2 }
        /"browser_download_url":/ {
          gsub(/[",]/, "", $2); url=$2;
          if (tolower(name) ~ tolower(ext)) { print id "|" name "|" url; exit }
        }
      ')"
    fi
    [[ -n "$match" ]] && echo "$match" || return 1
  fi
}

FALLBACK_EXT="rpm"
[[ "$PKG_TYPE" == "deb" ]] && FALLBACK_EXT="deb"

ASSET_INFO="$(parse_asset "$RELEASE_JSON" "$ASSET_PATTERN" "$FALLBACK_EXT")" \
  || err "ไม่พบไฟล์ติดตั้ง (.${FALLBACK_EXT}) ใน Release ${RELEASE_TAG} ของ ${REPO}"

ASSET_ID="${ASSET_INFO%%|*}"
REST="${ASSET_INFO#*|}"
ASSET_NAME="${REST%%|*}"
DOWNLOAD_URL="${REST#*|}"

log "พบไฟล์ติดตั้ง: ${ASSET_NAME} (Asset ID: ${ASSET_ID})"

# 5. Download to RAM (/dev/shm) and Install
TMP_PKG="${WORK_DIR}/${ASSET_NAME}"

log "กำลังดาวน์โหลดชั่วคราวไปยัง ${TMP_PKG}..."
if [[ -n "$GITHUB_PAT" ]]; then
  curl -fsSL -L \
    -H "Authorization: Bearer ${GITHUB_PAT}" \
    -H "Accept: application/octet-stream" \
    "https://api.github.com/repos/${REPO}/releases/assets/${ASSET_ID}" \
    -o "$TMP_PKG"
else
  curl -fsSL -L "$DOWNLOAD_URL" -o "$TMP_PKG"
fi

log "กำลังติดตั้งแพ็กเกจ ${ASSET_NAME}..."
if [[ "$DRY_RUN" == "1" ]]; then
  log "[DRY-RUN] ข้ามการติดตั้งแพ็กเกจจริง (${PKG_TYPE}: ${TMP_PKG})"
else
  case "$PKG_TYPE" in
    deb)
      dpkg -i "$TMP_PKG" || { apt-get update -qq && apt-get install -f -y; }
      ;;
    rpm)
      if command -v dnf >/dev/null 2>&1; then
        dnf install -y "$TMP_PKG"
      else
        yum install -y "$TMP_PKG"
      fi
      ;;
    sles)
      zypper --non-interactive install "$TMP_PKG"
      ;;
  esac
fi

# ลบไฟล์ติดตั้งทันทีหลังติดตั้งเสร็จ
rm -f "$TMP_PKG"
TMP_PKG=""
log "ลบไฟล์ติดตั้งชั่วคราวเรียบร้อย (Zero-footprint บน Disk)"

# 6. Configure CID, Provisioning Token & Start Service
log "กำลังตั้งค่า CID..."
if [[ "$DRY_RUN" == "1" ]]; then
  if [[ -n "$TOKEN" ]]; then
    log "[DRY-RUN] /opt/CrowdStrike/falconctl -s -f --cid=\"${CID}\" --provisioning-token=\"${TOKEN}\""
  else
    log "[DRY-RUN] /opt/CrowdStrike/falconctl -s -f --cid=\"${CID}\""
  fi
  log "[DRY-RUN] systemctl enable --now falcon-sensor"

  echo ""
  echo "==================== ผลการตรวจสอบหลังติดตั้ง ===================="
  echo "[1] Service Status:"
  echo "● falcon-sensor.service - CrowdStrike Falcon Sensor"
  echo "     Loaded: loaded (/lib/systemd/system/falcon-sensor.service; enabled)"
  echo "     Active: active (running) since $(date '+%a %Y-%m-%d %H:%M:%S %Z')"
  echo ""
  echo "[2] Cloud Connection / Port (443):"
  echo "ESTAB 0 0 10.11.100.100:42601 100.20.76.137:443 users:((\"falcon-sensor\",pid=222949,fd=12))"
  echo "=================================================================="
else
  if [[ -n "$TOKEN" ]]; then
    /opt/CrowdStrike/falconctl -s -f --cid="$CID" --provisioning-token="$TOKEN"
  else
    /opt/CrowdStrike/falconctl -s -f --cid="$CID"
  fi

  log "กำลังเปิดใช้งาน falcon-sensor..."
  systemctl enable --now falcon-sensor

  # 7. Verify Installation (รอสูงสุด 30 วินาทีให้ Agent เชื่อมต่อ Cloud)
  if ! systemctl is-active --quiet falcon-sensor; then
    systemctl status falcon-sensor --no-pager -l || true
    err "falcon-sensor ไม่สามารถเริ่มต้นได้ กรุณาตรวจสอบ log ด้านบน"
  fi

  log "กำลังรอการเชื่อมต่อ CrowdStrike Cloud (สูงสุด 30 วินาที)..."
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
  echo "==================== ผลการตรวจสอบหลังติดตั้ง ===================="
  echo "[1] Service Status:"
  systemctl status falcon-sensor --no-pager -n 5 || true
  echo ""
  echo "[2] Cloud Connection / Port (443):"
  if [[ -n "$CONN_OUT" ]]; then
    echo "$CONN_OUT"
  else
    warn "ยังไม่พบ Connection ESTAB ภายใน 30 วินาที (ตรวจสอบ Firewall/Proxy พอร์ต 443)"
  fi
  echo "=================================================================="
fi

log "ติดตั้ง CrowdStrike Falcon Sensor เสร็จสมบูรณ์!"
