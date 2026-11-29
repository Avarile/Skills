# MacBook Pro — Local MinIO (S3-compatible object storage)

> **⚠️ REMOVED 2026-11-29.** MinIO was uninstalled from this Mac and replaced by Garage. See [macOS-local-garage.md](macOS-local-garage.md) (§8 there records the removal). This document is kept for history only. None of the paths, ports or services below exist any more.

- **Checked:** 2026-11-07 on the local MacBook Pro (macOS 13.7.8 Ventura, Darwin 22.6.0, Apple Silicon `arm64`)
- **Install method:** built from source with Go 1.27.1 (`/usr/local/go/bin/go`), **not MacPorts**. §2 explains why.
- **Scope:** whether MinIO can be installed with MacPorts, how it was actually installed, the launchd service, verification results, and how to operate, upgrade and remove it.
- **Related:** [macOS-local-postgres-redis-pgvector.md](macOS-local-postgres-redis-pgvector.md) (the rest of the local infra).

---

## 1. Summary

| Component | MacPorts? | Status on this Mac |
|---|---|---|
| MinIO server | ⚠️ `minio` @2022-10-24 exists, but is **frozen** at that version | **Installed from source** (upstream commit `7aac2a2`, 2026-02-12), **running**, starts at login, listens only on `127.0.0.1:9000` (API) and `127.0.0.1:9001` (web console) |
| MinIO client `mc` | ⚠️ `minio-mc` @2022-10-22, also frozen | **Installed from source** (upstream commit `77f82e1`, 2025-11-06), alias `local` configured |

Nothing is outstanding. The server ran an end-to-end bucket put/get/delete test successfully (§4).

---

## 2. MacPorts availability, and why it wasn't used

| Port | Version | Notes |
|---|---|---|
| `minio` | 2022-10-24T18-35-07Z | Comes with a launchd startup item (`port load minio`) that serves `/opt/local/var/minio` on `:9000` (all interfaces) |
| `minio-mc` | 2022-10-22T03-39-29Z | Conflicts with the `mc` port (Midnight Commander). The `+altname` variant renames the binary to `minio-mc` |
| `garage` | 2.3.0 | A different S3-compatible store (Deuxfleurs Garage) that is actively maintained. It has no web console and fewer S3 features (e.g. no object versioning) |

The `minio` Portfile states that the version is pinned on purpose:

> Not planning to update past this version for minio port; major breaking change (migrate-fs-gateway)

MinIO removed its legacy single-directory "FS mode" after 2022, and the port maintainer chose not to follow. `sudo port selfupdate` will therefore **never** bring a newer MinIO. The 2022 build is missing every security fix since then, including the March 2023 advisories (CVE-2023-28432, CVE-2023-28434), so we built current upstream from source instead.

**Upstream status:** Since 2025, MinIO has stopped publishing pre-built community binaries and has cut back the community web console. Upstream `minio/minio` has had no commits since 2026-02-12 and `minio/mc` none since 2025-11-06. Treat this install as a local dev/test S3 endpoint. If you need long-term maintained storage, look at Garage (in MacPorts) or SeaweedFS.

---

## 3. Install (as performed)

```sh
# Binaries go to ~/.local/bin, which is already on PATH
GOBIN=$HOME/.local/bin CGO_ENABLED=0 go install github.com/minio/minio@latest
GOBIN=$HOME/.local/bin CGO_ENABLED=0 go install github.com/minio/mc@latest
```

No `sudo` is needed. `minio --version` prints `DEVELOPMENT.GOGET` because `go install` doesn't stamp a release tag. To see which commit you actually built, run:

```sh
go version -m ~/.local/bin/minio | grep 'mod'   # github.com/minio/minio v0.0.0-20260212201848-7aac2a2c5b7c
go version -m ~/.local/bin/mc    | grep 'mod'   # github.com/minio/mc    v0.0.0-20251106162529-77f82e18b540
```

### Files & paths
| Item | Path / value |
|---|---|
| Server binary | `~/.local/bin/minio` (~142 MB, static, arm64) |
| Client binary | `~/.local/bin/mc` (~43 MB) |
| Data dir | `~/.local/share/minio/data` (parent dir mode `700`) |
| launchd agent | `~/Library/LaunchAgents/com.avarile.minio.plist` (mode `600`, it holds the root credentials) |
| Log | `~/Library/Logs/minio.log` |
| `mc` config / aliases | `~/.mc/config.json` (mode `600`) |
| API endpoint | `http://127.0.0.1:9000` (also `[::1]:9000`) |
| Web console | `http://127.0.0.1:9001` |
| Root user | `minioadmin-local` |
| Root password | Random, 32 chars. It's stored **only** in the plist, never in this repo (see below) |

Read the root password with:
```sh
/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:MINIO_ROOT_PASSWORD' \
  ~/Library/LaunchAgents/com.avarile.minio.plist
```

### launchd agent
This is a **per-user LaunchAgent**, not a system daemon. It starts when you log in, runs as your user (no root), and restarts the server if it exits (`KeepAlive`). The agent passes these settings to the server:

