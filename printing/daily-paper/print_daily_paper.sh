#!/usr/bin/env bash
# Daily paper printer: poll cloud storage for today's edition and
# print it exactly once per unique file version.
#
# Design notes:
# - Pull, don't push: the Pi polls on a systemd timer, so no inbound
#   trigger, webhook, or open port is needed. If the edition is not
#   uploaded yet, exit silently; the next poll tries again.
# - Exact-filename match: only "<prefix>-YYYY-MM-DD.pdf" prints.
#   Variants with an extra suffix (e.g. "-vacation") never match,
#   so away-from-home editions archive without printing.
# - Dedupe by content hash: a revised edition (changed hash)
#   reprints; the same file never prints twice. `--force` reprints
#   on demand.
# - Sanity before paper: page count is checked (when pdfinfo is
#   available) so a malformed upload never wastes a sheet.
# - Truthful completion: CUPS queue acceptance is not printing.
#   The job is polled until it leaves the queue before success is
#   recorded in the state file.
#
# Configuration is entirely via environment (see .env.example):
#   DRIVE_FOLDER    folder on the rclone remote holding editions
#   FILE_PREFIX     edition filename prefix, e.g. "daily-paper"
#   PRINTER_QUEUE   CUPS queue name
#   EXPECTED_PAGES  page count required to print (default 2)
#   RCLONE_REMOTE   rclone remote name incl. colon; default: first
#                   configured remote
#   STATE_FILE      dedupe state path
#   LOG_FILE        log path
set -uo pipefail

DRIVE_FOLDER="${DRIVE_FOLDER:-Daily Paper}"
FILE_PREFIX="${FILE_PREFIX:-daily-paper}"
PRINTER_QUEUE="${PRINTER_QUEUE:-paper-printer}"
EXPECTED_PAGES="${EXPECTED_PAGES:-2}"
STATE_FILE="${STATE_FILE:-$HOME/.daily-paper-printed}"
LOG_FILE="${LOG_FILE:-$HOME/daily-paper-print.log}"

TODAY="$(date +%F)"
FILE="${FILE_PREFIX}-${TODAY}.pdf"

# Serialize: overlapping timer polls must never double-print.
exec 9>"${STATE_FILE}.lock"
flock -n 9 || exit 0

log() { echo "$(date '+%F %T') $*" >> "$LOG_FILE"; }

REMOTE="${RCLONE_REMOTE:-}"
if [ -z "$REMOTE" ]; then
  REMOTE="$(rclone listremotes 2>/dev/null | head -n 1)"
fi
if [ -z "$REMOTE" ]; then
  log "ERROR: no rclone remote configured"
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Download today's edition; silent exit if not uploaded yet.
ok=0
for _ in 1 2 3; do
  if rclone copyto "${REMOTE}${DRIVE_FOLDER}/${FILE}" "$TMP/$FILE" \
       2>>"$LOG_FILE"; then
    ok=1
    break
  fi
  sleep 10
done
[ "$ok" = 1 ] || exit 0

HASH="$(sha256sum "$TMP/$FILE" | cut -d' ' -f1)"
if [ "${1:-}" != "--force" ] \
   && grep -qx "$FILE $HASH" "$STATE_FILE" 2>/dev/null; then
  exit 0
fi

# Sanity: expected page count, or do not print (retry next poll).
if command -v pdfinfo >/dev/null 2>&1; then
  PAGES="$(pdfinfo "$TMP/$FILE" 2>/dev/null | awk '/^Pages:/{print $2}')"
  if [ "$PAGES" != "$EXPECTED_PAGES" ]; then
    log "ERROR: $FILE has ${PAGES:-unknown} pages, expected $EXPECTED_PAGES; not printing"
    exit 1
  fi
fi

# Print, retrying up to 3 times; poll CUPS until the job completes.
# Monochrome, Letter, duplex long-edge; adjust options to your queue.
# Herestring, not a pipe: grep -q in a pipefail pipeline races
# (SC2337) and can report "not queued" for a job still printing.
job_queued() {
  grep -q "^$1 " <<< "$(lpstat -o "$PRINTER_QUEUE" 2>/dev/null)"
}

# Never submit a second copy of an edition that is already queued.
# A printer stuck on a prompt (wrong paper size, out of paper,
# paused) leaves the job in the queue for minutes; the old code
# treated "still queued after 180s" as a failed submission and
# sent another copy, then the next timer poll sent another, and
# so on — a dozen duplicate copies of one edition.
printer_ready() {
  local status
  status="$(lpstat -p "$PRINTER_QUEUE" 2>/dev/null)"
  case "$status" in
    *disabled*|*Paused*|*paused*)
      log "ERROR: printer $PRINTER_QUEUE is not ready ($status); not submitting"
      return 1
      ;;
  esac
  if lpstat -o "$PRINTER_QUEUE" 2>/dev/null | grep -q .; then
    log "ERROR: a job is already queued on $PRINTER_QUEUE; not submitting another copy"
    return 1
  fi
  return 0
}

# Exactly one submission per run. If lp itself fails (no job id),
# retrying is safe — nothing was queued — so only that case retries.
# If the submitted job is still queued after 180s, do NOT resubmit:
# the job is still there and will print when the printer is fixed;
# the next poll's printer_ready check will see it and skip.
printed=0
job=""
for attempt in 1 2 3; do
  if ! printer_ready; then
    exit 1
  fi
  JOB="$(lp -d "$PRINTER_QUEUE" -o ColorModel=Gray -o PageSize=Letter \
        -o Duplex=DuplexNoTumble "$TMP/$FILE" 2>>"$LOG_FILE" \
        | awk '{print $4}')"
  if [ -n "$JOB" ]; then
    job="$JOB"
    break
  fi
  log "WARN: lp failed (attempt $attempt)"
  sleep 20
done
[ -n "$job" ] || exit 1

waited=0
while job_queued "$job"; do
  sleep 5
  waited=$((waited + 5))
  [ "$waited" -ge 180 ] && break
done
if ! job_queued "$job"; then
  printed=1
else
  log "WARN: job $job still queued after 180s; leaving it queued, not resubmitting"
fi

if [ "$printed" = 1 ]; then
  grep -v "^$FILE " "$STATE_FILE" 2>/dev/null > "$STATE_FILE.tmp" || true
  echo "$FILE $HASH" >> "$STATE_FILE.tmp"
  mv "$STATE_FILE.tmp" "$STATE_FILE"
  log "Printed $FILE ($HASH)"
else
  log "ERROR: failed to print $FILE; will retry next poll"
  exit 1
fi
