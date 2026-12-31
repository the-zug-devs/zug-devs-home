#!/bin/bash
# Fast-forward the local repo checkout so merged fixes reach this
# machine without anyone SSHing in. Never merges, never clobbers:
# if the pull cannot fast-forward, it logs and leaves the tree alone.
set -uo pipefail

REPO_DIR="${REPO_DIR:-$HOME/zug-devs-home}"
LOG_FILE="${LOG_FILE:-$HOME/repo-auto-pull.log}"
PRINT_SCRIPT="$REPO_DIR/printing/daily-paper/print_daily_paper.sh"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG_FILE"; }

exec 9>"$REPO_DIR/.git/auto-pull.lock"
flock -n 9 || exit 0

cd "$REPO_DIR" || { log "ERROR: cannot cd to $REPO_DIR"; exit 1; }

before="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if out="$(git pull --ff-only 2>&1)"; then
  after="$(git rev-parse --short HEAD)"
  if [ "$before" = "$after" ]; then
    log "up to date at $after"
  else
    log "pulled $before -> $after"
  fi
else
  log "ERROR: git pull --ff-only failed: $out"
  exit 1
fi

# A merged change should never leave a broken print script behind.
if [ -f "$PRINT_SCRIPT" ] && ! bash -n "$PRINT_SCRIPT" 2>/dev/null; then
  log "WARNING: $PRINT_SCRIPT fails bash -n after pull"
fi

# Self-update: if the repo carries a newer copy of this script,
# install it (via temp file + rename, safe while running).
repo_copy="$REPO_DIR/printing/daily-paper/repo-auto-pull.sh"
if [ -f "$repo_copy" ] && ! cmp -s "$repo_copy" "$0"; then
  tmp="$(mktemp)"
  cp "$repo_copy" "$tmp" && chmod +x "$tmp" && mv "$tmp" "$0"
  log "self-updated from repo copy"
fi
