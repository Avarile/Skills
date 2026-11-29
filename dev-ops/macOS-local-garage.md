# MacBook Pro — Local Garage (S3-compatible object storage)

- **Set up:** 2026-11-29 on the local MacBook Pro (macOS 13.7.8 Ventura, Darwin 22.6.0, Apple M2 Pro `arm64`, 16 GB)
- **Install method:** `cargo install garage` from crates.io, built with the rustup toolchain (Rust 1.98.1). **Not MacPorts.** §2 explains why.
- **Replaces:** the source-built MinIO from [macOS-local-minio.md](macOS-local-minio.md), removed 2026-11-29 (§8).
- **Scope:** why Garage, how it was installed and configured, the launchd service, verification results, and how to use, operate, upgrade and remove it.
- **Related:** [macOS-local-postgres-redis-pgvector.md](macOS-local-postgres-redis-pgvector.md) (the rest of the local infra).

---

## 1. Summary

| Component | Status on this Mac |
|---|---|
| Garage server **v2.6.0** | **Installed and running.** Starts at login, restarts on crash, single node, listens **only on `127.0.0.1`** |
| Cluster layout | 1 node (`6f2be6ed75e95602`), zone `local`, capacity 10 GB (reduced from 100 GB on 2026-11-29), `replication_factor = 1` |
| Access key | `local-dev` (`GK9f284acb6039592ec64a8c94`) |
| Bucket | `test`. Key `local-dev` has read, write and owner rights on it |

Nothing is outstanding. An end-to-end S3 put/get/list/delete test passed (§5).

---

## 2. Why Garage, and why cargo instead of MacPorts

**Why not MinIO:** the MacPorts `minio` port is frozen at `2022-10-24` on purpose, and upstream MinIO has been largely dormant since early 2026 (details in [macOS-local-minio.md §2](macOS-local-minio.md)). Garage is actively maintained, AGPL-3, written in Rust, and designed for self-hosting.

**Why cargo:** MacPorts has `garage` @2.3.0, but our port index was more than two weeks old and crates.io already had **2.6.0** (released 2026-11-24). rustup and cargo were already installed, so `cargo install` gave the current release directly with no `sudo`.

**What Garage doesn't do, compared with MinIO:** no web console, no object versioning or object lock, no bucket event notifications, and no IAM-style policies (permissions are per key per bucket: read, write, owner). Normal S3 operations work: buckets, get/put/list objects, multipart uploads, presigned URLs, and static website hosting.

---

## 3. Install (as performed)

```sh
cd ~ && ~/.cargo/bin/cargo install garage --version 2.6.0 --locked
# Finished release profile in 3m 02s → Installed ~/.cargo/bin/garage
garage --version
# garage cargo:2.6.0 [features: bundled-libs, k2v, lmdb, metrics, sqlite]
```

- Use rustup's `~/.cargo/bin/cargo` explicitly. MacPorts' `/opt/local/bin/cargo` comes **first** on `PATH`, and both install to `~/.cargo/bin`.
- `--locked` builds with Garage's own `Cargo.lock`, so you get exactly the dependency versions upstream tested.

### Files & paths
| Item | Path / value |
|---|---|
| Binary | `~/.cargo/bin/garage` (53 MB, Mach-O arm64, on `PATH`) |
| Config | `~/.config/garage/garage.toml` (mode `600`, dir `700`). Holds `rpc_secret`, `admin_token` and `metrics_token` |
| Metadata DB | `~/.local/share/garage/meta` (sqlite) |
| Object data | `~/.local/share/garage/data` |
| Metadata snapshots | `~/.local/share/garage/snapshots` (automatic, every 6 h) |
| launchd agent | `~/Library/LaunchAgents/com.avarile.garage.plist` (no secrets in it) |
| Log | `~/Library/Logs/garage.log` |
| CLI config | `~/.zshrc` exports `GARAGE_CONFIG_FILE="$HOME/.config/garage/garage.toml"`, so `garage …` works without `-c` |

### Endpoints (all loopback only)
| Port | Service |
|---|---|
| `127.0.0.1:3900` | **S3 API** |
| `127.0.0.1:3901` | RPC between nodes (also used by the `garage` CLI) |
| `127.0.0.1:3902` | Static website hosting (`<bucket>.web.garage.localhost`) |
| `127.0.0.1:3903` | Admin API (`/health`, `/metrics`, `/v2/*`, using a bearer `admin_token`) |

### Config (`~/.config/garage/garage.toml`, secrets omitted)
```toml
metadata_dir = "/Users/avarilewang/.local/share/garage/meta"
data_dir     = "/Users/avarilewang/.local/share/garage/data"
metadata_snapshots_dir = "/Users/avarilewang/.local/share/garage/snapshots"

# sqlite tolerates unclean shutdowns (laptop sleep/power loss) better than lmdb
db_engine = "sqlite"
metadata_auto_snapshot_interval = "6h"

replication_factor = 1
compression_level  = 1

rpc_bind_addr   = "127.0.0.1:3901"
rpc_public_addr = "127.0.0.1:3901"
rpc_secret      = "<openssl rand -hex 32>"

[s3_api]
s3_region     = "garage"
api_bind_addr = "127.0.0.1:3900"
root_domain   = ".s3.garage.localhost"

[s3_web]
bind_addr   = "127.0.0.1:3902"
root_domain = ".web.garage.localhost"
index       = "index.html"

[admin]
api_bind_addr = "127.0.0.1:3903"
admin_token   = "<openssl rand -base64 32>"
metrics_token = "<openssl rand -base64 32>"
```
The secrets were generated in place when the file was written and have never been printed or committed. Garage refuses to start if the file is readable by other users. Keep it at mode `600`.

