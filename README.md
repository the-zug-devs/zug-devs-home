# Zug Devs Home

Smart-home infrastructure as code for The Zug Devs — the patterns and
scripts that keep a house running, managed with the same discipline as
any other production system: versioned, reviewed, and reproducible.

Starting small, with printing:

- [`printing/`](printing/) — a Raspberry Pi that polls cloud storage
  for The Daily Martin (a personal two-page PDF morning newspaper)
  and prints it exactly once, unattended, every morning.

More of the house (Home Assistant, network design, ops runbooks) may
land here over time.

## Privacy note

This repo is public, so it holds **patterns, not topology**. Scripts
read every site-specific value — folder names, printer queues, topics,
addresses — from environment variables or local config that is never
committed. Example values in docs are invented. See
[`AGENTS.md`](AGENTS.md) for the hard rule.

## License

MIT — see [`LICENSE`](LICENSE).
