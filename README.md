# Infinity-X-Docked

Infinity-X 4.3 (Android 17 QPR0, ARM64) as a Docker container image in the Redroid style
for ARM64 Linux hosts. Built from the official
[Infinity-X 4.3 GSI](https://github.com/Doze-off/ProjectInfinity-X_gsi/releases/tag/2026-12-05)
with the Redroid/Holtdroid container userspace and compatibility fixes.

Two images:

| Image | Contents | ADB test port |
|---|---|---|
| `ghcr.io/hassankhan2608/infinity-x-docked:17-vanilla` | Infinity-X without Google apps | `127.0.0.1:5556` |
| `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps` | Infinity-X with GApps | `127.0.0.1:5557` |

The test profile reports a Pixel 11 Pro model, product/vendor fingerprint
`google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys` and the Android 17
generic system fingerprint
`google/generic_system_google/generic:17/CP4A.261205.008.B2/16937301:user/release-keys`.
It is **software profile data**, not a Pixel device, vendor partition, or hardware-backed
attestation. The bootloader state is reported honestly as unlocked/unverified (`orange`).

## Host requirements

- ARM64 Linux (tested on Ubuntu 24.04, Oracle kernel `7.0.0-1020-oracle`).
- Docker with a privileged container (Android mounts its own file systems inside).
- Host `binder_linux` module loaded with devices. Load it once per boot:
  ```bash
  sudo modprobe binder_linux devices="binder,hwbinder,vndbinder"
  ```
- About 4 GiB RAM for vanilla or 8 GiB for GApps and 3 CPUs. Override with `CPUS=`, `MEMORY=`;
  the process limit is 4096 because GApps needs more than 2000 processes/threads.
- ADB public key (`~/.android/adbkey.pub`); the helper mounts it read-only and the container
  copies it into `/data/misc/adb/adb_keys`. The file may list several keys, one per line. Any
  other client must be approved on the device screen. Starting the container with a key file
  replaces the whole list, so add a client's key to the file to keep it.
- **Do not publish ADB on a public interface.**

The kernel must expose `/dev/binderfs` support. Android's `netd` also needs the legacy iptables
modules; without them it restarts forever and Android never finishes booting. Load them at every
host boot, together with binder:

```bash
printf '%s\n' binder_linux ip{,6}table_{filter,mangle,nat,raw} ip{,6}t_REJECT \
  xt_{addrtype,bpf,comment,connmark,conntrack,limit,mark,NFLOG,owner,policy,quota,state,tcpudp,TCPMSS,u32} |
  sudo tee /etc/modules-load.d/infinity-x.conf
echo 'options binder_linux devices=binder,hwbinder,vndbinder' | sudo tee /etc/modprobe.d/infinity-x.conf
sudo systemctl restart systemd-modules-load
```

The Compose stack below does this module setup itself.

The container entrypoint creates its own binderfs, loop-device nodes and `device-mapper` node, so
it does not need host Redroid devices or mounts.

## Run

### Compose: Android, browser viewer and password proxy

Needs only Docker with Compose 2.23.1 or newer on the ARM64 host:

```bash
cd deploy
docker compose up -d
docker compose exec caddy cat /run/secrets/basic_auth_password   # user: admin
```

Open `http://127.0.0.1:8000` on the host, or tunnel it with
`ssh -N -L 8000:127.0.0.1:8000 user@host`. For public access, put an HTTPS reverse proxy in front
of that port.

Two one-shot services prepare everything and are safe to repeat:

- `host-setup` loads the kernel modules with the host's `modprobe` and writes
  `/etc/modules-load.d/infinity-x.conf` and `/etc/modprobe.d/infinity-x.conf` if they do not exist,
  so the modules return after a reboot. It is privileged, like the Android container.
- `init` creates the ADB key (`deploy/adb/`) and a random web password (`deploy/secrets/`) if they
  do not exist, and authorizes every `deploy/adb/*.pub` in Android. To allow your own computer,
  copy its `~/.android/adbkey.pub` to `deploy/adb/laptop.pub` and run `docker compose up -d` again.

### Single container

```bash
# From the project directory, on the ARM64 host (or copy the scripts/images there):
cp ~/.android/adbkey.pub ./adbkey.pub
ADB_PUBLIC_KEY=$PWD/adbkey.pub ./run vanilla
# or: ADB_PUBLIC_KEY=$PWD/adbkey.pub ./run gapps
```

`run` uses a locally built image, or pulls the published one when there is none (`IMAGE=`
selects another). It starts a container named `infinity-x-17-vanilla` or `infinity-x-17-gapps`, publishes
ADB only on `127.0.0.1:5556` / `127.0.0.1:5557`, and uses the persistent volume
`infinity-x-17-<flavor>-data`.

From a workstation, tunnel the loopback port over SSH (or use Tailscale if configured):

```bash
ssh -N -L 5556:127.0.0.1:5556 ubuntu@100.111.110.89
adb connect 127.0.0.1:5556
adb -s 127.0.0.1:5556 shell getprop sys.boot_completed   # 1
```

The same works for GApps on `5557`.

Container environment variables (`INFINITY_*`; legacy `REDROID_*` names still work):

| Variable | Default | Meaning |
|---|---|---|
| `INFINITY_GPU_MODE` | `guest` | `guest` = ANGLE/SwiftShader; `host`/`auto` only with a virgl-capable GPU |
| `INFINITY_GPU_NODE` | unset | DRM render node for host mode |
| `INFINITY_WIDTH` / `INFINITY_HEIGHT` | `1080` / `2410` | Pixel 11 Pro default render mode |
| `INFINITY_DPI` | `420` | Display density |
| `INFINITY_FPS` | `30` | Refresh rate; 30 avoids SwiftShader frame drops on CPU |
| `INFINITY_RENDER_THREADS` | `2` | Software-render workers per app. Keep it below the CPU limit so the UI stays responsive |
| `ROOT_DEVICE` | `0` | `1` activates the bundled latest container-compatible Magisk root layer (v31.1 at build time); `0` leaves root disabled |
| `ROOT_CLEAN` | `0` | with `ROOT_DEVICE=0`: remove persistent Magisk state and uninstall the manager package |

The vendor hooks still read `androidboot.redroid_*` boot arguments and
`ro.boot.redroid_gpu_mode`; those internal names are not renamed.

To run without the helper:

```bash
docker run -d --name infinity-x-17-gapps --restart unless-stopped \
  --log-driver json-file --log-opt max-size=10m --log-opt max-file=3 --log-opt compress=true \
  --privileged --cpu-period 20000 --cpu-quota 60000 --memory 8g --pids-limit 4096 \
  -p 127.0.0.1:5557:5555 -v infinity-x-17-gapps-data:/data \
  -v /dev/null:/dev/kmsg \
  -v "$HOME/.android/adbkey.pub:/adb_keys.pub:ro" \
  ghcr.io/hassankhan2608/infinity-x-docked:17-gapps
```

## GitHub Actions and GHCR

`.github/workflows/build-images.yml` builds both ARM64 images on GitHub's `ubuntu-24.04-arm`
runner (pushes to `main` and manual dispatch) and pushes `:17-vanilla`/`:17-gapps` plus
short-commit tags `:17-<flavor>-<sha>` using `GITHUB_TOKEN`. The workflow frees runner disk
space, installs the build dependencies, and runs the two variants as a parallel matrix. Each
image is booted on a fresh volume, checked and restarted by `boot-test` before it is published.
Pull requests do the same without publishing. `INFINITY_QEMU_TOOLS=0` skips the
QEMU tools download; the image is exported on the host with loop/overlayfs, not QEMU.
The repository must remain public for free standard ARM64 GitHub-hosted runners.

## Dokploy

The live VPS (`luxcyberverse`) deploys the GApps-only stack in the Dokploy Compose app
`Android` (`hobby-android-ckrxkx`) at
`/etc/dokploy/compose/hobby-android-ckrxkx/code/docker-compose.yml`. It is
`deploy/docker-compose.yml` plus `deploy/docker-compose.dokploy.yml`, which holds only the
Dokploy network, labels, domain and root setting. Dokploy takes one file; merge them with the
command below. Keep `-p`: the output contains the volume name, and a different project name
starts Android on a new, empty volume.

```bash
docker compose -p hobby-android-ckrxkx \
  -f deploy/docker-compose.yml -f deploy/docker-compose.dokploy.yml \
  config --no-interpolate --no-path-resolution
```

Services:

- `infinity-gapps` (`infinity-x-17-gapps`) — `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps`,
  `pull_policy: always`, 3 CPUs / 8 GiB / 4096 pids, loopback ADB `127.0.0.1:5557:5555`,
  healthcheck `sys.boot_completed=1`
- `ws-scrcpy` — viewer for the GApps device (`ADB_CONNECT=infinity-gapps:5555`), digest-pinned
  `ws-scrcpy-plus:0.9.0`, 0.5 CPU / 256 MiB, no-new-privileges, cap-drop ALL
- `caddy` (`infinity-caddy`) — basic-auth proxy for `https://android.luxcyberverse.dpdns.org`,
  digest-pinned `caddy:2-alpine`, 0.25 CPU / 128 MiB, HSTS/nosniff/frame headers, request body
  limit, server header hidden, admin API off. The Basic Auth password comes from
  `./secrets/basic_auth_password` (0600, git-ignored), never an environment variable; `init`
  generates it when missing.

Networks are split: `adbnet` carries Android ↔ viewer only; `webnet` carries viewer ↔ Caddy;
Caddy joins `dokploy-network` for Traefik. Caddy therefore cannot reach Android ADB.

The GApps service uses the Pixel 11 Pro stock default render mode: `1080x2410`, `420 dpi`,
**30 Hz**, `gpu_mode=guest` → ANGLE/SwiftShader Vulkan, and Holtdroid's Codec2 `poolmask=327680`.
Keep the Dokploy Compose file and the Compose DB record in sync when editing this YAML.
See [docs/production-checklist.md](docs/production-checklist.md) for backup/restore, update,
rollback and monitoring runbooks.

## Build from source

Requirements: ARM64 build host, `curl`, `xz`, `unzip`, `debugfs`, `e2fsprogs`, `python3`,
`patchelf`, `zstd`, `busybox-static`, `Docker`, `java` (OpenJDK 17 runtime), and the host
`binder_linux` module. `qemu-system-arm` is needed only for the optional `probe` helper
(`INFINITY_QEMU_TOOLS=0` skips downloading it).

```bash
./prepare vanilla          # downloads/checksum official GSI + build tools
./assemble vanilla         # expands signed APEX payloads, applies container fixes
./package vanilla          # loop/overlayfs export, strips unused files, docker import
./prepare gapps && ./assemble gapps && ./package gapps
```

Vanilla and GApps have separate artifacts workspaces and separate `/data` volumes. The official
release checksums are pinned in `variant`. `assemble` reuses `expanded.img` only while its
recorded GSI digest matches.

### What the image does

- Starts from the official Infinity-X 4.3 GSI, materializes its `shared_blocks` deduplication so
  filesystem patches cannot overwrite blocks shared with other files, extracts the signed inner
  APEX payloads so APEX activation does not require Android SELinux labels on the host kernel,
  and re-signs nothing.
- Uses Redroid's Android 16 Binder/servicemanager bootstrap libraries where Android 17 expects a
  container-compatible Binder environment, and keeps Android 17 Keystore with a private Redroid
  Binder transport (`/system/lib64/infinity-init` and `/system/lib64/infinity-keystore` rpath
  closure).
- Includes Holtdroid's `libholtdroid_ashmem.so` shim and graphics service definitions for mainline
  kernels without ashmem.
- Installs `infinity-c2.sh` as `/vendor/bin/infinity-c2.sh` (patched into `redroid.c2.rc`). With
  guest rendering and `/dev/dma_heap/system` it sets `debug.stagefright.c2-poolmask=327680` so
  the software H.264 encoder used by scrcpy works without Redroid's BLOB pool.
- Adds the Redroid optional-kernel-config fix (`libvintf.so` and `libandroid_runtime.so`) so
  `MemInfoReader.getKernelUsedSizeKb()` does not abort when the host has no `/proc/config.gz`.
 - Removes Android init commands that write host-wide kernel/sysrq/power settings and masks
   `/proc/sysrq-trigger` inside the container. `patch-profile.sh` also sets `sys.use_memfd=true`
   system-side (Android 17 treats it as a system-restricted property).
- Installs `infinity-entrypoint`, which mounts a fresh binderfs (failing clearly if the host
  `binder_linux` module is missing), creates `/dev/loop-control` and loop block nodes `0-1023` in
  four parallel workers plus `device-mapper`, links Binder devices, installs `/adb_keys.pub`,
  binds `/dev/kmsg` to `/dev/null`, adds `ro.hw_timeout_multiplier=2` for slow software-rendered
  watchdog margins, and execs `/init`. The loop range matters: loop-device numbers are
  host-global, and fresh containers fail if apexd picks a number above 127.
- Installs a small `infinity-net` init service. It first installs the `eth0` policy rule 30000
  (with retry; `netd` leaves unmarked traffic on the unreachable rule, breaking adbd/port
  forwarding), then applies tuning:
  - `device_config override activity_manager max_cached_processes 32` (Android sees the host's
    RAM rather than the cgroup limit; the Android 17 default of 1024 cached processes could grow
    until the container is OOM-killed)
  - `adb_allowed_connection_time=0`: Android otherwise forgets ADB keys unused for 7 days
  - On a fresh data volume: 3-button navigation, animation scales `0.0`, window blurs disabled,
    lock screen disabled, display kept awake (`screen_off_timeout` max), Lineage Trust SELinux
    warning cleared (marker `/data/misc/infinity-nav-initialized` and
    `/data/misc/infinity-trust-warnings-v1`)
   - `disable_secure_windows=1` once per data volume (`/data/misc/infinity-secure-windows-v1`)
   - On GApps: marks first boot provisioned, disables the GMS Setup Wizard and returns to the
     launcher so the headless container is ready over ADB; selects Gboard as the default IME
     (Setup Wizard normally does this); sets stock verifier defaults
     (`package_verifier_enable=1`, `package_verifier_user_consent=1`)
   - Lean app list once per data volume (`/data/misc/infinity-apps-lean-v4`); see below
   - Every boot: reports a deterministic charging battery (100%, no `?` icon — the container
     has no battery) and keeps the display awake
   - Once per data volume (`/data/misc/infinity-ui-defaults-v1`): timezone Asia/Kolkata with
     manual timezone (`auto_time_zone=0`, no NITZ exists), manual brightness 180,
     screensaver-on-sleep/dock off, lock-screen sounds off, taskbar education dismissed
   - The entrypoint creates `/data/misc/adb/adb_keys` as `system:shell` mode `0640`
     (adbd runs as `shell`).
- The GApps image removes the optional Astrea package
  (`DeviceIntelligenceNetworkPrebuiltAstrea`) because it references
  `android.system.virtualmachine.VirtualMachineDescriptor`, which this Android 17 GSI does not
  ship; leaving it installed caused a crash loop and system_server restarts during first boot.
- On first boot `infinity-net.sh` disables non-essential user-facing apps and Google background
  extras once per data volume (marker `/data/misc/infinity-apps-lean-v4`). Both images disable:
  Dialer, Messages, InCall UI, cell-broadcast UI, WAP push, BIP print service, MusicFX, Easter
  egg, basic/photo screensavers, live wallpaper picker, wallpaper backup, print spooler,
  Bluetooth MIDI, SIM app dialog, SIM Toolkit, device diagnostics, dynamic system updates and
  Aperture (no camera hardware exists). GApps also disables: Google app
  (`com.google.android.googlequicksearchbox`), Turbo/Device Health, Settings Intelligence,
  Android Auto, Restore, Work DPC, Flipendo (Extreme Battery Saver), location history, config
  updater, partner setup, AI/emoji wallpapers, Magic Portrait, NFC tag, Android System
  Intelligence, Digital Wellbeing, Setup Wizard + its search selector (APKs stripped too),
  print recommendation,
  Aperture Lens launcher, wallpaper effects, TalkBack, Switch Access and the Play auto-install
   config. Play Store installs its Play Auto Install config shortly after first boot; the
   script catches and disables it once it appears. **Screenshot markup
   (`com.google.android.markup`) stays enabled for screenshot
  editing.** Most of these APKs are also removed from the image, so their `pm disable-user`
  calls are no-ops; remaining installed-but-disabled ones can be restored with
  `pm enable --user 0 <pkg>`. Core telephony services remain running but idle. GMS, Play Store,
  GSF, Chrome, Gboard, Launcher, Contacts, Clock and Calculator remain available. GApps also
  sets stock verifier defaults (`package_verifier_enable=1`,
  `package_verifier_user_consent=1`); Play Protect scanning is active through GMS/Play Store
  once signed in. Disabled/stripped Google extras produce benign `RoleControllerServiceImpl` /
  partner-provider / launcher `WINDOW_OVERLAY` / `Missing required system package:
  com.google.android.as` log warnings. `com.google.android.flipendo` is Extreme Battery Saver,
  not Play Protect.
- `package` loop-mounts `expanded.img` read-only with a host overlayfs upper layer, extracts the
  container overlay from `ram/port.tar`, removes over 1.4 GB of unused files (image 4.28 GB →
  ~2.8 GB) and streams `docker import` — no QEMU boot needed. Stripped: unused VNDK APEXes
  v28–v34 (linker config has no `/apex/com.android.vndk.v*` search path), the APK directories
  of the disabled apps above, service/UI extras (SystemUIClocks-*, OmniJaws, GameSpace,
  ColumbusService, LMOFreeform/Sidebar, AxThemeStore, AxQuickLook, BatteryStatsViewer,
  ImsStack, ImsMediaService, QualifiedNetworksService, Iwlan, MtkInCallService, QcRilAm),
  `vim`/`terminfo`, disabled Google offline speech models (`product/usr/srec`), `FaceUnlock`,
  `bootanimation.zip`, emoji-style fonts, non-default ringtones/notifications/alarms, optional
  clock/font RROs and treble overlays for physical devices that this fixed grizzly/redroid
  target never uses. The clang runtime libs must stay: libinput.so and
  libstagefright_wfd.so have a DT_NEEDED on libclang_rt.ubsan_standalone-aarch64-android.so.
  **Stripped packages cannot be restored with `pm enable`**; remove the path from the `strip`
  list in `package` and rebuild if you need one.
- Patches `/system/framework/services.jar` with `patch-services.py` (baksmali/smali, needs `java`):
  - Infinity-X's Android 17 build compiles out `MONITOR_CPU_USAGE`, leaving `mLastCpuTime` at 0.
    After host uptime passes ~74.57 h, `AppProfiler$ProcessCpuThread` (`CpuTracker` in
    `system_server`) spins at 100% of a core. The patch sets `mLastCpuTime` in
    `updateCpuStatsNow()` so the thread sleeps normally.
  - `WindowManagerService$SettingsObserver.updateDisableSecureWindows()` returns early unless
    `ro.debuggable=1`, so `Settings.Secure.disable_secure_windows` is ignored on a user build
    and `FLAG_SECURE` windows (WhatsApp two-step PIN, Google sign-in, Chrome incognito,
    lock-screen PIN setup) render black in screenshots and scrcpy, keyboard included. The patch
    drops that gate and `infinity-net.sh` enables the setting by default; `ro.debuggable` stays
    `0`. Trade-off: secure content is capturable by anything holding screen capture (ADB, the
    viewer behind its auth). Restore secure windows with
    `settings put secure disable_secure_windows 0`; it then persists.
- Patches every system/product/system_ext/vendor/odm/vendor_dlkm/odm_dlkm `build.prop` with
  `patch-profile.sh` for a consistent Pixel 11 Pro / `grizzly` / Android 17 build profile
  (`CP4A.261205.008.B2`, incremental `16937301`, SPL `2026-12-05`, partition dates, UUID,
  `sdk_full=37.2`, `ro.board.api_level=202604`, `ro.vendor.build.svn=18`,
  `ro.build.ab_update=false`). It declares no media performance class: rendering is in software.
- Removes `phh-device-props.sh` from `vndk.rc` so `ro.product.system.*` keeps the stock generic
  system identity (`generic` / `generic_system_google` / `Generic System`), and patches
  `phh-on-boot.sh` so it no longer overwrites `ro.build.user`/`ro.build.host` with wrong values.
  It also stops re-asserting a fake locked/verified boot and reports the real state
  (`ro.boot.verifiedbootstate=orange`, `vbmeta.device_state=unlocked`, `flash.locked=0`,
  `veritymode=disabled`); `ro.appcompat_override.*` and `ro.boot.realme.lockstate` are removed.
- Marks unsupported virtual hardware features unavailable (fingerprint, face, camera, camera.any)
  and enables authenticated ADB on TCP 5555 (published only on loopback). The GSI's `adbd` accepts
  every client regardless of `ro.adb.secure`; `patch-adbd.py` turns the key check back on.
- Lets Android compile its boot image and `system_server` on the first boot, which therefore takes
  longer. The device never sleeps, so `infinity-dexopt` runs the app optimization job daily.

## Verification

`verify-adb` is a full harness. Run it on the host with Docker checks, or from a workstation
over ADB only:

```bash
BOOT_WAIT=300 ./verify-adb gapps --strict-host      # on the VPS
ANDROID_SERIAL=100.111.110.89:5557 ./verify-adb gapps --adb-only   # workstation over tailnet
./verify-adb vanilla --adb-only                     # via tunnel 127.0.0.1:5556
```

 It checks ADB authorization and boot; Pixel 11 Pro profile props (`android-build`,
 `331444dd6efc`, generic system identity, description, partition fingerprints, `sdk_full`,
 `ro.vendor.build.svn`, `api_level`, `ab_update`,
 honest unlocked boot state `orange`/`unlocked`/`flash.locked=0`/`veritymode=disabled`); SDK 37;
 `ro.debuggable=0`; C2 poolmask and 30 Hz; SurfaceFlinger and zygote; display size/density/active
 mode; 3-button nav; animation scales, blurs, lock screen, trust warnings;
 `disable_secure_windows=1` **and** `mDisableSecureWindows=true`; lean packages absent or
 disabled and Markup enabled; GMS/Play Store/GSF/keyboard/WebView/Chrome/Contacts present;
 verifier settings and Safe Browsing db; provisioning settings, `max_cached_processes=32` and
 `/data/misc` markers (`infinity-nav-initialized`, `infinity-secure-windows-v1`,
 `infinity-apps-lean-v4`, `infinity-trust-warnings-v1`, `infinity-ui-defaults-v1`); policy rule
 30000, internet TCP and DNS; ADB authentication; compiled boot image; virtual sensors; `CpuTracker` CPU; Play Store cold launch to foreground; crash buffer
 zero; launcher foreground and PNG screenshot; Magisk root state (`EXPECT_ROOT=0` default asserts
 root inactive: status `enabled=0`/`provider=none`, `/sbin/magisk` and `/system/bin/su` absent, no
 pending cleanup marker, while a manager left from a previous root volume is allowed; `EXPECT_ROOT=1`
 asserts manager, `/sbin/magisk`, executable `/system/bin/su`, running `magiskd`, version query,
 status `enabled=1`/`provider=magisk`, and no pending cleanup marker); ws-scrcpy visibility; Caddy `401` and
 authenticated `200` (password read from the container secret, or `CADDY_AUTH`). It exits
 non-zero on any failure. `--adb-only` and `--strict-host` are mutually exclusive; host checks
 are skipped on a workstation without Docker/containers.

`docs/root-cause-and-fixes.md` records the debugging history; `docs/verification.txt` the run
log; `docs/production-checklist.md` the backup/restore, update, rollback and monitoring steps.

## Limits and security

- Requires `--privileged`: a container shares the host kernel. Run untrusted images on a
   disposable host; never expose ADB to the internet.
- **Root is opt-in and off by default.** The image ships an inert layer for the latest
  container-compatible Magisk release resolved at build time (v31.1 at the time of writing; the
  image label and `version.env` record the actual version). It lives at
  `/system/etc/infinity-root/magisk`; when `ROOT_DEVICE=1` the entrypoint activates it and
  appends the container/direct-system init actions to `/system/etc/init/bootanim.rc`. The manager
  package (`com.topjohnwu.magisk`) is installed after boot; grant root manually in the app.
  Removing `ROOT_DEVICE` (default `0`) and recreating the container disables root (no Magisk
  daemon, `/sbin/magisk`, or `su`), but `/data/adb` and the manager app remain on the persistent
  volume so re-enabling restores modules/grants. Set `ROOT_DEVICE=0` with `ROOT_CLEAN=1` once
  to wipe Magisk state and uninstall the manager package (retried across boots until the package
  is gone; a repackaged/hidden Magisk manager under another package name must be uninstalled
  manually). Root access is a development/test
  feature and does not provide Play Integrity verdicts. Only Magisk is supported in this
  milestone; kernel providers (SukiSU, BakaSU, KernelSU, KernelSU Next) and SUSFS need a
  compatible host kernel and are deferred. **Deferred scope:** this build targets one pinned
  GSI (Infinity-X 4.3, Android 17, 2026-12-05, vanilla/GApps); other GSIs such as DerpFest,
  crDroid or Lunaris, Android 16 bases, and per-ROM patch profiles are not supported yet.
- The image is an ARM64 Android GSI adapted to the Redroid container layer. It is **not Play
  Protect certified** and will never receive Play Integrity `deviceIntegrity` verdicts:
  `MEETS_DEVICE_INTEGRITY`/`MEETS_STRONG_INTEGRITY` require hardware-backed proof of a locked
  bootloader and certified image, and `MEETS_BASIC_INTEGRITY` is also expected to fail with an
  unlocked, verity-disabled container/patched system. Boot state is honest: verified boot
  `orange`, `vbmeta.device_state=unlocked`, `flash.locked=0`, `veritymode=disabled`. Attestation
  is served by the pure-software HIDL 4.1 keymaster (`libpuresoftkeymasterdevice.so`; RKP logs
  `HARDWARE_TYPE_UNAVAILABLE`); no TEE/StrongBox exists. GMS, GSF and Play Store work,
  Play Store unauthenticated launch and sign-in UI work, DroidGuard and Safe Browsing run, and
  Play Protect scanning is available through GMS/Play Store after sign-in; an actual malicious
  app scan is not part of verification. "Uncertified device" prompts can be resolved with
  Google's uncertified-device registration (`google.com/android/uncertified`, using the
  Google Services Framework ID, not `settings get secure android_id`), which affects install
  eligibility only. The
  Pixel model/fingerprint is a compatibility test profile only.