**Why sqlite:** Garage's docs warn that LMDB can corrupt on an unclean shutdown. A laptop sleeps, loses power and gets force-rebooted, so we chose sqlite for crash safety. At local-dev volumes the speed difference doesn't matter. The 6-hourly metadata snapshots give a restore point if the DB ever breaks anyway.

### Cluster layout and first key/bucket (one-time)
A new Garage node serves nothing (`/health` returns `503`) until it has been given a storage role:
```sh
garage status                                   # shows the node ID, "NO ROLE ASSIGNED"
garage layout assign -z local -c 10GB 6f2be6ed75e95602   # originally 100GB, re-applied as 10GB (layout v2)
garage layout apply --version 1                 # /health → 200
garage key create local-dev
garage bucket create test
garage bucket allow --read --write --owner test --key local-dev
```
On a single node, `-c 10GB` is a layout weight, **not a hard quota**. Garage keeps writing until the disk is full. To cap a bucket, use `garage bucket set-quotas <bucket> --max-size 10GiB`.

### launchd agent
This is a **per-user LaunchAgent**: it starts at login and runs as your user, with no root. The plist sets:

- `ProgramArguments`: `~/.cargo/bin/garage -c ~/.config/garage/garage.toml server`
- `EnvironmentVariables`: `RUST_LOG=garage=info`, plus `NO_COLOR=1` to keep ANSI colour codes out of the log
- `RunAtLoad` and `KeepAlive` set to true. `ThrottleInterval` of 10 s stops it restarting in a tight loop. `ProcessType` is `Background`
- stdout and stderr go to `~/Library/Logs/garage.log`

---

## 4. Credentials

Garage holds key secrets in its metadata DB, not in a file. Show them when needed:
```sh
garage key info local-dev --show-secret          # Key ID + Secret key
```
Don't paste the secret into a shell command line or a chat/agent transcript, where it ends up in history or in error output (see §7). Read it into a variable instead:
```sh
SEC=$(garage key info local-dev --show-secret | awk -F': *' '/Secret key/{print $2; exit}')
```

---

## 5. Verification (2026-11-29)

| Test | Result |
|---|---|
| `curl http://127.0.0.1:3903/health` | ✅ `200` (it was `503` before the layout was applied, as expected) |
| `launchctl print gui/$UID/com.avarile.garage` | ✅ `state = running` |
| Listeners (`lsof`) | ✅ only `127.0.0.1:3900`, `:3901`, `:3902`, `:3903` |
| `garage status` / `garage stats` | ✅ 1 healthy node, sqlite3 v3.51.1, 9.3 GiB usable (after resize to 10 GB) |
| S3 `PUT test/hello.txt` | ✅ `200` |
| S3 `GET test/hello.txt` | ✅ `200`, content intact |
| S3 `ListObjectsV2 test` | ✅ `hello.txt`, 18 bytes |
| S3 `DELETE test/hello.txt` | ✅ `204` |
| Memory | ~39 MB RSS when idle |

Smoke test you can re-run. It uses curl's built-in SigV4, so no extra tools are needed. Note the zsh **array**: a plain string variable would not split into separate arguments.
```sh
KID=GK9f284acb6039592ec64a8c94
SEC=$(garage key info local-dev --show-secret | awk -F': *' '/Secret key/{print $2; exit}')
S3=(--aws-sigv4 "aws:amz:garage:s3" --user "$KID:$SEC")
echo hi > /tmp/hi.txt
curl -s "${S3[@]}" -T /tmp/hi.txt http://127.0.0.1:3900/test/hi.txt -o /dev/null -w 'PUT %{http_code}\n'
curl -s "${S3[@]}" http://127.0.0.1:3900/test/hi.txt
curl -s "${S3[@]}" -X DELETE http://127.0.0.1:3900/test/hi.txt -o /dev/null -w 'DELETE %{http_code}\n'
```

---

## 6. Using it

### From an S3 SDK / app config
| Setting | Value |
|---|---|
| Endpoint | `http://127.0.0.1:3900` |
| Region | **`garage`**. This must match `s3_region`, or signatures are rejected |
| Path-style addressing | **on** (`forcePathStyle: true` / `addressing_style: path`). macOS doesn't resolve `*.s3.garage.localhost` system-wide |
| TLS | off (plain HTTP on loopback) |
| Access key / secret | `garage key info <name> --show-secret` |

