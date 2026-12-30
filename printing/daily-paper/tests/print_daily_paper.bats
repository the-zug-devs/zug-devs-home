#!/usr/bin/env bats
# Black-box tests for print_daily_paper.sh.
#
# Every external dependency (rclone, lp, lpstat, pdfinfo, date,
# sleep) is a PATH stub in a temp dir, so the suite needs no
# printer, no cloud remote, and no waiting. Stub behaviour is
# driven by marker files in $STUB_DIR:
#   no_edition        rclone copyto fails (not uploaded yet)
#   edition.pdf       bytes rclone copyto delivers
#   pages             page count pdfinfo reports (default 2)
#   lp_fail           lp exits nonzero with no job id
#   job_stuck         lpstat always shows the job queued once submitted
#   printer_disabled  lpstat -p reports the printer disabled/paused
#   queue_busy        lpstat -o shows a job queued before this run
#   lpstat_remaining  lpstat shows the job this many times, then
#                     the queue drains
# All values here are invented; the fixed date is fictional.

setup() {
  SCRIPT_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$SCRIPT_DIR/print_daily_paper.sh"
  TIMER="$SCRIPT_DIR/daily-paper-print.timer"

  TEST_TMP="$(mktemp -d)"
  STUB_BIN="$TEST_TMP/bin"
  STUB_DIR="$TEST_TMP/stub"
  mkdir -p "$STUB_BIN" "$STUB_DIR"
  : > "$STUB_DIR/calls.log"
  printf 'fake pdf edition v1\n' > "$STUB_DIR/edition.pdf"

  cat > "$STUB_BIN/rclone" <<'EOF'
#!/usr/bin/env bash
echo "rclone $*" >> "$STUB_DIR/calls.log"
case "$1" in
  listremotes) echo "remote:" ;;
  copyto)
    [ -f "$STUB_DIR/no_edition" ] && exit 1
    cp "$STUB_DIR/edition.pdf" "$3"
    ;;
esac
EOF

  cat > "$STUB_BIN/lp" <<'EOF'
#!/usr/bin/env bash
echo "lp $*" >> "$STUB_DIR/calls.log"
touch "$STUB_DIR/lp_submitted"
if [ -f "$STUB_DIR/lp_fail" ]; then
  echo "lp: printer unreachable" >&2
  exit 1
fi
echo "request id is paper-printer-42 (1 file(s))"
EOF

  cat > "$STUB_BIN/lpstat" <<'EOF'
#!/usr/bin/env bash
if [ -f "$STATE_FILE" ]; then state=present; else state=absent; fi
echo "lpstat $* state=$state" >> "$STUB_DIR/calls.log"
if [ "$1" = "-p" ]; then
  if [ -f "$STUB_DIR/printer_disabled" ]; then
    echo "printer paper-printer disabled since Thu Jan 15 07:00:00 2026 - Paused"
  else
    echo "printer paper-printer is idle. enabled since Thu Jan 15 07:00:00 2026"
  fi
  exit 0
fi
# A job queued before this run (e.g. stuck from an earlier poll).
if [ -f "$STUB_DIR/queue_busy" ]; then
  echo "paper-printer-42 user 1024 Thu Jan 15 07:00:00 2026"
  exit 0
fi
# The job this run submitted, while it is still queued.
if [ -f "$STUB_DIR/job_stuck" ] && [ -f "$STUB_DIR/lp_submitted" ]; then
  echo "paper-printer-42 user 1024 Thu Jan 15 07:00:00 2026"
  exit 0
fi
remaining=0
[ -f "$STUB_DIR/lpstat_remaining" ] && remaining="$(cat "$STUB_DIR/lpstat_remaining")"
if [ "$remaining" -gt 0 ] && [ -f "$STUB_DIR/lp_submitted" ]; then
  echo $((remaining - 1)) > "$STUB_DIR/lpstat_remaining"
  echo "paper-printer-42 user 1024 Thu Jan 15 07:00:00 2026"
fi
EOF

  cat > "$STUB_BIN/pdfinfo" <<'EOF'
#!/usr/bin/env bash
pages=2
[ -f "$STUB_DIR/pages" ] && pages="$(cat "$STUB_DIR/pages")"
echo "Pages:           $pages"
EOF

  cat > "$STUB_BIN/date" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "+%F" ]; then
  echo "2026-01-15"
