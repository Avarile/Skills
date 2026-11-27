# K3s-server — Daily Inspection & Security Check · 2026-11-17

- **Run:** 2026-11-17 06:28–06:35 EST, read-only, unprivileged SSH as `avarile` (no sudo) + external/LAN probes from the MacBook (192.168.0.174)
- **Baseline:** `../K3s-server-analysis-report.md` (2026-10-31)

**OVERALL: WARN.** The host and cluster are healthy and patching is now automatic. Two public sites return 502, pod DNS fails now and then, and the security items carried over from 10-31 are still open.

| Area | Verdict | One-liner |
|---|---|---|
| Host health | PASS | up 3d5h (boot 11-14 00:41), load 0.2–0.4, mem 59 %, swap 30 Mi, disk 24 %, 46 °C, 0 failed units, no errors in journal (24 h) |
| Patching | PASS | kernel 6.12.117 running; full-upgrade 11-13; **unattended-upgrades installed, last run today 06:06**; only 3 Docker pkgs pending (29.10.0) |
| Cluster | PASS | node Ready, 37/37 pods Running+Ready, all restarts date to the 11-13/14 reboot, no Pending/CrashLoop, PVCs all Bound |
| Public endpoints | **WARN** | certs renewed → 2027-02-13 (registry 2027-01-23); **rag.avarile.com 502, wow.avarile.com 502** |
| Backups | WARN | nightly DB dumps ran 01:00 today (pg/mysql/mongo OK); still **no off-site copy**, `/mnt/storage` empty |
| Network exposure | **WARN** | internet: only 22/80/443 ✅. **LAN: all infra NodePorts + 6443 + 10250 reachable from the Mac** |
| Access & integrity | PASS | no new users, sudoers/passwd unchanged, no new SUID, no executables in /tmp, SSH key-only, logins from your own devices/IPs only |

---

## Action needed (new today)

