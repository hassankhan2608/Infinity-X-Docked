# Infinity-X-Docked

Infinity-X 4.3 (Android 17, ARM64) as a Redroid-style container image for ARM64 Linux hosts.
Built from the official [Infinity-X 4.3 GSI](https://github.com/Doze-off/ProjectInfinity-X_gsi/releases/tag/2026-12-05) with Redroid/Holtdroid container userspace and compatibility fixes.

Two images:

| Image | Contents | ADB test port |
|---|---|---|
| `infinity-x-docked:17-vanilla` | Infinity-X without Google apps | `127.0.0.1:5556` |
| `infinity-x-docked:17-gapps` | Infinity-X with GApps | `127.0.0.1:5557` |

The test profile reports a Pixel 11 Pro model, product/vendor fingerprint
`google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys` and the Android 17
generic system fingerprint
`google/generic_system_google/generic:17/CP4A.261205.008.B2/16937301:user/release-keys`.
It is **software profile data**, not a Pixel device, vendor partition, or hardware-backed attestation.

## Host requirements

- ARM64 Linux (tested on Ubuntu 24.04, Oracle kernel `7.0.0-1020-oracle`).
- Docker with a privileged container (Android mounts its own file systems inside).
- Host `binder_linux` module loaded with devices. Load it once per boot:
  ```bash
  sudo modprobe binder_linux devices="binder,hwbinder,vndbinder"
  ```
- About 4 GiB RAM for vanilla or 8 GiB for GApps and 2 CPUs. Override with `CPUS=`, `MEMORY=`; the process limit is 4096 because GApps needs more than 2000 processes/threads.
- ADB public key (`~/.android/adbkey.pub`); the helper mounts it read-only and the container
  copies it into `/data/misc/adb/adb_keys`. Without a key, ADB still listens on the published
  loopback port but requires device-side authorization.
- Docker registry credentials are not included; images are built locally and can be pushed to
  a registry you control. **Do not publish ADB on a public interface.**

The kernel must expose `/dev/binderfs` support. Other kernel modules used by Android networking
(`xt_*`, `iptable_*`, `dm_verity`, `erofs`) should be available; the tested VPS has them.
The container entrypoint creates its own binderfs, loop-device nodes and `device-mapper` node, so
it does not need the host Redroid's devices or mounts.

## Run

```bash
# From the project directory, on the ARM64 host (or copy the scripts/images there):
cp ~/.android/adbkey.pub ./adbkey.pub
ADB_PUBLIC_KEY=$PWD/adbkey.pub ./run vanilla
# or: ADB_PUBLIC_KEY=$PWD/adbkey.pub ./run gapps
```

`run` starts a container named `infinity-x-17-vanilla` or `infinity-x-17-gapps`, publishes
ADB only on `127.0.0.1:5556` / `127.0.0.1:5557`, and uses the persistent volume
`infinity-x-17-<flavor>-data`.

From a workstation, tunnel the loopback port over SSH:

```bash
ssh -N -L 5556:127.0.0.1:5556 ubuntu@100.111.110.89
adb connect 127.0.0.1:5556
adb -s 127.0.0.1:5556 shell getprop sys.boot_completed   # 1
```

The same works for GApps on `5557`.

To run without the helper:

```bash
docker run -d --name infinity-x-17-vanilla --restart unless-stopped \
  --privileged --cpus 2 --memory 4g --pids-limit 4096 \
  -p 127.0.0.1:5556:5555 \
  -v infinity-x-17-vanilla-data:/data \
  -v "$HOME/.android/adbkey.pub:/adb_keys.pub:ro" \
  infinity-x-docked:17-vanilla
```

## GitHub Actions and GHCR

`.github/workflows/build-images.yml` builds both ARM64 images on GitHub's
`ubuntu-24.04-arm` runner (on pushes to `main` and manual dispatch) and pushes:

- `ghcr.io/hassankhan2608/infinity-x-docked:17-vanilla`
- `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps`

Each build also pushes a short-commit tag, e.g.
`ghcr.io/hassankhan2608/infinity-x-docked:17-vanilla-<sha>`. The workflow uses
`GITHUB_TOKEN` (no extra PAT) with `packages: write`, frees the runner disk before
building, removes intermediate GSI/base artifacts between phases, and builds the
two variants as a parallel matrix.

```bash
docker pull ghcr.io/hassankhan2608/infinity-x-docked:17-vanilla
docker pull ghcr.io/hassankhan2608/infinity-x-docked:17-gapps
```

The repository must remain public for free standard ARM64 GitHub-hosted runners.

## Dokploy

The live VPS (`luxcyberverse`) deploys the GApps-only stack in the Dokploy Compose app
`Android` (`hobby-android-ckrxkx`) at
`/etc/dokploy/compose/hobby-android-ckrxkx/code/docker-compose.yml`:

- `infinity-gapps` — A17 GApps (`infinity-x-17-gapps`) from
  `ghcr.io/hassankhan2608/infinity-x-docked:17-gapps` (`pull_policy: always`)
- `ws-scrcpy` — viewer for the GApps device (`ADB_CONNECT=infinity-gapps:5555`)
- `caddy` — basic-auth proxy to `https://android.luxcyberverse.dpdns.org`

The A16 Redroid and A17 vanilla services/volumes were removed from this stack and their old
Compose file is kept only as a `.bak-*` backup. The GApps service runs the Pixel 11 Pro stock
default render mode: `1080x2410`, `420 dpi`, **30 Hz** (`REDROID_WIDTH=1080`,
`REDROID_HEIGHT=2410`, `REDROID_DPI=420`, `REDROID_FPS=30`) with `gpu_mode=guest` →
ANGLE/SwiftShader Vulkan and Holtdroid's Codec2 `poolmask=327680`. Its ADB is published only
on loopback `127.0.0.1:5557:5555`; `ws-scrcpy` connects over `androidnet` using the key pair
under the Compose directory `adb/`. Keep the Dokploy Compose file and the Compose DB record
in sync when editing this YAML.

## Build from source

Requirements: ARM64 build host, `curl`, `xz`, `debugfs`, `e2fsprogs`, `python3`, `patchelf`,
`zstd`, Docker, `java` (OpenJDK 17 runtime is enough), and the host `binder_linux` module.

```bash
./prepare vanilla          # downloads/checksum official GSI + build tools
./assemble vanilla         # expands signed APEX payloads, applies container fixes
./package vanilla          # exports rootfs and imports Docker image
./prepare gapps && ./assemble gapps && ./package gapps
```

Vanilla and GApps have separate artifacts workspaces and separate `/data` volumes. The official
release checksums are pinned in `variant`.

### What the image does

- Starts from the official Infinity-X 4.3 GSI, extracts the signed inner APEX payloads so
  APEX activation does not require Android SELinux labels on the host kernel, and re-signs nothing.
- Uses Redroid's Android 16 Binder/servicemanager bootstrap libraries where Android 17 expects
  a container-compatible Binder environment, and keeps Android 17 Keystore with a private
  Redroid Binder transport.
 - Includes Holtdroid's `libholtdroid_ashmem.so` shim and graphics service definitions for mainline
   kernels without ashmem.
 - Installs Holtdroid's `redroid-c2.sh` as `/vendor/bin/redroid.c2.sh`. With guest rendering and
   `/dev/dma_heap/system`, it sets `debug.stagefright.c2-poolmask=327680` so the software H.264
   encoder used by scrcpy works without Redroid's BLOB pool (the stock A17 script omits this).
- Adds the Redroid optional-kernel-config fix (`libvintf.so` and `libandroid_runtime.so`) so
  `MemInfoReader.getKernelUsedSizeKb()` does not abort when the host has no `/proc/config.gz`.
- Removes Android init commands that write host-wide kernel/sysrq/power settings and masks
  `/proc/sysrq-trigger` inside the container.
 - Installs `infinity-entrypoint`, which mounts a fresh binderfs, creates `/dev/loop-control`
   and loop block nodes `0-1023` plus `device-mapper`, links Binder devices, installs
   `/adb_keys.pub`, then execs `/init`. The loop range matters: loop-device numbers are
   host-global, and fresh containers fail if apexd picks a number above 127.
 - Installs a small `infinity-net` init service. Android `netd` leaves an unreachable policy rule
   for unmarked traffic; the service adds a rule for Docker's `eth0` network table so adbd, port
   forwarding and container traffic work. On a fresh data volume it also enables 3-button
   navigation, disables window/transition/animator animations, disables window blurs, disables
   the lock screen, keeps the display awake, and clears the Lineage Trust SELinux warning once
   (marker `/data/misc/infinity-nav-initialized`), preserving later user changes. It also turns on
   `secure disable_secure_windows` once per data volume (marker
   `/data/misc/infinity-secure-windows-v1`), see the `services.jar` patches below.
   On the GApps image it marks the first boot as provisioned, disables the GMS Setup Wizard, and
   returns to the launcher so the headless container is ready over ADB. The entrypoint creates
   `/data/misc/adb/adb_keys` as `system:shell` mode `0640` (adbd runs as `shell`).
 - The GApps image removes the optional Astrea package
   (`DeviceIntelligenceNetworkPrebuiltAstrea`) because it references
   `android.system.virtualmachine.VirtualMachineDescriptor`, which this Android 17 GSI does not
   ship; leaving it installed caused a crash loop and system_server restarts during first boot.
 - On first boot `infinity-net.sh` disables non-essential user-facing apps and Google background
   extras once per data volume (marker `/data/misc/infinity-apps-lean-v2`):
   Dialer, Messages, InCall UI, cell-broadcast UI, WAP push, BIP print service and MusicFX on
   both images; plus Google app (`com.google.android.googlequicksearchbox`), Turbo/Device Health,
   Settings Intelligence, Android Auto, Restore, Work DPC, Flipendo, location history,
   config updater, partner setup, AI/emoji wallpapers, Magic Portrait, Markup, NFC tag,
   Android System Intelligence and Digital Wellbeing on GApps. Core telephony services remain
   enabled but idle. GMS, Play Store, GSF, Chrome, Gboard, Launcher, Contacts, Clock and
   Calculator remain available. Re-enable any package with
   `pm enable --user 0 <package>` (and clear the marker to reapply on next boot if desired).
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
  (`CP4A.261205.008.B2`, incremental `16937301`, release-keys fingerprints).
- Sets a Pixel 11 Pro model/brand/device/fingerprint test profile, removes unsupported biometric
  feature declarations, and enables authenticated ADB on TCP 5555 (published only on loopback).

## Verification

The build/run checks are recorded in `docs/root-cause-and-fixes.md` and the latest run output is
kept under `artifacts/` on the build VPS. At minimum verify:

```bash
docker exec infinity-x-17-vanilla /system/bin/getprop sys.boot_completed
docker exec infinity-x-17-vanilla /system/bin/getprop ro.product.model
docker exec infinity-x-17-vanilla /system/bin/getprop ro.build.fingerprint
adb -s 127.0.0.1:5556 shell dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity'
```

`verify-adb` performs those checks, confirms the foreground launcher, checks the expected
GApps package set on the GApps image, and captures a screenshot.

## Limits and security

- Requires `--privileged`: a container shares the host kernel. Run untrusted images on a disposable
  host; never expose ADB to the internet.
- The image is an ARM64 Android GSI adapted to Redroid; it is **not** a hardware-certified Pixel
  production firmware and will not pass hardware-backed Play Integrity/attestation as a real phone.
 - The Pixel model/fingerprint is a compatibility test profile for app/display behavior.
 - UI smoothness is limited by software guest rendering and shared VPS CPU load; the patched
   Infinity-X framework removes the permanent CpuTracker busy-loop on hosts up >74.57 h.
 - SELinux is disabled inside the container (`getenforce` = Disabled) because the host kernel LSM
   list does not include SELinux and mounting `selinuxfs` fails with `ENODEV`. The Lineage Trust
   "SELinux is not enforcing" warning is cleared in LineageSettings (`trust_warnings=4`) and
   cancelled at boot, but this is not SELinux enforcement.
 - The A17 image uses a software-rendered 1080x2410 @ 420 dpi, 30 Hz display (Pixel 11 Pro default
   render mode), 3-button navigation, zero animation scales and disabled window blurs. Because the
   display pipeline is the same ANGLE/SwiftShader path as Holtdroid, smoothness equals Holtdroid's
   software rendering; 30 Hz avoids the dropped frames seen at 60 Hz under SwiftShader.
- No proprietary Pixel cameras, modem, fingerprint hardware, or Widevine L1 keys are included.
 - `netd` still logs missing optional iptables extensions on kernels without `xt_quota2`; boot and
   application startup were verified despite those warnings. Load the guest netfilter modules supported
   by your kernel if you rely on tethering/VPN features. Phone/Messages UI and optional Google
   extras are disabled by default for headless RAM/CPU savings; core telephony and GMS services
   are not removed.
 - GApps licensing and Google Play services behavior are governed by Google's terms; this project
   only packages the official GSI's GApps variant. The optional Astrea package is omitted as noted
   above; Google Play services and Play Store are retained.
 - Some GApps APEXes ship as CAPEX archives with an `.apex` suffix; `assemble` detects them by
   content and expands their signed `original_apex` payload before mounting.
 - The GApps image disables Setup Wizard and provisions the first boot automatically for
   container/ADB use. Re-enable the wizard manually with `pm enable --user 0
   com.google.android.setupwizard` and `pm enable --user 0 com.google.android.pixel.setupwizard`
   if you want the interactive flow.

## Files

- `prepare`, `assemble`, `package`, `variant`, `patch-runtime.py`, `patch-services.py`,
  `patch-profile.sh`, `redroid-c2.sh`, `docker-init.sh`, `infinity-net.sh`, `run`, `verify-adb`:
  build and run scripts.
- `guest-init`, `export-init`, `probe`: isolated QEMU test/export helpers used during development.
- `artifacts/`: ignored build outputs and logs; not committed.

## Credits

Infinity-X GSI by Doze-off; Redroid patches/device tree by remote-android; Holtdroid kernel-compat
shim; Android Open Source Project; Etesian's Android 17 container work informed the compatibility
analysis. Third-party parts remain under their respective licenses.