else
  echo "2026-01-15 07:00:00"
fi
EOF

  cat > "$STUB_BIN/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  chmod +x "$STUB_BIN"/*

  export STUB_DIR
  export DRIVE_FOLDER="Daily Paper"
  export FILE_PREFIX="daily-paper"
  export PRINTER_QUEUE="paper-printer"
  export EXPECTED_PAGES=2
  export RCLONE_REMOTE="remote:"
  export STATE_FILE="$TEST_TMP/printed.state"
  export LOG_FILE="$TEST_TMP/print.log"
  export PATH="$STUB_BIN:$PATH"

  EDITION="daily-paper-2026-01-15.pdf"
  EDITION_HASH="$(sha256sum "$STUB_DIR/edition.pdf" | cut -d' ' -f1)"
}

teardown() {
  rm -rf "$TEST_TMP"
}

lp_calls() {
  grep -c '^lp ' "$STUB_DIR/calls.log" || true
}

@test "edition not uploaded yet: silent exit 0, no lp call" {
  touch "$STUB_DIR/no_edition"
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(lp_calls)" -eq 0 ]
  [ ! -f "$STATE_FILE" ]
}

@test "same file and hash in state: skipped, no lp call" {
  echo "$EDITION $EDITION_HASH" > "$STATE_FILE"
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(lp_calls)" -eq 0 ]
}

@test "--force reprints despite matching state" {
  echo "$EDITION $EDITION_HASH" > "$STATE_FILE"
  run bash "$SCRIPT" --force
  [ "$status" -eq 0 ]
  [ "$(lp_calls)" -eq 1 ]
}

@test "changed hash (revised edition) reprints and updates state" {
  echo "$EDITION 0000000000000000000000000000000000000000000000000000000000000000" > "$STATE_FILE"
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(lp_calls)" -eq 1 ]
  grep -qx "$EDITION $EDITION_HASH" "$STATE_FILE"
}

@test "wrong page count: exit 1, no lp call, state untouched" {
  echo 5 > "$STUB_DIR/pages"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$(lp_calls)" -eq 0 ]
  [ ! -f "$STATE_FILE" ]
}

@test "lp failure: retries 3 times, exit 1, state not updated" {
  touch "$STUB_DIR/lp_fail"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$(lp_calls)" -eq 3 ]
  [ ! -f "$STATE_FILE" ]
}

@test "job stuck in queue: exactly one submission, exit 1, state not updated" {
  touch "$STUB_DIR/job_stuck"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$(lp_calls)" -eq 1 ]
  [ ! -f "$STATE_FILE" ]
}

@test "printer disabled/paused: no lp call, exit 1, state not updated" {
  touch "$STUB_DIR/printer_disabled"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$(lp_calls)" -eq 0 ]
  [ ! -f "$STATE_FILE" ]
}

@test "job already queued before this run: no lp call, exit 1, state not updated" {
  touch "$STUB_DIR/queue_busy"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$(lp_calls)" -eq 0 ]
  [ ! -f "$STATE_FILE" ]
}

@test "success: state written only after job leaves the queue" {
  echo 2 > "$STUB_DIR/lpstat_remaining"
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(lp_calls)" -eq 1 ]
  # Every queue poll saw no state file yet: success was recorded
  # after completion, not at queue acceptance.
  ! grep -q 'lpstat state=present' "$STUB_DIR/calls.log"
  grep -qx "$EDITION $EDITION_HASH" "$STATE_FILE"
}

@test "every OnCalendar line in the timer parses" {
  command -v systemd-analyze >/dev/null || skip "systemd-analyze not available"
  count=0
  while IFS= read -r expr; do
    count=$((count + 1))
    run systemd-analyze calendar "$expr"
    [ "$status" -eq 0 ]
  done < <(sed -n 's/^OnCalendar=//p' "$TIMER")
  [ "$count" -gt 0 ]
}

@test "script is syntactically valid and shellcheck-clean" {
  run bash -n "$SCRIPT"
  [ "$status" -eq 0 ]
  command -v shellcheck >/dev/null || skip "shellcheck not available"
  run shellcheck "$SCRIPT"
  [ "$status" -eq 0 ]
}
