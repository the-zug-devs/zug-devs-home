# AGENTS.md — Zug Devs Home

## ⛔ HARD RULE — PUBLIC REPO: NOTHING PERSONAL IN SOURCE

**Source code contains NOTHING personal. Ever.**
One named exception, granted by the owner Dec 26, 2026: the name
**"The Daily Martin"** (the personal morning newspaper this repo's
printing pipeline serves) may appear in docs. That exception covers
the name only — all other personal-info prohibitions stand in full.
Real names, values, targets, cadences, dates, and household details
live **outside this repo** — in local config, environment variables,
or private systems — never in scripts, docs, examples, or tests.
Sample/example values are **invented only**, describing nobody and
no real house. Before every push, grep the tree for personal terms
(family names, real values, habit specifics, real dates) and confirm
zero hits.

Why: in Dec 2026 personal definitions were seeded in code in a
sibling public repo and had to be scrubbed, with that repo deleted
and recreated twice to purge history. This repo starts clean and
stays clean. When in doubt, stop and ask the repo owner before
committing.

## Home-specific prohibitions

This repo describes a real house, so additionally never commit:

- No real IP addresses, hostnames, MAC addresses, SSIDs, or network
  topology. Documentation uses invented example ranges only
  (e.g. TEST-NET `192.0.2.0/24`, clearly-labeled invented subnets).
- No camera names, placement, or counts that map the house.
- No notification topics, webhook URLs, tokens, credentials, device
  identifiers, or connection strings — environment variables and
  secret stores only; `.env.example` files carry names, never values.
- No home addresses or home geography.
- No printer/device account details of any kind.
- Config is via env vars with safe generic defaults; a fresh clone
  must reveal nothing about the house it runs in.

## Conventions

- Shell scripts: `set -uo pipefail`, flock-serialized where they
  touch shared state, idempotent, safe to run on a timer.
- systemd units: validate every `OnCalendar=` line with
  `systemd-analyze calendar '<expr>'` and confirm the expected next
  run in `systemctl --user list-timers` before calling setup done —
  an invalid timer line is silently dropped by systemd and looks
  exactly like success until the morning it matters.
- Log wording must be truthful: "queued" when CUPS accepts a job,
  "printed" only after completion is confirmed.
