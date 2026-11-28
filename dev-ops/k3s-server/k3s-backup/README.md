# k3s-backup

Verifiable nightly backup of the **databases**, the **k3s credentials** and the **Caddyfile** to the second SSD (`/mnt/storage`). Design and rationale: `../backup-to-mnt-storage-design.md`.

## What is backed up

| Path in snapshot | Contents | Method |
|---|---|---|
| `db/postgres/` | every non-template DB on `infra/pgvector` (`<db>.dump`, custom format) + `globals.sql.gz` (roles) | `pg_dump -Fc` / `pg_dumpall --globals-only` |
| `db/mysql/` | every non-system DB on `infra/mysql` (`<db>.sql.gz`) + `users.sql.gz` (app users and grants) | `mysqldump --single-transaction --routines --triggers --events` |
| `db/mongo/` | every non-system DB on `infra/mongo` (`<db>.archive.gz`) | `mongodump --gzip --archive` |
| `db/counts.json` | row count of every table and collection, taken right after the dump | used by the restore test |
| `k3s/server/` | `token`, `node-token`, `agent-token`, `tls/` (all CAs, keys, ServiceAccount key), `cred/`, `db/state.db` | file copy (sha256-checked against its source); `state.db` via the SQLite online backup API |
| `k3s/etc/` | `/etc/rancher/k3s/{config,k3s,registries}.yaml`, `/etc/rancher/node/password`, `/etc/k3s-resolv.conf` | file copy |
| `k3s/secrets/<ns>/<name>.json` | every Kubernetes Secret, applyable with `kubectl apply -f` | `kubectl get secret -o json`, server-managed fields stripped |
| `k3s/secrets-digests.json` | sha256 of every Secret's data + its `resourceVersion` | used by V5 |
| `caddy/Caddyfile` | `/etc/caddy/Caddyfile` | file copy |
| `MANIFEST.json`, `SHA256SUMS`, `verify.json`, `RESTORE.md` | inventory, checksums, check results, restore commands | |

Databases are discovered live on every run, so a new database is picked up automatically. If something exists live but isn't in the snapshot, the run fails.

**Permissions:** snapshots are `root:adm`, so your user can read but not delete them. `k3s/` is `root:root 0700` / `0600`, because credentials are stored **unencrypted** (by decision, the server is at home). **Never copy `/mnt/storage/k3s-backup` off this machine without encrypting it.**

## Commands

```bash
sudo k3s-backup run                       # what the nightly timer runs
sudo k3s-backup verify                    # V1–V3 on the newest snapshot (+ live coverage check)
sudo k3s-backup verify --snapshot <ID>    # … on one snapshot
sudo k3s-backup verify --all --deep       # what the weekly timer runs: V1–V3 on all, V4+V5 on the newest
sudo k3s-backup selftest                  # V0: prove that the checks catch corruption
k3s-backup status [--json]                # freshness verdict, no sudo needed; exit 0 PASS / 2 WARN / 1 FAIL
```

`k3s-backup-verify …` is the same as `k3s-backup verify …`.

## Verification levels

| Level | When | Proves | Fails when |
|---|---|---|---|
| **V1 Completeness** | every run + verify | every live DB, Secret and k3s file has a non-empty artifact | anything missing or empty, or something exists live that isn't backed up |
| **V2 Integrity** | every run (read back from disk, page cache dropped) + weekly on all snapshots | the bytes on the SSD are what was written | any sha256 mismatch, missing file or unlisted file |
| **V3 Format** | every run + weekly | each artifact is usable: `pg_restore` reads every PG dump end to end; MySQL dumps decompress and end with `-- Dump completed`; Mongo archives decompress and have the archive header; every Secret parses with valid base64; `state.db` passes `PRAGMA integrity_check` and holds every exported Secret; certs parse and match their keys; `caddy adapt` accepts the Caddyfile | any tool error or mismatch |
| **V4 Restore test** | weekly (`--deep`) | the dumps really restore: throwaway pods in namespace `backup-verify` (same images, no network, emptyDir) restore every DB; table/collection sets and row counts are compared with `db/counts.json` | restore error, missing table/collection, row drift > max(10, 1 %) |
| **V5 Credentials match live** | weekly (`--deep`) | the backed-up credentials are the ones in use: Secret digests vs the live cluster, token/CA/SA key vs the live files | a value differs without the Secret having changed, or a CA/token/SA key differs |
| **V0 Self-test** | after install and after code changes | the checks themselves work: corrupted copies (flipped byte, truncated PG/Mongo dump, cut MySQL dump, dropped dump/Secret, altered Secret value, truncated `state.db`, tampered CA cert) must each FAIL, and an untouched copy must pass | any corruption goes unnoticed |

Evidence:

- `snapshots/<ID>/verify.json`: the checks from the run
- `status/verify-<ID>.json`: the latest verify of that snapshot
- `status/latest.json`: last run, last verify, last deep verify, last selftest, disk use
- `status/history.jsonl`: one line per event

A run that fails V1–V3 is kept as `snapshots/.failed-<ID>` and **nothing is pruned**. The systemd unit then fails, which shows up in `systemctl --failed` and in the daily check.

## Schedule and retention

- `k3s-backup.timer`: daily 02:00 (± 5 min), `Persistent=true`
- `k3s-backup-verify.timer`: Sundays 03:30
- Retention: 14 daily + newest per ISO week for 8 weeks + newest per month for 6 months. Each snapshot is a full copy, about 55 MB plus `state.db`.

## Install / uninstall

```bash
cd ~/dev-ops/k3s-deployment/backup
sudo ./install.sh                 # installs root-owned copies to /usr/local/sbin, /etc/k3s-backup, /etc/systemd/system
sudo ./install.sh --uninstall     # removes tool and timers, keeps backups and config
```

Root only ever runs the installed copy in `/usr/local/sbin`, never this directory. After editing the source, run `sudo ./install.sh` again.

## Trying it without root

```bash
./k3s-backup --test --root ~/k3s-backup-test --config /nonexistent run       # skips root-only k3s files
./k3s-backup --test --root ~/k3s-backup-test --config /nonexistent selftest
./k3s-backup --test --root ~/k3s-backup-test --config /nonexistent verify --deep
rm -rf ~/k3s-backup-test                                                     # contains plaintext Secrets
```

## Restore

Every snapshot contains `RESTORE.md` with the exact commands: one PG/MySQL/Mongo database, one Secret, the Caddyfile, or the whole k3s server (same k3s version → `token` + `tls` + `cred` + `state.db` → start k3s).