- Sensors are virtual: `sensors/` builds an AIDL sensors HAL (accelerometer, gyroscope,
  magnetometer, barometer, light, proximity, step counter/detector,
  significant motion). There is no hardware behind it, so values are static: the device looks
  motionless and the step counter stays at 0. Nothing simulates walking; apps that need real
  steps must get them from a real source.
- No camera, modem/telephony hardware, fingerprint hardware, Bluetooth/Wi-Fi HAL or
  Widevine L1/L3 DRM keys are included; the only DRM piece is a legacy HIDL ClearKey plugin with
  no active DRM HAL. There is no TTS engine; install Speech Services by Google
  (`com.google.android.tts`) from the Play Store after sign-in for text-to-speech. Calls/SMS/
  printing/Google Lens/Assistant are intentionally unavailable (Dialer, Messaging, Print
  spooler, Velvet and Aperture Lens launcher are not present). Aperture stays installed but is
  disabled by default because no camera devices exist.
- The Android container is privileged: guest root can access host block devices, so treat the
  VPS as single-tenant or isolate Android on its own host. Keep ADB keys private and restrict
  tailnet access (`tailscale serve --tcp=5557` is tailnet-wide until restricted by ACLs).
- The published `.env`, `deploy/adb/` and `deploy/secrets/` are git-ignored; the public repo
  contains no keys, env files or secrets.
