# Production checklist

Operate from the ARM64 VPS (`ubuntu@100.111.110.89`) unless a step says
workstation. Use `DOCKER="sudo docker"` and the Dokploy Compose path:

```bash
export DOCKER="sudo docker"
export COMPOSE=/etc/dokploy/compose/hobby-android-ckrxkx/code/docker-compose.yml
export APP=infinity-x-17-gapps
export CODE=/etc/dokploy/compose/hobby-android-ckrxkx/code
```

## Release pin and configuration

- [ ] Viewer and proxy images are digest-pinned in `deploy/docker-compose.yml`
      (`ws-scrcpy-plus:0.9.0@sha256:...`, `caddy:2-alpine@sha256:...`).
- [ ] The Caddy Basic Auth password is a mounted file, not an environment
      variable. The `init` service generates it when missing; to choose your own,
      create it on the host first (0600 inside a 0700 dir):
  ```bash
  sudo install -d -m 700 "$CODE/secrets"
  openssl rand -base64 24 | tr -d '\n' | sudo tee "$CODE/secrets/basic_auth_password" >/dev/null
  sudo chmod 600 "$CODE/secrets/basic_auth_password"
  sudo chmod 700 "$CODE" "$CODE/adb" "$CODE/secrets"
  sudo chmod 600 "$CODE/.env"
  ```
  The compose file references `./secrets/basic_auth_password`; `deploy/secrets/`
  and `deploy/adb/` are git-ignored and must never be committed. Rotate by
  overwriting the file and restarting only caddy (`docker restart infinity-caddy`).
  When migrating an existing stack from env-based auth, copy the active password
  into the secret file first (do not invent a new one unless rotating), then
  redeploy; verify caddy `Config.Env` no longer contains `BASIC_AUTH_PASSWORD`
  and the secret file matches the password clients use. A mismatched secret file
  causes 401 while the old container env still works.
- [ ] ADB keys: `init` generates `$CODE/adb/adbkey` and `adbkey.pub` when missing
      and keeps existing ones. It authorizes every `$CODE/adb/*.pub`, so add the
      workstation's `~/.android/adbkey.pub` there as `laptop.pub`. Private keys
      must be owned by root with mode 0600; `init` enforces this for `adbkey`.
- [ ] Root stays disabled in production (`ROOT_DEVICE: "${ROOT_DEVICE:-0}"` in
      Compose, default `0`). To enable Magisk for testing, set `ROOT_DEVICE=1` and
      recreate the container; to remove root, set `ROOT_DEVICE=0` and recreate.
      Add `ROOT_CLEAN=1` once with `ROOT_DEVICE=0` to wipe `/data/adb` Magisk
      state and uninstall `com.topjohnwu.magisk`; cleanup retries across boots
      until the manager package is actually gone. Do not leave `ROOT_DEVICE=1`
      enabled on a remotely exposed instance; root grants are manual in the
      Magisk app and are not a Play Integrity bypass. Confirm default state:
  ```bash
  $DOCKER exec $APP cat /data/misc/infinity-root/status  # enabled=0, provider=none
  $DOCKER exec $APP sh -c 'test -e /sbin/magisk -o -x /system/bin/su'  # expect exit 1
  ```
- [ ] The GApps service tracks `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps`
      with `pull_policy: always` so a redeploy picks up the latest CI build.
      Before each update record the running digest for rollback (section 5). For
      a fully reproducible pin use the short-SHA tag plus digest:
      `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps-<sha>@sha256:<digest>`
      and remove `pull_policy: always`.
- [ ] Compose file passes validation and the Dokploy DB record matches the
      on-disk file when edited outside the UI:
  ```bash
  $DOCKER compose --env-file "$CODE/.env" -f "$COMPOSE" config -q
  md5sum "$COMPOSE"   # must equal md5("composeFile") in Dokploy postgres
  ```
- [ ] Confirm running images, health, restarts and limits:
  ```bash
  $DOCKER inspect infinity-x-17-gapps ws-scrcpy infinity-caddy \
    --format '{{.Name}} image={{.Config.Image}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} restarts={{.RestartCount}} NanoCpus={{.HostConfig.NanoCpus}} Memory={{.HostConfig.Memory}} Pids={{.HostConfig.PidsLimit}}'
  ```
  Expected NanoCPUs: `0`, `500000000`, `250000000` (Android uses `CpuPeriod=20000`,
  `CpuQuota=60000` instead); Memory:
  `8589934592`, `268435456`, `134217728`; PidsLimit: `4096`, `256`, `256`.
  caddy `Config.Env` must not contain `BASIC_AUTH_PASSWORD` (secret mount instead).
