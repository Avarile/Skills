# K3s-server — Verifiable Backup to `/mnt/storage` · Design

- **Status:** v3, 2026-11-28. **Implemented and tested unprivileged; waiting for you to install it with sudo.**
- **Code:** `k3s-backup/` next to this file (mirrored on the server in `~/dev-ops/k3s-deployment/backup/`). Commands, layout and verification levels are in `k3s-backup/README.md`.
- **Decisions (11-28):**
  - scope = **databases + k3s credentials + Caddyfile only**
  - **no encryption** (the server is at home)
  - **root systemd timers**, installed by you
- **Context:** `2026-11-28-daily-check.md` (only 2 days of DB dumps left, nothing off-site).

## 1. Scope (measured 11-27 23:20–00:20 EST)

| Item | Source | Size | Notes |
|---|---|---|---|
| PostgreSQL | `infra/pgvector` (pg17), all 10 non-template DBs + roles | ~51 MB | 9 app DBs + `postgres`; ~118 k rows counted |
| MySQL | `infra/mysql` (8.4), `app_db`, `ghost`, `gitea` + app users/grants | ~0.4 MB | password hashes exported as hex |
| MongoDB | `infra/mongo` (8.0), `LibreChat`, `cybernetics_agents` | ~0.2 MB | databases listed live (so was the old script; the "hardcoded" note in v1 of this design was wrong) |
| k3s server | `token`, `node-token`, `agent-token`, `tls/`, `cred/`, `db/state.db` | < 1 MB + state.db | **state.db size unknown until the first root run** (can't read it without sudo) |
| k3s config | `/etc/rancher/k3s/{config,k3s,registries}.yaml`, `/etc/rancher/node/password`, `/etc/k3s-resolv.conf` | < 0.1 MB | |
| K8s Secrets | all 23 (incl. Helm release secrets) | ~0.5 MB | one applyable JSON per Secret |
| Caddyfile | `/etc/caddy/Caddyfile` | 6 KB | `.bak` copies not included |
| **Per snapshot** | | **~55 MB + state.db** | × up to 28 snapshots ≈ 1.5–5 GB of 222 GB |

**Not included (by decision):** app files (Gitea repos and registry, MinIO, Ghost content, Vaultwarden, Nebula, LibreChat), the rest of `/etc`, the `~/dev-ops` repo, Tailscale and Caddy state. **Note:** Vaultwarden (0.3 MB SQLite) and Nebula's `nebula.db` (85 MB) are databases too, but they aren't covered. Each is a small change if you want them later.

## 2. How it works

- **Nightly 02:00** (`k3s-backup.timer`, after the 01:00 `~/db-backups` cron, which stays unchanged):
  1. live inventory
  2. independent dumps + per-table row counts
  3. k3s files (sha256-checked against the source) and `state.db` (SQLite online backup)
  4. Secrets, Caddyfile
  5. fsync → SHA256SUMS → **V1–V3 read back from disk**
  6. promote (atomic rename) → prune (GFS 14 daily / 8 weekly / 6 monthly)
- **Failure handling:** a failed snapshot becomes `.failed-<ID>` and nothing is pruned.
- **Weekly, Sun 03:30** (`k3s-backup-verify.timer`): V1–V3 on every retained snapshot, plus **V4 restore test** and **V5 live credential match** on the newest.
- **Guards:**
  - refuses to run unless `/mnt/storage` is a separate mounted device with ≥ 20 % free
  - root only runs the installed copy (`/usr/local/sbin`), never code in your home directory
  - `k3s/` is `root:root 0700`; the other files are `root:adm` (you can read them, not delete them)
- **Evidence:** `snapshots/<ID>/verify.json`, `status/latest.json`, `status/verify-<ID>.json`, `status/history.jsonl`. `k3s-backup status` (no sudo) gives a PASS/WARN/FAIL freshness verdict for the daily check:
  - FAIL if the newest good snapshot is older than 26 h or the last run failed
  - WARN if there's been no deep verify for 8 days

## 3. Verification levels

| Level | What it proves |
|---|---|
| V1 Completeness | every live DB, Secret and k3s file is in the snapshot; anything new live and not covered = FAIL |
| V2 Integrity | sha256 of every file, read back from the SSD with the page cache dropped |
| V3 Format | `pg_restore` reads each PG dump end to end + TOC table count matches; MySQL gzip + `-- Dump completed` trailer; Mongo gzip + archive magic; Secrets parse + base64; `state.db` integrity_check + contains every exported Secret; certs parse and match their keys; `caddy adapt` accepts the Caddyfile |
| V4 Restore | every DB restored into throwaway pods (same images, `backup-verify` namespace, default-deny NetworkPolicy, emptyDir); table sets exact, row counts within max(10, 1 %) |
| V5 Live match | Secret digests vs the live cluster (rotations reported as WARN); token/CA/SA key must equal the live files |
| V0 Self-test | corrupted copies must FAIL the targeted check; an untouched copy must pass |

## 4. Test results (unprivileged `--test` mode, 11-28 00:11–00:20 EST)

| Test | Result |
|---|---|
| `run` | **PASS** in 18 s, 53 MB: 10 PG + 3 MySQL + 2 Mongo dumps, 23 Secrets, 2 k3s config files, Caddyfile. V1 48 / V2 48 / V3 45 checks, 0 problems |
| `selftest` | **8/8 cases caught.** Control passes; flipped byte → V2; truncated PG dump → V3; dropped PG dump → V1; cut MySQL dump → V3; truncated Mongo archive → V3; dropped Secret → V1; altered Secret value → V5 |
| `verify --deep` | **PASS** in 79 s. V4: all 15 DBs restored and every table and collection matched its row count; V5: 27 checks OK |
| Negative V4 | tampered `counts.json` (+1000 rows on `plane.issue_activities`, plus a fake Mongo collection) → **V4 FAIL** on both, as expected |
| Cleanup | `backup-verify` namespace removed; test folder deleted (it held plaintext Secrets) |

**Not yet tested (needs root):**

- copying `token`/`tls`/`cred`/`state.db` and the root-only config files
- the `state.db` checks (integrity_check, Secret names in the `kine` table)
- the CA-tamper and `state.db` self-test cases
- running under systemd

All of these are exercised by the first run, `selftest` and `verify --deep` after install.

## 5. Your steps

```bash
cd ~/dev-ops/k3s-deployment/backup
sudo ./install.sh                                   # tool, config, units, /mnt/storage/k3s-backup, timers enabled
sudo systemctl start k3s-backup.service             # first run (~1 min), same environment as the nightly timer
journalctl -u k3s-backup -n 40 --no-pager
sudo k3s-backup selftest                            # expect 10/10 cases (adds state.db + CA cases as root)
sudo k3s-backup verify --deep                       # restore test + live credential match
k3s-backup status                                   # PASS
```

## 6. What it doesn't cover

It's the same box, the same PSU and the same house, so fire, theft, power surges and ransomware with root are not covered. Off-site (H2) is still open. If this directory is ever copied off the server, **encrypt it first**: it contains every credential in plaintext.