- UI smoothness is limited by software guest rendering (ANGLE/SwiftShader) and shared VPS CPU
  load; the patched Infinity-X framework removes the permanent CpuTracker busy-loop on hosts up
  more than 74.57 h. The display is 1080x2410 @ 420 dpi, 30 Hz, 3-button navigation, animations
  off and blurs disabled. A GPU/virgl host would allow `INFINITY_GPU_MODE=auto` and higher FPS.
- SELinux is disabled inside the container (`getenforce` = Disabled) because the host kernel LSM
  list does not include SELinux and mounting `selinuxfs` fails with `ENODEV`. The Lineage Trust
  "SELinux is not enforcing" warning is cleared in LineageSettings (`trust_warnings=4`) and
  cancelled once per data volume, but this is not SELinux enforcement.
- The GApps image disables Setup Wizard and provisions the first boot automatically for
  container/ADB use. GApps licensing and Google Play services behavior are governed by Google's
  terms; this project only packages the official GSI's GApps variant.
- `netd` may log missing optional iptables extensions on kernels without `xt_quota2`; boot and
  application startup were verified despite those warnings.
- Some GApps APEXes ship as CAPEX archives with an `.apex` suffix; `assemble` detects them by
  content and expands their signed `original_apex` payload before mounting.

## Files