- [ ] Keep ADB loopback-only (`127.0.0.1:5557:5555`). Tailnet exposure through
      `tailscale serve --tcp=5557` is optional and tailnet-wide by default;
      restrict it in Tailscale ACLs to an admin device, or disable it with
      `sudo tailscale serve reset` and use `ssh -L 5557:127.0.0.1:5557`.
- [ ] `tailscale serve` must not be Funnel (public). `tailscale funnel status`
      should report nothing enabled.
- [ ] Caddy Basic Auth has no rate limiting in the stock image; consider a
      Traefik `rateLimit` middleware or CrowdSec/fail2ban for the websecure
      router if brute-force exposure matters.

## 1. Post-boot/post-update verification

- [ ] Run the full harness on the VPS with `--strict-host`:
  ```bash
  BOOT_WAIT=300 ./verify-adb gapps --strict-host
  ```
  From a workstation with ADB over an SSH tunnel or tailnet (note
  `--adb-only` and `--strict-host` are mutually exclusive):
  ```bash
  ANDROID_SERIAL=100.111.110.89:5557 ./verify-adb gapps --adb-only
  ```
  A pass has `0 failed`. Device-side checks: ADB authorization;
  `sys.boot_completed=1`; SDK 37 / Android 17; Pixel 11 Pro `grizzly` profile
  (`android-build`, `331444dd6efc`, generic system identity, partition
  fingerprints, description, `sdk_full=37.2`, `ro.vendor.build.svn=18`,
  `ro.board.api_level=202604`,
  `ro.build.ab_update=false`, honest unlocked boot state `orange`/`unlocked`/
  `flash.locked=0`/`veritymode=disabled`, no `appcompat_override`/`realme`
  props); `ro.debuggable=0`, `ro.adb.secure=1`; C2 poolmask/30 Hz;
  SurfaceFlinger and zygote; physical `1080x2410`, `420 dpi`, 30.00 Hz;
  3-button navigation; animation scales `0.0`; blurs off; lock screen
  disabled; trust warning bit `4`; `disable_secure_windows=1` **and**
  `mDisableSecureWindows=true`; lean packages absent or disabled (Markup
  enabled; Aperture disabled; lean disables are re-asserted every boot because
  Telecom re-enables TelecomUi and Play can install extras later);
  GMS/Play Store/GSF/keyboard/WebView/Chrome/Contacts present; `package_verifier_enable=1`,
  `package_verifier_user_consent=1`; Safe Browsing db present (skipped if not
  yet populated); provisioning settings, `max_cached_processes=32`; policy
  rule `30000`; internet TCP and DNS; ADB authentication; compiled ART boot
  image; virtual sensors; `CpuTracker` CPU; Play Store cold launch;
  crash buffer zero; launcher foreground; `artifacts/gapps/display.png`;
  ws-scrcpy visibility; Caddy unauthenticated `401` and authenticated `200`.
  Host checks also require `/data/misc` markers: `infinity-nav-initialized`,
  `infinity-secure-windows-v1`, `infinity-apps-lean-v4`,
  `infinity-trust-warnings-v1`, `infinity-ui-defaults-v1`. The harness reads
  the Caddy password from the container secret `/run/secrets/basic_auth_password`
  (or `CADDY_AUTH` env). Root checks also run under `--adb-only`: default
  `EXPECT_ROOT=0` verifies status/absence/no pending cleanup marker; set
  `EXPECT_ROOT=1` for a root-enabled test volume.
- [ ] Confirm the public endpoint and response headers:
  ```bash
  p=$(sudo cat /etc/dokploy/compose/hobby-android-ckrxkx/code/secrets/basic_auth_password)
  curl -sS -o /dev/null -w 'public noauth=%{http_code}\n' \
    https://android.luxcyberverse.dpdns.org/                  # expect 401
  curl -sS -o /dev/null -w 'public auth=%{http_code}\n' \
    -u "admin:$p" https://android.luxcyberverse.dpdns.org/    # expect 200
  unset p
  ```
  Both 401 and 200 should carry `Strict-Transport-Security`,
  `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`,
  `Referrer-Policy`, `Permissions-Policy`, `Cross-Origin-Opener-Policy`,
  and no `Server`/`Via`/`X-Powered-By` headers. HTTP -> HTTPS redirect works.
