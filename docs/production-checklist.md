# Production checklist

Operate from the ARM64 VPS (`ubuntu@100.111.110.89`) unless a step says
workstation. Use `DOCKER="sudo docker"` and the Dokploy Compose path:

```bash
export DOCKER="sudo docker"
export COMPOSE=/etc/dokploy/compose/hobby-android-ckrxkx/code/docker-compose.yml
export APP=infinity-x-17-gapps
```

## Release pin and configuration

- [ ] Viewer and proxy images are digest-pinned in `deploy/docker-compose.yml`
      (`ws-scrcpy-plus:0.9.0@sha256:...`, `caddy:2-alpine@sha256:...`).
- [ ] The GApps service tracks `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps`
      with `pull_policy: always` so a redeploy picks up the latest CI build.
      Before each update record the running digest for rollback (section 5).
      For a fully reproducible pin use the short-SHA tag plus digest:
      `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps-<sha>@sha256:<digest>`.
- [ ] Compose file passes validation and the Dokploy DB record matches the
      on-disk file when edited outside the UI:
  ```bash
  $DOCKER compose -f "$COMPOSE" config -q
  md5sum "$COMPOSE"   # compare with the Dokploy Compose record
  ```
- [ ] Confirm running images and limits:
  ```bash
  $DOCKER inspect infinity-x-17-gapps ws-scrcpy infinity-caddy \
    --format '{{.Name}} image={{.Config.Image}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} restarts={{.RestartCount}} NanoCpus={{.HostConfig.NanoCpus}} Memory={{.HostConfig.Memory}} Pids={{.HostConfig.PidsLimit}}'
  ```
  Expected NanoCPUs: `2000000000`, `500000000`, `250000000`; Memory:
  `8589934592`, `268435456`, `134217728`; PidsLimit: `4096`, `256`, `256`.
- [ ] Keep the `adb/` directory `0700` (`sudo chmod 700 .../code/adb`); the
      private key stays `0600`. `deploy/adb/` is git-ignored.
- [ ] Keep ADB loopback-only (`127.0.0.1:5557:5555`). Tailnet exposure through
      `tailscale serve --tcp=5557` is optional; it is not public internet, but
      any tailnet node can reach it and ADB still requires the authorized key.

## 1. Post-boot/post-update verification

- [ ] Run the full harness on the VPS with `--strict-host`:
  ```bash
  BOOT_WAIT=300 ./verify-adb gapps --strict-host
  ```
  From a workstation with ADB over SSH tunnel or tailnet:
  ```bash
  ANDROID_SERIAL=100.111.110.89:5557 ./verify-adb gapps --adb-only
  ```
  A pass has `0 failed`. The harness checks: ADB authorization;
  `sys.boot_completed=1`; SDK 37 / Android 17; Pixel 11 Pro `grizzly` profile
  including `ro.build.user=android-build`, `ro.build.host=331444dd6efc`,
  generic system identity, partition fingerprints/dates, `ro.board.api_level`,
  `ro.build.ab_update=false`, honest unlocked boot state (`orange`/`unlocked`);
  `ro.debuggable=0`, `ro.adb.secure=1`; C2 poolmask/30 Hz; SurfaceFlinger and
  zygote; physical `1080x2410`, `420 dpi`, 30.00 Hz; 3-button navigation;
  animation scales `0.0`; blurs off; lock screen disabled; trust warning
  bit `4`; `disable_secure_windows=1` **and** `mDisableSecureWindows=true`;
  lean packages absent or disabled (Markup enabled); provisioning settings,
  `max_cached_processes=32` and `/data/misc` markers (`infinity-nav-initialized`,
  `infinity-secure-windows-v1`, `infinity-apps-lean-v3`,
  `infinity-trust-warnings-v1`); policy rule `30000`; IPv4 and DNS ping;
  `CpuTracker` CPU below threshold; GMS/Play Store presence and Play Store
  cold launch; crash buffer zero; launcher foreground; `artifacts/gapps/display.png`
  (PNG magic); ws-scrcpy device visibility; Caddy unauthenticated `401` and
  authenticated `200`.
- [ ] Confirm the public endpoint too:
  ```bash
  curl -sS -o /dev/null -w 'public noauth=%{http_code}\n' \
    https://android.luxcyberverse.dpdns.org/
  p=$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' infinity-caddy \
      | sed -n 's/^BASIC_AUTH_PASSWORD=//p')
  curl -sS -o /dev/null -w 'public auth=%{http_code}\n' \
    -u "admin:$p" https://android.luxcyberverse.dpdns.org/
  ```
  Expected: `401`, `200`. Never echo `$p`. Response should include
  `Strict-Transport-Security`, `X-Content-Type-Options: nosniff`,
  `X-Frame-Options: DENY`, and must not disclose `Server`/`X-Powered-By`.