- `prepare`, `prepare-root`, `assemble`, `package`, `variant`, `patch-runtime.py`,
  `patch-services.py`, `patch-profile.sh`, `infinity-c2.sh`, `docker-init.sh`,
  `infinity-net.sh`, `run`, `verify-adb`: build and run scripts.
- `patch-adbd.py`, `infinity-dexopt.sh`: ADB key check, daily app optimization.
- `boot-test`: boots a built image on a fresh volume and verifies it; CI's publish gate.
- `gralloc/`: redroid's graphics buffer library with YUV locking, needed for video playback.
- `root/magisk/`: container/direct-system Magisk setup, manager installer and init addon
  (activated only when `ROOT_DEVICE=1`).
- `guest-init`, `export-init`, `probe`: isolated QEMU probe/legacy export helpers for development.
- `deploy/docker-compose.yml`: standalone stack (GApps + ws-scrcpy + Caddy).
- `deploy/docker-compose.dokploy.yml`: Dokploy/Traefik override for the live VPS.
- `docs/root-cause-and-fixes.md`, `docs/verification.txt`, `docs/production-checklist.md`.
- `artifacts/`: ignored build outputs and logs; not committed.

## Credits

Infinity-X GSI by Doze-off; Redroid patches/device tree by remote-android; Holtdroid kernel-compat
shim; Android Open Source Project; Etesian's Android 17 container work informed the compatibility
analysis. Third-party parts remain under their respective licenses.
