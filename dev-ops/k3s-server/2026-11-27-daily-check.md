# K3s-server — Daily Inspection & Security Check · 2026-11-27

- **Run:** 2026-11-27 03:07–03:15 EST, read-only, unprivileged SSH as `avarile` over Tailscale (no sudo) + external/LAN probes from the MacBook
- **Previous check:** `2026-11-17-daily-check.md` · **Baseline:** `../K3s-server-analysis-report.md` (2026-10-31)

**OVERALL: WARN.** The cluster recovered cleanly, but the server **lost power or hard-reset on 11-24 23:17** (no clean shutdown). The new host service **Nebula uses ~1 CPU core with no players connected**. rag/wow still return 502, and the open security items from 10-31 are unchanged.

| Area | Verdict | One-liner |
|---|---|---|
| Host health | **WARN** | **unclean shutdown 11-24 23:17:54** (journal + EFI FAT not cleanly closed), up 2d3h since 23:20; load 1.3–1.5 (was 0.25), **CPU 64–68 °C (was 46)**, mem 60 %, swap 32 Mi, disk 25 %, 0 failed units, 0 OOM kills |
| Patching | PASS | kernel 6.12.118 running; 11-22/23 glibc, openssl, sudo, krb5, grub, intel-microcode, kernel; unattended-upgrades 11-26 (passwd, zstd); pending only Docker 29.10.1 + gh; no reboot required |
| Cluster | PASS | node Ready, 37/37 pods Running+Ready, every restart dates to the 11-24 reboot, 17/17 PVCs Bound, only warning = Ghost probe 301 |
| Public endpoints | **WARN** | 12 sites 200/30x, certs → 2027-02-13 (registry 01-23, aethermoor 02-20); **rag.avarile.com 502, wow.avarile.com 502** (both unchanged) |
| New host service | **WARN** | `nebula.service` (Nebula of Cybernetics, `aethermoor.avarile.com`), installed by you 11-24. **~95 % of one core, 0 sockets, 1 pilot.** Saves 681 MB and growing |
| Backups | WARN | nightly pg/mysql/mongo dumps OK at 01:00 today; Nebula self-backups every 6 h; **still nothing off-site**, `/mnt/storage` empty |
| Network exposure | **WARN** | internet: 22/80/443 only (old 2222 rule removed ✅). **LAN: NodePorts + 6443 + 10250 still open from the Mac** |
| Access & integrity | PASS | all /etc, user and unit changes trace to your own sudo commands (Nebula install, Aethermoor retired); SSH key-only; logins only from your devices |

---

## Action needed

1. **Unclean shutdown on 11-24 at 23:17:54.** The previous boot's journal just stops (last line is a routine k3s compaction). There's no shutdown sequence, no kernel panic, no pstore crash record. At the next boot journald found `system.journal corrupted or uncleanly shut down` and the kernel warned `FAT-fs (nvme0n1p1): Volume was not properly unmounted`. That pattern means a **power loss, a hard reset or a full hang**, not a software reboot. The 6.12.118 kernel had been installed the day before, so it's now running, but not via a clean reboot. *Check:* was this a power cut or a manual power-cycle? If neither, watch for a repeat (a hang under the new Nebula load is one possibility). Consider a UPS, or at least `sudo fsck.vfat -n /dev/nvme0n1p1`.
2. **Nebula burns a CPU core while idle.** `/metrics` shows `nebula_sockets 0`, `nebula_pilots 1`, but 3 sims run 220 grids / 2,661 ships nonstop (tick p50 75 ms, p99 102 ms). The previous run used 16 h of CPU in 38 h. This is why load went 0.25 → 1.4 and CPU temp 46 → 64–68 °C. Also, the unit sets `CPUWeight=200`, which gives it **twice the CPU priority of k3s and every pod** under contention, and it has no `CPUQuota`. *Fix:* `CPUQuota=100%` (or lower) and `CPUWeight=50` in the unit, and/or have the sim idle or slow down when no sockets are connected.
3. **Nebula disk growth.** `nebula.db` went 4.8 MB → 85 MB (+24 MB WAL) in 3 days, `saves/` is 681 MB. With `backups_kept = 28` at ~60–85 MB each, backups alone will reach ~2–2.5 GB and keep growing with the DB. Disk isn't at risk (324 GB free), but these backups live on the same disk and aren't covered by `backup-databases.sh` or any off-site copy.
4. **`rag.avarile.com` → 502 (unchanged since 11-17).** Service `cybernetics` still maps 3001 → NodePort 30301, and `127.0.0.1:30301` refuses connections. The pod was redeployed 11-23 (release 2026-11-23T07-25-44Z) and is still not listening on 3001. *Fix:* align `targetPort`/Caddy with the app's real port, or remove the route if RAG moved.
5. **`wow.avarile.com` → 502 (unchanged).** `192.168.0.33` is down. If the WoW host is retired, remove the Caddy block, because it publishes a LAN machine to the internet.