- [ ] Read-only Play Protect / integrity posture checks (expected values):
  ```bash
  $DOCKER exec $APP getprop ro.boot.verifiedbootstate       # orange
  $DOCKER exec $APP getprop ro.boot.vbmeta.device_state     # unlocked
  $DOCKER exec $APP getprop ro.boot.veritymode              # disabled
  $DOCKER exec ws-scrcpy adb -s infinity-gapps:5555 shell \
    'settings get global package_verifier_enable; settings get secure package_verifier_user_consent'  # 1 and 1
  $DOCKER exec ws-scrcpy adb -s infinity-gapps:5555 shell \
    'ls /data/data/com.google.android.gms/snet/sbdb | wc -l'
  $DOCKER exec ws-scrcpy adb -s infinity-gapps:5555 shell \
    'logcat -b crash -d | grep -v "^--------- beginning" | grep -c .'  # 0
  ```
  Keymaster is pure software (HIDL 4.1, `libpuresoftkeymasterdevice.so`);
  keystore2 logs `HARDWARE_TYPE_UNAVAILABLE` for RKP. Play Integrity
  `deviceIntegrity` verdicts (`MEETS_BASIC/DEVICE/STRONG_INTEGRITY`) cannot pass
  and must not be claimed. Do not "fix" this by faking boot props or
  attestation. Expected benign log warnings: `Missing required system package:
  com.google.android.as`, `ChimeraUtils ... backup_extension`,
  `SignedPackage ... clouddpc`, `PartnerConfigHelper ... setupwizard.partner`.
- [ ] Optional: Play Store -> Settings -> Play Protect should be opened once
  after sign-in to confirm the scanning toggle is on. Google account sign-in is
  not performed by the harness. If Play Store reports the device as
  uncertified, register the Google Services Framework ID (not
  `settings get secure android_id`) at
  `google.com/android/uncertified`; this only affects install eligibility, not
  Play Integrity verdicts.

## 2. Healthchecks and resource limits

- [ ] All three containers become `healthy` (Android `start_period: 600s`,
  checks every 30s with 5 retries -> allow up to ~750s before treating an
  unhealthy Android container as failed):
  ```bash
  $DOCKER inspect infinity-x-17-gapps ws-scrcpy infinity-caddy \
    --format '{{.Name}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} restarts={{.RestartCount}}'
  ```
  Android checks `sys.boot_completed=1`, ws-scrcpy checks its Node HTTP root,
  Caddy checks an HTTP 200 or 401 response. Warm-footprint boot is ~27-60s;
  a brand-new `/data` volume can take ~60-110s under load.
- [ ] Limits are applied: Android 3 CPUs, `8g`, `4096` pids; ws-scrcpy
  `0.5` CPUs, `256m`, `256` pids; Caddy `0.25` CPUs, `128m`, `256` pids.
  If software rendering feels slow while the host has idle cores, raise the
  Android CPU limit deliberately and note it rather than removing limits.
- [ ] `docker compose up -d --wait --wait-timeout 360` returns healthy after
      an update; `docker ps` shows no restart loop.

## 3. `/data` backup

Back up **only while the Android container is stopped**; copying a live
`/data` is not crash-consistent. Do not print or copy backup contents outside
root-only storage. The archive contains PII (WhatsApp databases), ADB keys and
the keystore database: encrypt before it leaves the host.

```bash
set -euo pipefail
export DOCKER="sudo docker"
export APP=infinity-x-17-gapps
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
BACKUP_DIR=/var/backups/infinity-x-docked
VOL=$($DOCKER inspect "$APP" --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}')
[ -n "$VOL" ] || { echo "no /data volume on $APP" >&2; exit 1; }
sudo install -d -m 0700 "$BACKUP_DIR"
AVAIL_KB=$(df -Pk "$BACKUP_DIR" | awk 'NR==2{print $4}')
[ "$AVAIL_KB" -ge 4194304 ] || { echo "less than 4 GiB free in $BACKUP_DIR" >&2; exit 1; }

MOUNT=$($DOCKER volume inspect "$VOL" --format '{{.Mountpoint}}')
ARCHIVE="$BACKUP_DIR/$VOL-$STAMP.tar.gz"
PARTIAL="$ARCHIVE.partial"
META="$ARCHIVE.meta"

cleanup() {
  rc=$?
  sudo rm -f "$PARTIAL"
  if [ "$rc" -ne 0 ]; then
    $DOCKER start "$APP" >/dev/null || true
  fi
  exit "$rc"
}
trap cleanup EXIT

FINGERPRINT=$($DOCKER exec "$APP" getprop ro.build.fingerprint)
SDK=$($DOCKER exec "$APP" getprop ro.build.version.sdk)
$DOCKER exec "$APP" sync
$DOCKER stop -t 60 "$APP"

{
  printf 'created_utc=%s\n' "$STAMP"
  printf 'volume=%s\n' "$VOL"
  printf 'mount=%s\n' "$MOUNT"
  printf 'image_ref=%s\n' "$($DOCKER inspect -f '{{.Config.Image}}' "$APP")"
  printf 'image_id=%s\n' "$($DOCKER inspect -f '{{.Image}}' "$APP")"
  printf 'repo_digests=%s\n' "$($DOCKER image inspect "$($DOCKER inspect -f '{{.Image}}' "$APP")" --format '{{json .RepoDigests}}')"
  printf 'build_fingerprint=%s\n' "$FINGERPRINT"
  printf 'sdk=%s\n' "$SDK"
  printf 'tar_flags=--numeric-owner --acls --xattrs --one-file-system -czf\n'
} | sudo tee "$META" >/dev/null
sudo chmod 0600 "$META"

sudo tar --numeric-owner --acls --xattrs --one-file-system \
  -C "$MOUNT" -czf "$PARTIAL" .
sudo chmod 0600 "$PARTIAL"
sudo mv "$PARTIAL" "$ARCHIVE"

(cd "$BACKUP_DIR" && sudo sha256sum "$(basename "$ARCHIVE")") \
  | sudo tee "$ARCHIVE.sha256" >/dev/null
sudo chmod 0600 "$ARCHIVE.sha256"
sudo tar -tzf "$ARCHIVE" >/dev/null

$DOCKER start "$APP"
trap - EXIT
BOOT_WAIT=300 ./verify-adb gapps --strict-host
```