## 2. Healthchecks and resource limits

- [ ] All three containers become `healthy`:
  ```bash
  $DOCKER inspect infinity-x-17-gapps ws-scrcpy infinity-caddy \
    --format '{{.Name}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} restarts={{.RestartCount}}'
  ```
  Android checks `sys.boot_completed=1` (`start_period: 180s`), ws-scrcpy
  checks its Node HTTP root, Caddy checks its expected `401`.
- [ ] Limits are applied: Android `2.0` CPUs, `8g`, `4096` pids; ws-scrcpy
  `0.5` CPUs, `256m`, `256` pids; Caddy `0.25` CPUs, `128m`, `256` pids.
  If software rendering feels slow while the host has idle cores, raise the
  Android CPU limit deliberately and note it rather than removing limits
  silently.
- [ ] `docker compose up -d --wait --wait-timeout 360` returns healthy after
      an update; `docker ps` shows no restart loop.

## 3. `/data` backup

Back up **only while the Android container is stopped**; copying a live
`/data` is not crash-consistent. Do not print or copy backup contents outside
root-only storage.

```bash
set -euo pipefail
export DOCKER="sudo docker"
export APP=infinity-x-17-gapps
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
BACKUP_DIR=/var/backups/infinity-x-docked
VOL=$($DOCKER inspect "$APP" --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}')
[ -n "$VOL" ] || { echo "no /data volume on $APP" >&2; exit 1; }
sudo install -d -m 0700 "$BACKUP_DIR"
$DOCKER exec "$APP" sync
$DOCKER stop -t 60 "$APP"
MOUNT=$($DOCKER volume inspect "$VOL" --format '{{.Mountpoint}}')
ARCHIVE="$BACKUP_DIR/$VOL-$STAMP.tar.gz"
sudo tar --numeric-owner --acls --xattrs -C "$MOUNT" -czf "$ARCHIVE" .
sudo chmod 0600 "$ARCHIVE"
sudo sha256sum "$ARCHIVE" | sudo tee "$ARCHIVE.sha256" >/dev/null
sudo chmod 0600 "$ARCHIVE.sha256"
sudo tar -tzf "$ARCHIVE" >/dev/null
$DOCKER start "$APP"
BOOT_WAIT=300 ./verify-adb gapps --strict-host
```

- [ ] Run at least daily during a low-use window; keep 7 daily and 4 weekly
      copies, and copy encrypted backups off-host.
- [ ] Verify the checksum and archive listing; alert if the newest backup is
      older than 26 hours.
- [ ] Schedule a restore drill at least quarterly.
- [ ] For an update, stop and back up `/data`, then deploy the new image
      without starting the old container again.

## 4. `/data` restore

```bash
set -euo pipefail
export DOCKER="sudo docker"
export APP=infinity-x-17-gapps
ARCHIVE=/var/backups/infinity-x-docked/<volume>-<stamp>.tar.gz
sudo sha256sum -c "$ARCHIVE.sha256"
VOL=$($DOCKER inspect "$APP" --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}')
MOUNT=$($DOCKER volume inspect "$VOL" --format '{{.Mountpoint}}')
$DOCKER stop -t 60 "$APP"
sudo find "$MOUNT" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
sudo tar --numeric-owner --acls --xattrs -xzf "$ARCHIVE" -C "$MOUNT"
$DOCKER start "$APP"
BOOT_WAIT=300 ./verify-adb gapps --strict-host
```

- [ ] If restoring after an image change, roll the image back to the version
      that produced the backup before booting; Android may have upgraded
      `/data` schemas under the newer image.
- [ ] Restore is not complete until the full harness passes and the launcher
      is visible in the viewer.

## 5. Update flow

1. [ ] Pick a successful GitHub Actions build and record its immutable tag
       and digest:
   ```bash
   CANDIDATE=17-gapps-<sha>
   $DOCKER pull ghcr.io/hassankhan2608/infinity-x-docked:$CANDIDATE
   $DOCKER image inspect ghcr.io/hassankhan2608/infinity-x-docked:$CANDIDATE \
     --format '{{json .RepoDigests}}'
   ```
2. [ ] Record the rollback image and tag it locally before changing anything:
   ```bash
   OLD_REF=$($DOCKER inspect infinity-x-17-gapps --format '{{.Config.Image}}')
   OLD_IMAGE_ID=$($DOCKER inspect -f '{{.Image}}' infinity-x-17-gapps)
   OLD_DIGEST=$($DOCKER image inspect "$OLD_IMAGE_ID" \
     --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{end}}')
   $DOCKER tag "$OLD_IMAGE_ID" infinity-x-docked:17-gapps-rollback
   printf 'OLD_REF=%s\nOLD_DIGEST=%s\n' "$OLD_REF" "$OLD_DIGEST"
   ```