AWS CLI example: `aws --endpoint-url http://127.0.0.1:3900 --region garage s3 ls`
(Neither `awscli` nor `s3cmd` is installed. Use `sudo port install py313-awscli` or `s3cmd` if you want one. `rclone` also works, with `provider = Other`.)

### Day-to-day admin (`garage` CLI)
```sh
garage bucket list
garage bucket create my-bucket
garage key create my-app                                     # one key per application
garage bucket allow --read --write my-bucket --key my-app
garage bucket deny  --write my-bucket --key my-app
garage bucket info my-bucket                                 # size, object count, keys
garage bucket set-quotas my-bucket --max-size 20GiB
garage bucket website --allow my-bucket                      # serve via :3902
garage key delete --yes my-app
```

---

## 7. Operating

| Task | Command |
|---|---|
| Stop and disable for this session | `launchctl bootout gui/$(id -u)/com.avarile.garage` |
| Start / re-enable | `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.avarile.garage.plist` |
| Restart (preferred) | `launchctl kickstart -k gui/$(id -u)/com.avarile.garage` |
| Status | `launchctl print gui/$(id -u)/com.avarile.garage \| grep state` and `garage status` |
| Health | `curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3903/health` |
| Log | `tail -f ~/Library/Logs/garage.log` |
| Run in the foreground instead | bootout first, then `garage server` |

> **`Bootstrap failed: 5: Input/output error`:** this happens if you run `bootstrap` immediately after `bootout`, because launchd is still tearing the old job down. Wait a second and run it again. Use `kickstart -k` to restart; it avoids the problem. To apply plist edits you do need bootout followed by bootstrap.
>
> `bootout` lasts only until the next login, because `RunAtLoad` starts it again. To disable it for good, move the plist out of `~/Library/LaunchAgents`.

### Upgrade
`port upgrade` won't touch this install. Rebuild and restart:
```sh
cd ~ && ~/.cargo/bin/cargo install garage --locked     # latest from crates.io
launchctl kickstart -k gui/$(id -u)/com.avarile.garage
garage status                                          # Version column shows the new build
```
Read the release notes before a **major** version jump (e.g. 2.x → 3.x). These have needed `garage migrate` steps in the past.

### Rotate a key
Garage can't change a key's secret in place. Create a new key, grant it the same buckets, switch your apps over, then delete the old key:
```sh
garage key create local-dev-2
garage bucket allow --read --write --owner test --key local-dev-2
garage key delete --yes local-dev
```
(On 2026-11-29 the `local-dev` key was deleted and recreated under the same name, because the first secret appeared in an agent transcript; see §9.)

### Back up
- **Metadata:** automatic snapshots every 6 h go to `~/.local/share/garage/snapshots`. Take one on demand with `garage meta snapshot`.
- **Everything:** stop the service, copy `~/.local/share/garage` **and** `~/.config/garage/garage.toml` (the node identity and `rpc_secret` live in the meta dir and config), then start it again.
- **One bucket while running:** mirror it with any S3 client, e.g. `rclone sync garage:test ./backup/test`.

### Uninstall
```sh
launchctl bootout gui/$(id -u)/com.avarile.garage
rm ~/Library/LaunchAgents/com.avarile.garage.plist
~/.cargo/bin/cargo uninstall garage
rm -rf ~/.local/share/garage ~/.config/garage ~/Library/Logs/garage.log   # deletes all stored objects
# and remove the GARAGE_CONFIG_FILE line from ~/.zshrc
```

---

## 8. MinIO removal (2026-11-29)

MinIO was empty (no buckets, 52 KB on disk) and was removed before Garage was installed:

```sh
launchctl bootout gui/$(id -u)/com.avarile.minio
rm -f ~/Library/LaunchAgents/com.avarile.minio.plist ~/.local/bin/minio ~/.local/bin/mc ~/Library/Logs/minio.log
rm -rf ~/.local/share/minio ~/.minio ~/.mc
```
Afterwards there was no `minio` process or launchd job, and ports 9000 and 9001 were free. We **kept** Go's module cache (`~/go/pkg/mod/github.com/minio`, ~101 MB), because it's shared with other Go projects. `go clean -modcache` clears it, but that wipes the whole cache.

---

## 9. Notes & risks

- **Not MacPorts-managed.** `port upgrade outdated` won't update it. Rebuild with cargo (§7). Don't also `port install garage`: it would put a second binary in `/opt/local/bin`, which comes before `~/.cargo/bin` on `PATH`.
- **No redundancy.** With one node and `replication_factor = 1`, a disk failure loses the data. This is fine for local dev/test. Keep backups (§7) if you store anything important.
- **Region is `garage`, not `us-east-1`.** This is the most common cause of `SignatureDoesNotMatch` / `AuthorizationHeaderMalformed` errors when you point an app at it.
- **Shell variables in zsh.** zsh does not split `$VAR` into words. Pass several curl options through an array (`"${S3[@]}"`), as in §5. On 2026-11-29 a string variable caused curl to echo the whole option string, **including the secret**, in its error message. That key was rotated straight away.
- **Admin API token.** `admin_token` in the config gives full control over the cluster through `:3903`. It's only reachable from loopback, but treat it like a root password.