- [ ] Encrypt and copy offsite (different host/object storage), e.g. with `age`:
  ```bash
  sudo age -r "$AGE_RECIPIENT" "$ARCHIVE" | sudo tee "$ARCHIVE.age" >/dev/null
  sudo sha256sum "$ARCHIVE.age" | sudo tee "$ARCHIVE.age.sha256" >/dev/null
  ```
  Keep the private identity off-box; test decrypting a copy before relying on it.
  Note: `system/packages.xml` in the archive is ABX binary, not XML — do not
  parse it as XML.
- [ ] Run at least daily via a `flock`-guarded systemd timer/cron in a low-use
  window; keep 7 daily + 4 weekly copies; prune old archives only after the new
  one passes `sha256sum -c` and `tar -tzf`.
- [ ] Alert if newest archive is older than 26 hours, checksum fails, or the
  backup job/timer fails. The pre-restore archive records `image_id` /
  `build_fingerprint` in `.meta`.
- [ ] Schedule a staged restore drill at least quarterly.
- [ ] For an update, stop and back up `/data`, then deploy the new image
  without starting the old container again.

## 4. `/data` restore (staged, reversible)

```bash
set -euo pipefail
export DOCKER="sudo docker"
export APP=infinity-x-17-gapps
ARCHIVE=/var/backups/infinity-x-docked/<volume>-<stamp>.tar.gz
VOL=$($DOCKER inspect "$APP" --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}')
[ -n "$VOL" ] || { echo "no /data volume on $APP" >&2; exit 1; }
MOUNT=$($DOCKER volume inspect "$VOL" --format '{{.Mountpoint}}')
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
STAGE="$(dirname "$MOUNT")/.restore-$(basename "$MOUNT")-$STAMP"
SAVED="$MOUNT.pre-restore-$STAMP"

# 1. Verify archive and metadata BEFORE touching anything.
(cd "$(dirname "$ARCHIVE")" && sudo sha256sum -c "$(basename "$ARCHIVE").sha256")
sudo cat "$ARCHIVE.meta" 2>/dev/null || echo "WARN: no .meta; restore is unverified schema"
sudo tar -tzf "$ARCHIVE" >/dev/null
[ ! -e "$STAGE" ] && sudo install -d -m 0700 "$STAGE"

# 2. Extract into a staging dir and validate expected entries.
sudo tar --numeric-owner --acls --xattrs -xzf "$ARCHIVE" -C "$STAGE"
for f in \
  system/packages.xml \
  data/com.whatsapp/databases/msgstore.db \
  misc/adb/adb_keys; do
  sudo test -f "$STAGE/$f" || { echo "missing $f in archive" >&2; exit 1; }
done

# 3. Swap atomically with the container stopped; keep the previous volume dir.
$DOCKER stop -t 60 "$APP"
if [ -n "$($DOCKER ps -q --filter volume="$VOL")" ]; then
  echo "volume $VOL is still mounted by another running container" >&2
  $DOCKER start "$APP" >/dev/null || true
  exit 1
fi
sudo mv "$MOUNT" "$SAVED"
sudo mv "$STAGE" "$MOUNT"
$DOCKER start "$APP"
BOOT_WAIT=300 ./verify-adb gapps --strict-host
```