3. [ ] In a maintenance window, stop and back up `/data` (section 3),
       leaving the container stopped. Confirm the archive checksum.
4. [ ] Pull the new image on the host and recreate:
   ```bash
   $DOCKER compose -f "$COMPOSE" config -q
   $DOCKER compose -f "$COMPOSE" pull infinity-gapps
   $DOCKER compose -f "$COMPOSE" up -d --wait --wait-timeout 360
   ```
   To pin a specific build for reproducibility, change the image line to
   `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps-<sha>@sha256:<digest>`
   (and drop `pull_policy: always`).
5. [ ] Run full verification:
   ```bash
   BOOT_WAIT=300 ./verify-adb gapps --strict-host
   ```
   Check health/restart count, crash buffer zero, public Caddy `401`/auth
   `200`, and ws-scrcpy shows the device.
6. [ ] Soak at least 10 minutes: `docker stats --no-stream`, health stays
       `healthy`, restarts remain `0`, idle CPU settles, crash buffer stays
       empty, and a second `./verify-adb gapps --strict-host` passes.
7. [ ] Record the deployed digest and verification result in
       `docs/verification.txt`. If any gate fails, follow rollback.

## 6. Rollback

1. [ ] Restore the previous image pin in Compose (or the local rollback tag
       without pulling):
   ```bash
   $DOCKER compose -f "$COMPOSE" config -q
   $DOCKER compose -f "$COMPOSE" up -d --wait --wait-timeout 360
   ```
2. [ ] If `/data` was upgraded or verification fails on the old image,
       restore the pre-update archive using section 4 before starting.
       Confirm the running image is the rollback digest, not a re-pulled
       mutable tag:
   ```bash
   $DOCKER inspect infinity-x-17-gapps --format '{{.Config.Image}} {{.Image}}'
   ```
3. [ ] Re-run `BOOT_WAIT=300 ./verify-adb gapps --strict-host` and confirm
       `healthy`, `restarts=0`, crash buffer zero, viewer visibility, and
       Caddy `401`/`200`.

## 7. Monitoring and alerting

- [ ] External HTTP monitor: `GET https://android.luxcyberverse.dpdns.org/`
      every 60s, expect HTTP `401` (up; unauthenticated is correct). Alert
      after 3 failures. Optionally add an authenticated `200` check with
      credentials stored in the monitor's secret store.
- [ ] Docker monitoring for `infinity-x-17-gapps`, `ws-scrcpy`,
      `infinity-caddy`: alert on `unhealthy`, restarting, exited state, or
      restart count increase.
- [ ] Host/container thresholds:
      - Android memory working set > 85% of 8 GiB; pids > 3500 of 4096
        (system_server pthread failure risk).
      - Host root filesystem > 80% used; `/data` volume > 6 GiB or growing
        unexpectedly (baseline about 2 GiB).
      - Sustained Android CPU at the 2-CPU cap / CFS throttling.
      - TCP `127.0.0.1:5557` unreachable from the VPS.
- [ ] Optional crash-buffer alarm (read-only):
  ```bash
  $DOCKER exec ws-scrcpy adb -s infinity-gapps:5555 shell \
    "logcat -b crash -d | grep -v '^--------- beginning of ' | grep -c ."
  ```
  Expected `0`; investigate any nonzero count before clearing.
- [ ] Monitor backup age/checksum failures, TLS certificate expiry, and
      `/var/backups/infinity-x-docked` disk usage.
- [ ] Do not auto-restart on `unhealthy` alone; a booting Android container
      can be `starting` for up to ~180s.

## 8. Log rotation and disk hygiene

- [ ] Compose limits all three services to `json-file`, `max-size: 10m`,
      `max-file: 3`, compressed (~30 MiB per container):
  ```bash
  for c in infinity-x-17-gapps ws-scrcpy infinity-caddy; do
    $DOCKER inspect "$c" --format '{{.Name}} {{json .HostConfig.LogConfig}}'
  done
  ```
- [ ] Keep the same rotation flags in `./run` and manual `docker run` usage.
- [ ] Include `/var/lib/docker/containers` and
      `/var/backups/infinity-x-docked` in disk monitoring.
- [ ] Prune only unused images/containers/volumes under the documented
      retention policy; never prune the `/data` volume or the rollback image
      before the next successful update.
