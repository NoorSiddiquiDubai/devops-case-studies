#!/usr/bin/env bash
# preflight-ops-check.sh — Read-only Linux server hardening & release preflight audit.
# Usage: ./preflight-ops-check.sh [--max-disk-pct 85] [--ollama-port 11434] [--backup-dir <BACKUP_DIR>]
# Exits 0 if all checks pass or warn only; exits 1 if any critical check fails.
set -euo pipefail

MAX_DISK_PCT=85
OLLAMA_PORT=11434
BACKUP_DIR=""
FAILURES=0

usage() {
  echo "Usage: $0 [--max-disk-pct N] [--ollama-port PORT] [--backup-dir DIR]"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --max-disk-pct) MAX_DISK_PCT="${2:?missing value}"; shift 2 ;;
    --ollama-port)  OLLAMA_PORT="${2:?missing value}"; shift 2 ;;
    --backup-dir)   BACKUP_DIR="${2:?missing value}"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

pass() { echo "[PASS] $*"; }
warn() { echo "[WARN] $*"; }
fail() { echo "[FAIL] $*"; FAILURES=$((FAILURES + 1)); }

# 1. Root filesystem disk usage
DISK_PCT=$(df -P / | awk 'NR==2 {gsub("%", "", $5); print $5}')
if [ "${DISK_PCT:-100}" -ge "$MAX_DISK_PCT" ]; then
  fail "Root disk usage is ${DISK_PCT}% (threshold: ${MAX_DISK_PCT}%)."
else
  pass "Root disk usage is ${DISK_PCT}% (below ${MAX_DISK_PCT}%)."
fi

# 2. Check that local LLM port (if listening) is bound to loopback only
if command -v ss >/dev/null 2>&1; then
  LISTENERS=$(ss -tlnH "sport = :${OLLAMA_PORT}" 2>/dev/null || true)
  if [ -z "$LISTENERS" ]; then
    pass "Port ${OLLAMA_PORT} is not listening on this host."
  elif echo "$LISTENERS" | grep -qE '(0\.0\.0\.0|\*|\[::\]):'"${OLLAMA_PORT}"; then
    fail "Port ${OLLAMA_PORT} is exposed on all interfaces — bind to 127.0.0.1:${OLLAMA_PORT}."
  else
    pass "Port ${OLLAMA_PORT} is bound to loopback only."
  fi
else
  warn "'ss' command not available; skipped port exposure check."
fi

# 3. SSH password authentication check (best-effort read-only)
if [ -r /etc/ssh/sshd_config ]; then
  if grep -Eq '^[[:space:]]*PasswordAuthentication[[:space:]]+yes' /etc/ssh/sshd_config; then
    fail "SSH PasswordAuthentication is enabled in /etc/ssh/sshd_config."
  else
    pass "SSH PasswordAuthentication is not explicitly enabled in /etc/ssh/sshd_config."
  fi
else
  warn "Cannot read /etc/ssh/sshd_config (non-root); skipped SSH config check."
fi

# 4. Optional backup freshness check (newest file within 26 hours)
if [ -n "$BACKUP_DIR" ]; then
  if [ ! -d "$BACKUP_DIR" ]; then
    fail "Backup directory does not exist: ${BACKUP_DIR}"
  else
    RECENT=$(find "$BACKUP_DIR" -maxdepth 2 -type f -mmin -1560 2>/dev/null | head -n 1 || true)
    if [ -n "$RECENT" ]; then
      pass "Recent backup found (<26h): ${RECENT}"
    else
      fail "No backup file modified in the last 26 hours under ${BACKUP_DIR}."
    fi
  fi
fi

if [ "$FAILURES" -gt 0 ]; then
  echo "PREFLIGHT FAILED: ${FAILURES} critical issue(s)."
  exit 1
fi
echo "PREFLIGHT PASSED: 0 critical issues."