1. **`rag.avarile.com` → 502.** Service `cybernetics` routes 3001 → NodePort 30301, but the pod (release 2026-11-10T09-53-59Z) now listens on **3000 and 3002**; nothing listens on 3001. Either the release moved the backend port or the RAG process no longer starts. *Fix:* align the Service `targetPort` (and Caddy's upstream if needed) with the app, or restore the 3001 listener.
2. **`wow.avarile.com` → 502.** New Caddy block (added 11-14) proxies to `192.168.0.33:3000`. That host is currently unreachable from the server. Note it also publishes a LAN machine to the internet. Confirm that's intended and that the WoW server has its own auth.
3. **Intermittent pod DNS failures.** CoreDNS logs `dial udp [fd7a:115c:a1e0::53]:53: network is unreachable`: the host `resolv.conf` (rewritten by Tailscale MagicDNS on 11-13) is inherited by CoreDNS, and pods can't reach Tailscale's IPv6 resolver. Effect: 3 × `EAI_AGAIN imap.gmail.com` email-sync failures in 24 h. *Fix:* give k3s a static resolver file (`resolv-conf: /etc/k3s-resolv.conf` with the router/1.1.1.1) or `tailscale set --accept-dns=false` on the server.
4. **MinIO attachment uploads failing.** `EmailSyncService` logged 4 × `Skipping attachment …: S3Error` in 24 h. Check the cybernetics app's MinIO bucket/credentials.

## Security: open items carried over from 10-31

| # | Item | Status today |
|---|---|---|
| H1 | Plaintext credentials in `~/dev-ops/README.MD` | **Still present** (3 password lines) |
| H2 | No off-site backup; MinIO/Gitea/Vaultwarden/Ghost/Qdrant not backed up | **Unchanged** |
| H3 | Infra NodePorts open to LAN (30306 MySQL, 30898 PG, 30017 Mongo, 30490 Redis, 30672 MQ, 30900 MinIO, 30770 Meili, 30333 Qdrant, 30722 Gitea-SSH) + **6443 API, 10250 kubelet** | **Verified open from the Mac on LAN.** nftables is active but doesn't filter LAN. Fix: `kube-proxy-arg: nodeport-addresses=127.0.0.1/32` or an nft rule dropping 30000–32767/6443/10250 from `enp0s31f6` except trusted IPs |
| H4 | Meilisearch `MEILI_ENV=development` | **Still development** |
| H5 | `codeapi-sandbox-runner` privileged + `/dev/kvm` | Unchanged (only privileged/hostPath pod; 6 NetworkPolicies in `code-interpreter`, none elsewhere) |
| L | `X11Forwarding yes` | Unchanged |
| New-L | **Physical console tty1 logged in as `avarile` since boot (11-14 00:41)**, bash idle 3 days | Anyone at the machine has a sudo-group shell. Log out or lock it (`vlock`/`physlock`) |

**Resolved since 10-31:** kernel + openssl/libssl/bind9/expat/python security updates applied; unattended-upgrades enabled; nftables service confirmed enabled+active; TLS renewed; SSH keys rotated on 11-13.

## Verified OK

- **SSH keys** (`authorized_keys`, rotated 11-13 21:39): `avarile mbp 2026-11` (= this Mac, SHA256:cOb9HO…) and **`avarile k3s 2026-11`** (SHA256:3QmkmK…). The second one isn't on this Mac. Confirm it's yours (another device or a server-side key).
- **Logins 11-06 → today:** LAN 192.168.0.1/.218, Tailscale 100.95.221.51 (= this MacBook), external 49.185.x / 110.175.221.182 (same ranges as before). No root logins, no password auth possible.
- **Outbound connections:** Tailscale (`lb.fra.tailscale.com`), a Linode host (likely Tailscale DERP), and 199.165.136.100 (no rDNS; also :443). Nothing suspicious. Owners need root to confirm.
- **/etc changes (7 d):** only Caddyfile (matches `~/dev-ops/caddy`), resolv.conf (Tailscale), CA bundle, locale, k3s.yaml. All consistent with the 11-13 upgrade/reboot.
- **App logs:** internet scanners are probing `cybernetics` for `/storage/logs/laravel.log`, `/error_log`, etc. All got 404. Normal background noise.
- **Cluster RBAC:** only the default `cluster-admin` → `system:masters` binding.

## Housekeeping (unchanged)

- Docker images: 36 images, **41.8 GB, 40.3 GB reclaimable**
- Prometheus stack + `main-website` still scaled to 0 (7.2 GB PV)
- Old kernels 6.12.63/.94/.95 in /boot → `sudo apt autoremove`
- `log-cleanup.log` still logs `log-cleanup.sh: not found` (root cron calls the old name; the script is `log-cleaner.sh`)
- Ghost readiness probe 301 warning (harmless)
- `/var/log` 1.2 GB; `~/db-backups` 538 MB (12 copies per DB)

## fail2ban & SSH (added after `avarile` joined `adm`)

- **Health:** running (restarted with the 11-13/14 reboots), 1 jail `sshd` (journal backend, nftables banaction, LAN ignored, 1 h ban ×2 increments up to 1 w), 0 ERROR lines since 11-01.
- **Activity:** 24 h: 261 matches → 13 bans · 7 d: 1,635 matches → 94 bans, 61 unique IPs. Repeat offenders were escalated as designed (e.g. 35.187.231.181 banned 6× up to 4 h). 1 active ban at check time (31.59.155.193).
- **SSH journal 7 d:** 98 accepted logins, **all `avarile` from your own IPs** (LAN, Tailscale, 110.175.221.182, 49.185.x). 3,383 root attempts, 1,538 invalid users (admin, user, support, ubuntu…), 0 failed password/publickey. Password auth is off, so these can't succeed.
- **Gap:** slow attackers never get banned. 193.32.162.218 (206 hits), 2.57.121.25 (128), 2.57.121.112 (91) and 5 more each stay under 5 tries per 10 min, so they have **0 bans**. Fix: add a `recidive` jail and/or `findtime = 1d` for `sshd`. The real fix is closing public port 22 and using Tailscale SSH, which already works.
- **Minor:** fail2ban logs a timezone warning once a day around 01:30 (one journal line carries a stale -04:00 EDT offset after the DST change). Harmless; fail2ban treats it as current.

## Resource consumption (06:45)

| | Used | Requested | Limits |
|---|---|---|---|
| CPU (12 cores) | **435 m (3.6 %)**, load 0.25 | 6.05 cores (50 %) | 29.5 cores (245 %) |
| Memory (15.3 GiB) | **9.4 GiB (59 %)**, 5.8 GiB available, swap 30 Mi | 10.1 GiB (65 %) | **28.6 GiB (186 %)** |
| Disk | nodefs 107 G / 485 G (22 %), container images 30 G | — | — |

- **No pressure:** memory PSI 0.00, CPU PSI ~1 %, 0 kernel OOM kills since boot, no container above 63 % of its memory limit (top: mysql 642/1024 Mi). Every "Error/Unknown" last-termination dates to the 11-13/14 reboots.
- **Top memory:** cybernetics 1033 Mi (↑ from 931 on 10-31), plane-worker 982, twenty-worker 743, mysql 642, twenty-server 630, iframely 558 (↑ from 507), librechat 522.
- **By namespace (MiB used/requested):** plane 2336/2560 · infra 1864/2176 · twenty **1373/1024** · cybernetics 1033/1024 · librechat 822/832 · code-interpreter **559/1856**.
- **Top CPU:** rabbitmq 135 m while idle (↑ from 109 m). This is Erlang scheduler busy-wait + management stats. Harmless, but it's the only non-trivial CPU consumer.
- **Storage growth since 10-31:** MinIO 156 → 375 M; others flat (gitea 8.8 G, prometheus 7.2 G idle).

**Tuning suggestions (not urgent):**
1. Requests out of line with usage: raise twenty-worker 512→768 Mi, twenty-server 512→640 Mi, cybernetics 1024→1280 Mi; lower codeapi-sandbox-runner 1024→512 Mi. Then the scheduler's picture matches reality.
2. Limits total ~1.9× RAM. A simultaneous spike in librechat (2.5 G limit), cybernetics, plane-worker, twenty-worker or sandbox-runner (2 G each) could trigger the OOM killer. Swap (15.7 G) buffers this today.
3. `local-path-provisioner` and `metrics-server` have no memory limit (provisioner also no request).
4. CPU requests (6 cores) are ~14× actual use. Fine on a single node, but trim them if a new app ever fails to schedule.

### Headroom configuration: not reasonable yet

There's plenty of spare capacity today, but the safety margins aren't configured:

| Setting | Now | Problem |
|---|---|---|
| `system-reserved` / `kube-reserved` | none → allocatable = 100 % of RAM | Host uses ~1.2 GiB outside pods (k3s-server, containerd, caddy, tailscale, dockerd). The scheduler would still accept ~5 GiB more pod requests, leaving nothing for the host |
| Memory eviction (`evictionHard`) | **not set** (only nodefs/imagefs 5 %) | The kubelet never evicts on memory, so under pressure the **kernel OOM killer** picks the victim at random-ish: could be mysql, pgvector or k3s itself |
| k3s systemd `OOMScoreAdjust` | 0 | Control plane not protected from the OOM killer |
| Pod priority / QoS | 36 Burstable, 1 BestEffort, 0 Guaranteed; no PriorityClass on DBs or Vaultwarden | Databases are as killable as any app |
| Memory limits | 186 % of RAM | Fine as overcommit, but only safe once eviction is configured |

**Proposed fix** (`/etc/rancher/k3s/config.yaml`, then `sudo systemctl restart k3s`; running containers keep running across a k3s restart):

```yaml
kubelet-arg:
  - "system-reserved=cpu=500m,memory=1Gi"
  - "kube-reserved=cpu=500m,memory=768Mi"
  - "eviction-hard=memory.available<500Mi,nodefs.available<5%,imagefs.available<5%"
  - "eviction-soft=memory.available<1Gi"
  - "eviction-soft-grace-period=memory.available=1m30s"
```

This gives allocatable ≈ 13.1 GiB; current requests (10.1 GiB) = 77 %, so everything still fits. Also: a systemd drop-in with `OOMScoreAdjust=-900` for k3s, a `PriorityClass` (e.g. `infra-critical`) for mysql/pgvector/mongo/redis/vaultwarden, and set mysql/pgvector `requests = limits` (Guaranteed QoS).

## Not verifiable without sudo

`nft list ruleset` (incl. the f2b ban set) · root crontab · `smartctl` disk health · owners of outbound sockets.
