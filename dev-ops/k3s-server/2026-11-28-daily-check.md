# K3s-server — Daily Inspection & Security Check · 2026-11-28

- **Run:** 2026-11-27 23:20–23:25 EST (server time; 11-28 afternoon AEDT on the Mac), read-only, unprivileged SSH as `avarile` over Tailscale (no sudo) + external/LAN probes from the MacBook
- **Previous check:** `2026-11-27-daily-check.md` (03:07 EST, ~20 h earlier) · **Baseline:** `../K3s-server-analysis-report.md` (2026-10-31)

**OVERALL: WARN.** Yesterday's two fixes are holding. With Nebula stopped the host is back to idle (load 0.4, 49–51 °C), and pod DNS has had 0 errors since k3s moved to its own resolver file. There was no new unclean shutdown. The WARN comes from the same open items as before (rag/wow 502, no off-site backup, LAN-exposed NodePorts), plus one new point: **only 2 days of DB backups are left on the box** after yesterday's manual cleanup.

| Area | Verdict | One-liner |
|---|---|---|
| Host health | PASS | up 3d0h (boot 11-24 23:20, no new reboot), load 0.37–0.42, **CPU 49–51 °C** (was 64–68), mem 63 %, swap 30 Mi, disk 25 %, CPU PSI ~1 %, 0 failed units, 0 OOM kills |
| Patching | PASS | kernel 6.12.118; unattended-upgrades ran 11-27 06:12, nothing to do; pending only Docker 29.10.1 (+ buildx, compose) and gh 2.106; no reboot required |
| Cluster | PASS | node Ready, 37/37 pods Running+Ready, **0 restarts since the 11-24 boot** (the 03:55 k3s restart didn't touch pods), 17/17 PVCs Bound, node CPU 420 m (3 %) |
| DNS fix (11-27 03:55) | PASS | `resolv-conf: /etc/k3s-resolv.conf` still in place; same CoreDNS pod for 19 h, **0 errors in 24 h**; **0 `EAI_AGAIN` / `ENOTFOUND` / `S3Error` across all pod logs in 24 h** |
| Public endpoints | **WARN** | 12 sites 200/30x, certs unchanged (→ 2027-02-13, registry 01-23, aethermoor 02-20); **rag 502, wow 502** (unchanged); aethermoor 502 is expected while Nebula is off |
| Nebula | PASS | `inactive` + `disabled`, as you left it; `/opt/nebula` 696 MB |
| Backups | **WARN** | nightly dumps OK at 01:00 11-27; **now only 2 restore points per DB** (you deleted the other 10 at ~03:11 on 11-27); still nothing off-site |
| Network exposure | **WARN** | internet (58.179.152.43): 22/80/443 only ✅. **LAN: NodePorts + 6443 + 10250 still open from the Mac** |
| Access & integrity | PASS | 30 logins in 24 h, all from this Mac over Tailscale; only sudo commands = Nebula stop/disable + DNS fix; no /etc, unit, key, account or SUID changes |

---

## Action needed

1. **DB backups are down to 2 days, all on the same disk.** At ~03:11 on 11-27 you ran `rm -rf` in `~/db-backups/{postgres,mysql,mongo}` (shell history lines 1952–1967) and kept only the two newest copies of each:

   | DB | Left | Size |
   |---|---|---|
   | postgres | 11-25, 11-27 (11-26 was deleted too) | 101 MB |
   | mysql | 11-26, 11-27 | 716 KB |
   | mongo | 11-26, 11-27 | 340 KB |

   You also deleted `~/k3s-secret-backups/` (included `cybernetics-secret.yaml.bak-before-secrets-key-20261027`) and `~/k3s-state/` (the 08-15 replica snapshot), plus `~/projects/{backups,librechat-release,logs,plane-releases}`. If that was intended, fine: the 01:00 cron keeps adding one copy a night, and the script's retention will prune as before. But until H2 (off-site copy) is done, **a bad dump or a disk failure now leaves 2 days of history at most**. *Suggestion:* copy at least the newest postgres dump to `/mnt/storage` (a different NVMe, 222 GB free, still empty) or the Mac until real off-site backups exist.
2. **`rag.avarile.com` → 502 (unchanged since 11-17).** `cybernetics` Service still maps 3001 → NodePort 30301, and `127.0.0.1:30301` still refuses. Fix the port or remove the route.
3. **`wow.avarile.com` → 502 (unchanged).** `192.168.0.33` is still down. Remove the Caddy block if the WoW host is retired.
4. **From 11-27, still open:** confirm the cause of the 11-24 23:17 power loss / hard reset (no repeat since). Before you re-enable Nebula, add `CPUQuota=100%` + `CPUWeight=50`.

## Changed since 11-27 03:07

- **Confirmed fixed:** Nebula stop. CPU temp 64–68 → **49–51 °C**, load 1.4 → **0.4**, node CPU 1,122 m → **420 m**.
- **Confirmed fixed:** pod DNS. CoreDNS `coredns-c689795f5-r9blt` has run 19 h with 0 errors, and there are no DNS or S3 failures in any pod's logs over 24 h (11-17 had 3 `EAI_AGAIN` and 4 `S3Error` per day).
- **Unchanged, host only:** `/etc/resolv.conf` is still Tailscale's, with **1,104 "trampled" events in 24 h** (was 1,075). This no longer affects pods. To stop it, use `tailscale set --accept-dns=false` or `nohook resolv.conf` in dhcpcd (see the 11-27 follow-up).
- **Home-dir cleanup (yours):** see action item 1.
- **Still present:** the Aethermoor leftovers: user `aethermoor` (uid 987), `/opt/aethermoor`, `/etc/systemd/system/aethermoor.service` (disabled).

## Security: open items carried over from 10-31

| # | Item | Status today |
|---|---|---|
| H1 | Plaintext credentials in `~/dev-ops/README.MD` | **Still present** (3 password lines) |
| H2 | No off-site backup | **Unchanged, and on-box history is shorter now** (action item 1) |
| H3 | Infra NodePorts (30306, 30898, 30017, 30490, 30900, 30380, 30722) + 6443 + 10250 open to LAN | **Verified open from the Mac.** Fix unchanged: `kube-proxy-arg: nodeport-addresses=127.0.0.1/32` + tighten the nftables 6443/10250 rule |
| H4 | Meilisearch `MEILI_ENV=development` | **Still development** |
| H5 | `codeapi-sandbox-runner` privileged + `/dev/kvm` | Unchanged (still the only privileged pod) |
| L | `X11Forwarding yes` | Unchanged |
| L | fail2ban misses slow attackers | **Unchanged.** 6 bans in 24 h, but the top scanners 95.188.91.101 (60 hits), 77.90.185.34 (37), 193.32.162.228 (35) and 193.32.162.218 (29) have **0 bans** in `fail2ban.log` |

## Verified OK

- **SSH:** `authorized_keys` unchanged since 11-13 (2 keys). `PermitRootLogin no`, `PasswordAuthentication no`. 24 h: 30 accepted logins, all `avarile` publickey from 100.95.221.51 (this Mac). 284 invalid-user/failed lines from scanners. The only journal errors are 9 scanner `kex_exchange_identification` resets and 1 sudo password prompt (yours, `systemctl stop nebula`).
- **sudo since 11-27 03:00:** `systemctl stop/disable nebula`, `tee /etc/k3s-resolv.conf`, `tee -a /etc/rancher/k3s/config.yaml`, `systemctl restart k3s`. All yours, all documented in the 11-27 report.
- **Integrity:** no files under `/etc` changed since 11-27 04:00 (apart from resolv.conf churn). No new or changed systemd units, no new SUID files, no executables in /tmp, /var/tmp or /dev/shm.
- **Accounts:** only `root` and `avarile` have shells; `sudo`/`adm`/`docker` = `avarile` only.
- **Listening (non-loopback):** 22, 80, 443, 6443, 10250, plus Tailscale's own ports. Nothing new. Nebula's 8397 is closed. `aethermoor.avarile.com/metrics` still returns 403.
- **User service `k3s-inspector`** (127.0.0.1:8080) starts with each SSH login. It's been there since 08-26, so it isn't new.

## Resources (23:21)

| | Now | 11-27 03:10 (Nebula on) |
|---|---|---|
| CPU (node) | **420 m (3 %)**, load 0.42 / 0.38 / 0.37 | 1,122 m (9 %), load 1.4 |
| Memory | 9.7 GiB (63 %), 5.3 GiB available, swap 30 Mi, mem PSI 0 | 9.4 GiB (60 %) |
| Disk / | 106 G / 452 G (25 %), inodes 12 % | 25 % |
| CPU temp | **49–51 °C** | 64–68 °C |

Top pods by memory are flat: cybernetics 1060 Mi, plane-worker 1019, twenty-worker 741, mysql 649, twenty-server 623, iframely 574, librechat 510. Top CPU: rabbitmq 50 m. The 11-17 headroom settings (`system-reserved`/`kube-reserved`, eviction thresholds, PriorityClass for DBs) are still not applied.

## Housekeeping (unchanged)

- Docker: 36 images, 41.8 GB, **40.3 GB reclaimable**, 0 containers
- Old kernels 6.12.63/.94/.117 in /boot → `sudo apt autoremove`
- `~/dev-ops/scripts/log-cleanup.log` last written 11-22 and still ends in `log-cleanup.sh: not found`. The root cron calls the old name; the script is `log-cleaner.sh`
- Ghost liveness probe 301 warning (harmless)

## Not verifiable without sudo

`nft list ruleset` · root crontab · `smartctl` (still worth running after the 11-24 power loss) · `/sys/fs/pstore` · `fsck.vfat -n /dev/nvme0n1p1` · Nebula data contents