## Changed since 11-17

- **Resolved:** physical console `tty1` no longer logged in (cleared by the reboot) · pod DNS failures: **0 CoreDNS errors and 0 `EAI_AGAIN` in 48 h** (was 3/24 h) · MinIO `S3Error` down to 1 in 48 h (was 4/24 h) · public port 2222 (Aethermoor) closed and its nftables rule removed.
- **Still latent: DNS.** `/etc/resolv.conf` is still Tailscale's (`100.100.100.100`, `fd7a:115c:a1e0::53`), and **dhcpcd and Tailscale now fight over it: 1,075 "resolv.conf was trampled" events in 24 h**. Pod DNS works today, but that's luck. **→ Root cause found and the k3s side fixed at 03:55: see "Follow-up: DNS root cause and fix" below.**
- **New host changes (all yours, from the sudo log):** `useradd nebula`, `nebula-install.sh --first` plus 3 upgrade runs, `nebula-import.sh`, `caddy_deploy.sh`, `systemctl disable --now aethermoor`, nftables 2222 rule deleted. **Leftovers to clean up:** user `aethermoor` (uid 987), `/opt/aethermoor`, disabled `/etc/systemd/system/aethermoor.service`.
- **Disk enumeration swapped at boot:** root is now `nvme0n1p2`, `/mnt/storage` is `nvme1n1p1` (they were the other way round). Mounts are correct, so fstab uses UUIDs. Just keep this in mind for any script that names `/dev/nvmeX` directly.

## Security: open items carried over from 10-31

| # | Item | Status today |
|---|---|---|
| H1 | Plaintext credentials in `~/dev-ops/README.MD` | **Still present** (3 password lines) |
| H2 | No off-site backup; MinIO/Gitea/Vaultwarden/Ghost/Qdrant (and now Nebula) not backed up off the box | **Unchanged** |
| H3 | Infra NodePorts (30306 MySQL, 30898 PG, 30017 Mongo, 30490 Redis, 30900 MinIO, 30380 Gitea, 30722 Gitea-SSH, …) + **6443 API, 10250 kubelet** open to LAN | **Verified open from the Mac.** nftables `input` has policy drop but explicitly allows 6443/10250 from 192.168.0.0/24, and NodePorts bypass `input` via kube-proxy DNAT. Fix unchanged: `kube-proxy-arg: nodeport-addresses=127.0.0.1/32` |
| H4 | Meilisearch `MEILI_ENV=development` | **Still development** |
| H5 | `codeapi-sandbox-runner` privileged + `/dev/kvm` | Unchanged (only privileged pod) |
| L | `X11Forwarding yes` | Unchanged |
| L | fail2ban misses slow attackers | **Unchanged.** 22 bans since 11-26, but 193.32.162.218 (108 hits), 2.57.121.25 (91), 2.57.121.112 (65), 193.46.255.86 (60) still have 0 bans. Only `sshd` jail, `findtime = 10m`, no `recidive` |

## Verified OK