- `minio server --address 127.0.0.1:9000 --console-address 127.0.0.1:9001 ~/.local/share/minio/data`
- `MINIO_ROOT_USER`, `MINIO_ROOT_PASSWORD`, and `MINIO_UPDATE=off`, which stops the server from trying to self-update (we update from source, see §6)

Because both addresses are bound to loopback, other machines on the network can't reach MinIO.

---

## 4. Verification (2026-11-07)

| Test | Result |
|---|---|
| `GET /minio/health/live` | ✅ `200` |
| Web console `http://127.0.0.1:9001/` | ✅ `200` |
| `launchctl print gui/$UID/com.avarile.minio` | ✅ `state = running` |
| Listeners (`lsof`) | ✅ only `127.0.0.1:9000`, `[::1]:9000`, `127.0.0.1:9001` |
| `mc admin info local` | ✅ 1/1 drives OK, network 1/1 OK |
| `mc mb` → `mc cp` → `mc ls` → `mc cat` → `mc rb --force` | ✅ object round-tripped intact, test bucket removed |

The log prints `WARNING: Host local has more than 0 drives of set…` on first start. This is expected for a single-drive setup and harmless locally.

Smoke test you can re-run:
```sh
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9000/minio/health/live   # 200
echo hi > /tmp/hi.txt && mc mb local/smoke && mc cp /tmp/hi.txt local/smoke/ \
  && mc cat local/smoke/hi.txt && mc rb --force local/smoke
```

---

## 5. Using it

### From `mc`
```sh
mc ls local                       # list buckets
mc mb local/my-bucket             # create bucket
mc cp ./file local/my-bucket/     # upload
mc admin user add local app-user '<secret>'      # create a non-root user
mc admin policy attach local readwrite --user app-user
```
Give applications their own user or access key (`mc admin accesskey create local`) instead of the root credentials.

### From an S3 SDK / app config
| Setting | Value |
|---|---|
| Endpoint | `http://127.0.0.1:9000` |
| Region | `us-east-1` (MinIO's default; any value works unless you set one) |
| Path-style addressing | **on** (`forcePathStyle: true` / `addressing_style: path`). There's no wildcard DNS for virtual-host buckets |
| TLS | off (plain HTTP on loopback) |

AWS CLI example: `aws --endpoint-url http://127.0.0.1:9000 s3 ls`

---

## 6. Operating

| Task | Command |
|---|---|
| Stop and disable for this session | `launchctl bootout gui/$(id -u)/com.avarile.minio` |
| Start / re-enable | `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.avarile.minio.plist` |
| Restart | `launchctl kickstart -k gui/$(id -u)/com.avarile.minio` |
| Status | `launchctl print gui/$(id -u)/com.avarile.minio \| grep state` |
| Log | `tail -f ~/Library/Logs/minio.log` |
| Run in the foreground instead | bootout first, then `MINIO_ROOT_USER=… MINIO_ROOT_PASSWORD=… minio server --address 127.0.0.1:9000 --console-address 127.0.0.1:9001 ~/.local/share/minio/data` |

> `bootout` lasts only until the next login, because the agent's `RunAtLoad` starts it again. To disable it for good, move the plist out of `~/Library/LaunchAgents`.

### Upgrade
`port upgrade` won't touch this install. Rebuild and restart:
```sh
GOBIN=$HOME/.local/bin CGO_ENABLED=0 go install github.com/minio/minio@latest
GOBIN=$HOME/.local/bin CGO_ENABLED=0 go install github.com/minio/mc@latest
launchctl kickstart -k gui/$(id -u)/com.avarile.minio
```
Check `go version -m` (§3) before and after to see whether anything changed. Upstream is largely dormant (§2).

### Rotate the root password
1. Edit `MINIO_ROOT_PASSWORD` in the plist (e.g. `/usr/libexec/PlistBuddy -c "Set :EnvironmentVariables:MINIO_ROOT_PASSWORD <new>" <plist>`).
2. `launchctl bootout gui/$(id -u)/com.avarile.minio && launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.avarile.minio.plist`
3. `mc alias set local http://127.0.0.1:9000 minioadmin-local '<new>'`

### Back up
Copy `~/.local/share/minio/data` while the server is stopped, or use `mc mirror local/<bucket> <dir>` while it's running.

### Uninstall
```sh
launchctl bootout gui/$(id -u)/com.avarile.minio
rm ~/Library/LaunchAgents/com.avarile.minio.plist
rm ~/.local/bin/minio ~/.local/bin/mc
rm -rf ~/.local/share/minio ~/.mc ~/Library/Logs/minio.log   # deletes all stored objects
```

---

## 7. Notes & risks

- **Not MacPorts-managed.** `port upgrade outdated` won't update it. Rebuild manually (§6).
- **Port 9000 is a common default.** PHP-FPM, SonarQube and some dev servers also use it. If something else needs it, change `--address` in the plist and restart.
- **Don't install the `minio` port as well.** Its `port load minio` would try to bind `:9000` on all interfaces and would collide with this server.
- **Data format.** This build uses the current erasure-coded format (`xl.meta`). Its data dir can't be served by the 2022 MacPorts build, and vice versa.
- **Console features.** The community web console in recent builds is mainly an object browser. Do user, policy and config admin with `mc admin …`.