- [ ] If verification fails, roll back the pre-restore directory:
  ```bash
  $DOCKER stop -t 60 "$APP"
  sudo mv "$MOUNT" "$MOUNT.failed-$STAMP"
  sudo mv "$SAVED" "$MOUNT"
  $DOCKER start "$APP"
  BOOT_WAIT=300 ./verify-adb gapps --strict-host
  ```
- [ ] Keep `$SAVED` until the next successful backup. Restore is not complete
  until the full harness passes and the launcher is visible in the viewer.
- [ ] If restoring across an image change, check `.meta` `image_id` /
  `build_fingerprint`; Android may run `/data` migrations under the newer image.
  The live markers (`infinity-apps-lean-v4`, `infinity-ui-defaults-v1`, etc.)
  are reapplied by `infinity-net.sh` on boot if absent.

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
   $DOCKER compose --env-file "$CODE/.env" -f "$COMPOSE" config -q
   $DOCKER compose --env-file "$CODE/.env" -f "$COMPOSE" pull infinity-gapps
   $DOCKER compose --env-file "$CODE/.env" -f "$COMPOSE" up -d --wait --wait-timeout 900
   ```
   To pin a specific build for reproducibility, change the image line to
   `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps-<sha>@sha256:<digest>`
   (and drop `pull_policy: always`).
5. [ ] Run full verification:
   ```bash
   BOOT_WAIT=300 ./verify-adb gapps --strict-host
   ```
   Check health/restart count, crash buffer zero, public Caddy 401/auth 200,
   and ws-scrcpy shows the device.
6. [ ] Soak at least 10 minutes: `docker stats --no-stream`, health stays
       `healthy`, restarts remain `0`, idle CPU settles, crash buffer stays
       empty, and a second `./verify-adb gapps --strict-host` passes.
7. [ ] Record the deployed digest and verification result in
       `docs/verification.txt`. If any gate fails, follow rollback.

## 6. Rollback

1. [ ] Restore the previous image pin in Compose (or use the local rollback tag
       without pulling: set `image: infinity-x-docked:17-gapps-rollback` and
       remove `pull_policy: always`, since the tag is not in any registry):
   ```bash
   $DOCKER compose --env-file "$CODE/.env" -f "$COMPOSE" config -q
   $DOCKER compose --env-file "$CODE/.env" -f "$COMPOSE" up -d --wait --wait-timeout 360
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
      - Android memory working set > 85% of 8 GiB; pids > 3500 of 4096.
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
      can be `starting` for up to ~600s (allow ~750s before alerting).

## 8. Log rotation and disk hygiene

- [ ] Compose limits all three services to `json-file`, `max-size: 10m`,
      `max-file: 3`, compressed (~30 MiB per container):
  ```bash
  for c in infinity-x-17-gapps ws-scrcpy infinity-caddy; do
    $DOCKER inspect "$c" --format '{{.Name}} {{json .HostConfig.LogConfig}}'
  done
  ```
- [ ] Keep the same rotation flags in `./run` and manual `docker run` usage.
- [ ] Traefik's access log (`/etc/dokploy/traefik/dynamic/access.log`) is
      host-wide and contains client IPs/URLs; keep it `0600` and rotate with
      logrotate (`copytruncate`, `create 600 root root`).
- [ ] Consider a default `json-file` log-opts policy in
      `/etc/docker/daemon.json` for other containers (requires dockerd restart).
- [ ] Include `/var/lib/docker/containers` and
      `/var/backups/infinity-x-docked` in disk monitoring.
- [ ] Prune only unused images/containers/volumes under the documented
      retention policy; never prune the `/data` volume or the rollback image
      before the next successful update.

## 9. Residual security posture

- The Android container is **privileged** by design (binderfs, loop/overlayfs,
  device-mapper). Host block devices like `/dev/sda1` are visible inside it, so
  root in the guest equals root on the host. Run it on an isolated host/VM when
  possible, keep ADB keys private, and restrict tailnet access to ADB.
- Other services on the same VPS (MongoDB, Redis, Dokploy, Checkmate, etc.)
  publish host ports independently of this stack; audit their bind addresses
  (`ss -lntp`) and the OCI firewall separately.
- Traefik's insecure API (`api.insecure: true`) is reachable from containers on
  `dokploy-network`, including `infinity-caddy`; do not relax basic auth and
  avoid attaching extra internet-facing containers to that network.
- Do not commit or print `.env`, `adb/adbkey`, `secrets/basic_auth_password`,
  or backup archives. The public repo contains no keys or secrets.