- **SSH keys:** unchanged since 11-13 (`avarile mbp 2026-11`, `avarile k3s 2026-11`). sshd: `PermitRootLogin no`, password/kbd-interactive off.
- **Logins (7 d):** 195 accepted, all `avarile` publickey from 100.95.221.51 (this Mac via Tailscale), 192.168.0.1, 192.168.0.218. No external-IP logins this week. 1,335 invalid-user/max-auth/failed lines from scanners; `ssh-rsa` key attempts rejected.
- **Accounts:** only `root` and `avarile` have shells; `sudo`/`adm`/`docker` = `avarile` only. New system users `nebula` (986, nologin) and `aethermoor` (987) are yours.
- **SUID:** the only "new" SUID files are `passwd/chsh/chfn/gpasswd`, rewritten by the 11-26 `passwd` security update. No executables in /tmp, /var/tmp, /dev/shm.
- **Nebula unit hardening is good:** `NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, `MemoryMax=4G`, listens on 127.0.0.1:8397 only (closed on LAN). Caddy returns 403 for `/metrics` ✅. `registration = "open"` (3 per network). Fine for a public game, but the server is open to sign-ups from the internet.
- **Listening sockets:** nothing new on 0.0.0.0 apart from 22/80/443/6443/10250 and the Tailscale/flannel UDP ports.
- **Cluster RBAC:** only default `cluster-admin → system:masters`. k3s API serving cert valid to 2027-08-12.
- **DB backups:** pg 51 MB, mysql 356 KB, mongo 168 KB at 01:00 today; 12 copies each; `~/db-backups` 596 MB.

## Resources (03:10)

| | Now | 11-17 |
|---|---|---|
| CPU (node) | **1,122 m (9 %)**, load 1.4 | 435 m (3.6 %), load 0.25 |
| of which Nebula (host, outside k3s) | **~950 m** | — |
| Memory | 9.4 GiB (60 %), 5.6 GiB available, swap 32 Mi, PSI 0.00 | 9.4 GiB (59 %) |
| Disk / | 106 G / 452 G (25 %), inodes 12 % | 22 % |
| CPU temp | **64–68 °C** | 46 °C |

Pods are flat vs. 11-17: cybernetics 1025 Mi, plane-worker 1018, twenty-worker 745, mysql 640, twenty-server 622, iframely 553, librechat 510. Top pod CPU is still rabbitmq at 63 m. The headroom recommendations from 11-17 (`system-reserved`/`kube-reserved`, memory eviction thresholds, OOMScoreAdjust for k3s, PriorityClass for DBs) are **not applied yet**. They matter a bit more now that a 4 GiB-capped host service sits outside the scheduler's view.

## Housekeeping (unchanged)

- Docker: 36 images, 41.8 GB, **40.3 GB reclaimable**, 0 containers
- Old kernels 6.12.63/.94/.117 in /boot → `sudo apt autoremove`
- `log-cleanup.log` still logs `log-cleanup.sh: not found` (root cron calls the old name; the script is `log-cleaner.sh`)
- Prometheus stack + `main-website` scaled to 0
- Ghost liveness probe 301 warning (harmless)
- `/var/log` 1.3 GB

## Follow-up: Nebula stopped (03:14)

- **Action:** you ran `sudo systemctl stop nebula` at 03:14:16 EST. It shut down cleanly ("saving the world… saved"). The last run had used 11 h 29 min of CPU in 14 h, with a 411 MB memory peak.
- **Verified at 03:14:25:** service `inactive`, no process left, 127.0.0.1:8397 closed, `aethermoor.avarile.com` → 502 (expected). CPU temp already **57 °C** (from 64–68). The 1-min load average was still 1.59 only 9 s after the stop, so it hadn't caught up yet; expect it back near 0.25.
- **Disabled afterwards:** you also ran `sudo systemctl disable nebula`, so it stays off after a reboot. Before re-enabling it, apply the CPU cap from action item 2.
- **Re-check at 03:19:** node CPU 354 m (2 %, was 1,122 m), load 0.28 / 0.77 / 1.00 and falling, CPU temp 53–55 °C. Everything else as in the main check.

## Follow-up: DNS root cause and fix (03:55)

**Root cause.** Two programs keep overwriting `/etc/resolv.conf`, the file that lists the server's DNS servers:

- **dhcpcd** writes it every time the router sends an IPv6 update. Its version is `nameserver 192.168.0.1` plus a link-local address, `fe80::d635:1dff:fe18:599c%enp0s31f6`.
- **Tailscale** writes the file directly (`direct` mode, MagicDNS on). It overwrites dhcpcd's version within about 4 ms with `100.100.100.100` and `fd7a:115c:a1e0::53`, and saves dhcpcd's version as `/etc/resolv.pre-tailscale-backup.conf`.
- **How often:** a burst every ~3 min, with 3–4 rewrites 3–4 s apart in each. That's ~45 per hour: ~1,080 per day since 11-18, ~830 per day before that. The oldest one in the logs is from **Aug 26**.

**Why dhcpcd rewrites so often: the router's IPv6 keeps changing.** Every ~21 min it announces it is no longer a default router (lifetime 0), then adds itself back (67 times in 24 h). The ISP's address range `2403:4800:39c7:9f00::/56` keeps expiring and being re-added, and both of the server's addresses in it are marked deprecated. This points to unstable IPv6 between the router and the ISP, not a problem on the server.

**Effect on the cluster.** k3s reads `/etc/resolv.conf` once at startup, and that decides where CoreDNS (`dnsPolicy: Default`, `forward . /etc/resolv.conf`) sends outside lookups:

| Boot | What k3s read | Result |
|---|---|---|
| 11-14 → 11-24 | Tailscale's version | CoreDNS forwarded to `fd7a:…::53`, which pods can't reach (no IPv6 route). That caused the "network is unreachable" errors and the `EAI_AGAIN imap.gmail.com` failures on 11-17 |
| 11-24 23:20 | dhcpcd's version (has an `fe80::` address) | k3s refused it and fell back to its own file: `8.8.8.8 2001:4860:4860::8888`. DNS worked, but only because of when the server booted |

On the host itself the file holds dhcpcd's version for only milliseconds at a time, so the damage there is about 4,300 log lines a day.

**Fix applied (by you, 03:55): k3s now uses its own fixed DNS file.**

```bash
printf 'nameserver 8.8.8.8\nnameserver 1.1.1.1\n' | sudo tee /etc/k3s-resolv.conf
echo 'resolv-conf: /etc/k3s-resolv.conf' | sudo tee -a /etc/rancher/k3s/config.yaml
sudo systemctl restart k3s
kubectl wait --for=condition=Ready node/k8s-micro-server --timeout=120s
kubectl -n kube-system rollout restart deploy/coredns
```

Why these choices:

- **Public servers only:** CoreDNS picks one of its upstreams at random for each query. A mix of the router (which resolves LAN names like `k8s-micro-server.modem`) and a public server would give different answers for the same name. The router is also the device with the unstable IPv6.
- **IPv4 only:** pods have no IPv6 route.
- **No risk of an upgrade:** the k3s program on disk was unchanged (v1.34.3, 07-04), so the restart didn't upgrade it. `KillMode=process` kept all containers running.

**Verified at 03:56:**

- k3s restarted 03:55:53, node Ready, 37/37 pods Running+Ready, no new restarts.
- New CoreDNS pod `coredns-c689795f5-r9blt`.
- Its metrics show queries going to **8.8.8.8 (12) and 1.1.1.1 (7)**. 1.1.1.1 is only in the new file, so the old fallback is no longer used, and there's no traffic to the IPv6 server.
- 0 upstream health-check failures, 0 errors in the CoreDNS logs.
- From a pod, 15/15 external names resolved, plus `imap.gmail.com`, `github.com`, `pgvector.infra.svc.cluster.local` and `kubernetes.default.svc.cluster.local`.

**Rollback:** delete the `resolv-conf:` line, restart k3s, then restart CoreDNS. **Don't delete `/etc/k3s-resolv.conf`:** while k3s points at it, Kubernetes can't create new pods without it.

**Still open (host only, doesn't affect pods any more):**

- The rewriting goes on. To stop it, either let dhcpcd own the file with `sudo tailscale set --accept-dns=false` (the server can then no longer look up tailnet names, but Tailscale SSH and tailnet IPs still work), or add `nohook resolv.conf` to `/etc/dhcpcd.conf` so only Tailscale writes it.
- The router/ISP IPv6 instability is worth looking at separately.

## Not verifiable without sudo

`nft list ruleset` (live, incl. f2b ban set) · root crontab · `smartctl` disk health (worth checking after the hard power loss) · `/sys/fs/pstore` · owners of outbound sockets · Nebula's `server.toml` secrets / DB contents.
