# Printing

Unattended printing from a Raspberry Pi: The Daily Martin — a
personal two-page PDF morning newspaper, generated elsewhere and
uploaded to cloud storage — prints itself every morning, exactly
once.

## How it works

```
generator ──upload──▶ cloud folder ──poll (rclone)──▶ Pi ──lp/CUPS──▶ printer
                         daily-paper-YYYY-MM-DD.pdf
```

Pull, not push. The Pi polls on a systemd timer (every 5 minutes
through the morning, every 30 otherwise), downloads today's edition
if it exists, and prints it. No inbound trigger, no webhook, no open
port, nothing to secure beyond the Pi's own cloud credentials.

Safety properties, all in
[`daily-paper/print_daily_paper.sh`](daily-paper/print_daily_paper.sh):

- **Exact-filename match.** Only `daily-paper-YYYY-MM-DD.pdf`
  prints. A suffixed variant (e.g. `-vacation`) archives without
  ever matching, so away editions don't print to an empty house.
- **Dedupe by content hash.** The same file never prints twice; a
  revised edition (new hash) reprints. `--force` reprints manually.
- **Page-count sanity check** before paper is spent.
- **Completion polling.** `lp` succeeding means CUPS *accepted* the
  job, not that ink hit paper. The script polls the queue until the
  job leaves it before recording success; failures retry on the
  next poll.
- **flock serialization** so overlapping polls can't double-print.
- **1:1 printing.** No fit-to-page scaling — if content clips, fix
  the document's layout (column widths summing past 100% is a
  classic cause), don't shrink the page.

## Setup

1. Install dependencies: `rclone` (configured with your cloud
   remote), CUPS with your printer queue, `poppler-utils` for
   `pdfinfo` (optional but recommended).
2. Clone this repo on the machine, e.g. to `~/zug-devs-home`. The
   print service runs the script straight from the checkout, so
   updating the machine is just updating the clone (see
   "Keeping the machine current" below).
3. Create `printing/daily-paper/.env` in the checkout from
   [`daily-paper/.env.example`](daily-paper/.env.example) with your
   real folder, filename prefix, and queue name. `.env` is
   gitignored; it is local-only and never committed. Quote values
   that contain spaces.
4. Install the units:
   `cp daily-paper/daily-paper-print.{service,timer} ~/.config/systemd/user/`
   (rename the unit files if you like; keep service and timer names
   in step).
5. **Validate the timer before enabling it** (see below).
6. Enable: `systemctl --user enable --now daily-paper-print.timer`
7. Confirm the next run is what you expect:
   `systemctl --user list-timers daily-paper-print.timer`
8. Fire the service once by hand and watch it behave:
   `systemctl --user start daily-paper-print.service`, then check
   `systemctl --user status daily-paper-print.service`. With no new
   edition waiting it should exit 0 and print nothing.

## Keeping the machine current

Merged fixes should reach the machine without anyone SSHing in.
[`daily-paper/repo-auto-pull.sh`](daily-paper/repo-auto-pull.sh)
runs hourly from `repo-auto-pull.timer` and fast-forwards the
checkout (`git pull --ff-only` — never a merge, never a clobber; if
the tree cannot fast-forward it logs and leaves everything alone).
Because the print service executes the script from the checkout, a
merged fix is live on the next poll. The pull script also
syntax-checks the print script after each pull and self-updates
from the repo copy when it changes.

The pull script itself lives **outside** the checkout
(`~/.local/bin/repo-auto-pull.sh`) so a pull can never conflict
with the file doing the pulling; the repo copy is the tracked
template the installed one self-updates from. Install:

```sh
mkdir -p ~/.local/bin
cp daily-paper/repo-auto-pull.sh ~/.local/bin/
chmod +x ~/.local/bin/repo-auto-pull.sh
cp daily-paper/repo-auto-pull.{service,timer} ~/.config/systemd/user/
systemd-analyze calendar hourly   # validate before enabling
systemctl --user daemon-reload
systemctl --user enable --now repo-auto-pull.timer
systemctl --user start repo-auto-pull.service   # test once
cat ~/repo-auto-pull.log
systemctl --user list-timers repo-auto-pull.timer
```

Every run appends one line to `~/repo-auto-pull.log` — "up to date
at \<sha\>", "pulled \<old\> -> \<new\>", or an ERROR with the git
output. A machine that has quietly stopped updating shows up there
first.

## The systemd timer lesson

An invalid `OnCalendar=` line is **silently dropped** by systemd.
The unit loads, the timer runs on its remaining lines, and
everything looks like success — until the morning the paper
doesn't print. This bit in production: a range expression spanning
hours and minutes was invalid, leaving only the 30-minute cadence,
and the morning edition was missed.

Rules that prevent a repeat:

- Validate every expression:
  `systemd-analyze calendar '*-*-* 06:50,55:00'`
  and check the printed next-elapse times are the ones you intend.
  Note `06:50,55:00` means 06:50 *and* 06:55 — the comma list
  applies to the minute field.
- After enabling, `systemctl --user list-timers` must show the
  expected next run. Syntax-valid is not the same as scheduled.
- Test the full path once end-to-end (upload a test edition,
  watch it print, confirm a second poll does *not* reprint)
  before trusting it unattended.

## Tests

The print script has a black-box [bats](https://github.com/bats-core/bats-core)
suite in [`daily-paper/tests/`](daily-paper/tests/). Every external
dependency (`rclone`, `lp`, `lpstat`, `pdfinfo`, `date`, `sleep`) is
a PATH stub, so it needs no printer, no cloud remote, and no
waiting. It locks down the silent-failure logic: not-uploaded exits
quietly, hash dedupe skips, `--force` and revised editions reprint,
wrong page count refuses, print failure or a stuck queue never marks
the edition printed, state is written only after the job leaves the
queue, and every timer `OnCalendar=` line parses.

```sh
sudo apt install bats shellcheck   # Debian/Ubuntu
bats printing/daily-paper/tests/
```

## Printer maintenance pattern

Weak black output with plentiful ink usually means a partly
clogged black nozzle, not an empty cartridge. Order of operations:
nozzle check pattern first, then the printer's standard cleaning,
then deep cleaning only if gaps persist. Check before you clean —
cleaning cycles spend ink.
