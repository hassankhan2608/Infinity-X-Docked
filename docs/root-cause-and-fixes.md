# Infinity-X-Docked compatibility notes

The official Infinity-X 4.3 GSI is built for Treble devices, not for Redroid's
container device. The following issues were found with native ARM64 Docker and
isolated QEMU boot tests, and fixed in `assemble`, `docker-init.sh`,
`infinity-net.sh`, `package`, `patch-services.py`, `patch-runtime.py` and
`patch-profile.sh`.

## Container runtime and Binder

- **Bootstrap Binder availability:** Android init runs `apexd-bootstrap` before
  its `on init` binderfs block. In a plain Docker container `/dev/binder` did not
  exist yet, so bootstrap exited 1 and init rebooted with
  `bootstrap-apexd-failed`.
  - Fix: `docker-init.sh` mounts a fresh binderfs at `/dev/.infinity-binderfs`,
    links `/dev/binder`, `/dev/hwbinder`, `/dev/vndbinder`, and execs `/init`.
  - Do not share the host Redroid binderfs device: it already has a context
    manager and returns `EBUSY`.
- **Keystore Binder ABI:** Android 17 Keystore and its AAID/KeyMint adapters
  need newer Binder symbols than Redroid's Android 16 Binder library. The
  linker rejected the first attempt to use an absolute private library path.
  - Fix: a private `/system/lib64/infinity-keystore` set holds the compatible
    Binder NDK plus the Keystore adapters; `keystore2` gets a service-local
    `LD_LIBRARY_PATH`. Android 17's `keystore2` binary and database are kept.
- **Bootstrap libraries:** Android 17 `init`/`servicemanager` need fmt symbols
  absent from Redroid's libbase. `init` and `servicemanager` are given a private
  `/system/lib64/infinity-init` rpath closure. `servicemanager` uses the
  container-compatible SELinux client.
- **Host-kernel protection:** Android init.rc contains writes to host-wide
  `/proc/sys/kernel/*`, `/proc/sys/vm/*`, `/sys/power/*` and later exposes
  `/proc/sysrq-trigger`. The overlay removes those writes and masks SysRq at
  early-init. Even with these guards a privileged container shares the host
  kernel, so run untrusted images on a disposable host.

## Runtime crashes found in native Docker

### `system_server` abort: missing `/proc/config.gz`

Crash buffer:

```
Abort message: 'Check failed: result == OK Kernel configs could not be fetched. b/151092221'
```

`MemInfoReader.getKernelUsedSizeKb()` calls `Debug.isVmapStack()`. The JNI
entry in `libandroid_runtime.so` calls `android::kernelconfigs::LoadKernelConfigs`
(statically linked there; `libvintf.so` also exports a copy). The tested Oracle
kernel has `CONFIG_IKCONFIG` disabled, so `/proc/config.gz` does not exist.

Fix follows Redroid's `0002-ignore-proc-config.gz-failed-read.patch`: return OK
with an empty config map when `gzopen("/proc/config.gz")` fails. The image
patches the four-byte error-return block in both `libvintf.so` and
`libandroid_runtime.so`; `patch-runtime.py` validates the ELF and expected
instruction before writing.

### Apex bootstrap failed: missing loop/device-mapper nodes

Native containers lacked `/dev/block/loopN` and `/dev/device-mapper`. The GSI
Apex loader opens `/dev/loop-control`, attaches a loop device and expects
`/dev/block/loopN`; it also opens `/dev/device-mapper`. QEMU guest-init had
created these nodes manually, masking the issue.

Fix: `docker-init.sh` creates `/dev/loop-control` and `/dev/block/loop0..1023` as block 7:N nodes and
`/dev/mapper/control` (char 10:236) plus `/dev/device-mapper`. On the test host
snap loops occupied 0..43; loop-control allocated a free minor. With these
nodes, `apexd-bootstrap` succeeds and Android mounts the APEXes.

### ADB and container networking

- **ADB key ownership:** `adbd` runs as uid `shell` (2000). Copying `/adb_keys.pub`
  as root with mode 0600 made the first boot reject/ignore the key. The entrypoint now
  creates `/data/misc/adb/adb_keys` as `system:shell` (1000:2000) mode 0640 and the
  directory as 2750, matching Android's ownership.
- **Unmarked traffic unreachable:** after boot Android `netd` left a policy rule
  `32000: from all lookup unreachable` and no default rule for container `eth0` traffic.
  Docker port forwarding and ARP replies failed (`INCOMPLETE`), and ADB connections closed
  immediately. `infinity-net.sh` (started by `infinity-net.rc` after `sys.boot_completed=1`)
  finds the `eth0` default route table created by `netd` and adds
  `pref 30000 lookup <table>`. With it, ARP resolves, container ping works, Docker-published
  port 5556/5557 works, and `adb connect` succeeds with the mounted key.

- **ADB authentication was never enforced:** the GSI's `adbd` stores `auth_required = false`
  at the start of `main()` and has no reference to `ro.adb.secure`. Its log showed
  `authentication not required` for every client while the property read `1`.
  `patch-adbd.py` replaces that store with a NOP inside the APEX payload, so the compiled-in
  default (`true`) applies.

### No compiled ART boot image

Zygote logged `Unable to open /system/framework/arm64/boot.art`, and
`/data/misc/odrefresh/compilation-log.txt` recorded exit code 82 (cleanup failed) on every
attempt, so framework code ran without ahead-of-time compilation. `odrefresh` labels its staging
directory; without SELinux that needs `CAP_SYS_ADMIN`, which `odsign.rc` did not grant. `odsign`
would then have required fs-verity, which the host file system lacks. `assemble` removes the
capability restriction and makes `odsign` fall back to its own digest check.

### Software rendering froze the whole container

SwiftShader starts one worker per host CPU in every rendering app. With four workers and a
2-CPU limit, one continuously animating app used the full quota in every period, and the
kernel then paused SurfaceFlinger, `system_server` and `adbd` too. `docker-init.sh` writes
`/SwiftShader.ini` with two workers, and Compose allows 3 CPUs over 20 ms periods. An app
that keeps drawing in the foreground still uses CPU around the clock; press Home to stop it.

### Video stayed black in every app

Redroid's `gralloc.redroid.so` had no `lock_ycbcr`, so the Codec2 software decoders logged
`C2AllocatorGralloc: failed transaction: lockYCbCr (err=-38)` for every frame. `gralloc/` rebuilds
it with YV12 support. `boot-test` plays an H.264 clip and checks that a picture is visible.

### Host kernel settings changed by the container

Android's init mounts a second `/proc`, which buried the masks that `docker-init.sh` had placed
on `modprobe` and `core_pattern`. On the VPS `kernel.modprobe` was empty (no module autoloading)
and `kernel.unprivileged_bpf_disabled` was `0` for the whole host; Android's `netbpfload` writes
the latter. The masks are now applied from `init.rc` in `early-init`, and `netd` has `CAP_BPF`.
`boot-test` compares the host settings before and after. A host that ran an older image keeps the
changed values until it reboots or they are set back.

### GApps compressed APEX with `.apex` suffix

`com.google.android.extservices.apex` in the GApps GSI is actually a compressed CAPEX
archive (it contains `original_apex`). Because the suffix is `.apex`, the first expansion
only handled `.capex` files and left this one compressed. `PackageManagerService` then
threw `Required services extension package is missing`. `assemble` now inspects every
`/system/apex/*.apex`/`*.capex` member for `original_apex` and replaces the container
with its signed inner APEX, preserving the correct `/system/apex/<name>.apex` filename.

### WebView child zygote timeout (QEMU / slow emulation)

On TCG, WebView preload exceeded Android's 15-second app-zygote socket timeout.
Android 17 then threw a NullPointerException in system_server's AsyncTask. The
QEMU probe sets `cmd activity set-app-zygote-preload-timeout 300000` before
WebView initialization and uses `ro.hw_timeout_multiplier=20`; native Docker
does not need either workaround.

### GApps first-boot crash loop and process limit

Two independent issues prevented the GApps variant from staying up:

- **Process/thread limit:** GApps uses about 2.4k processes/threads after first boot.
  The original `--pids-limit 2000` made `system_server` fail `pthread_create` while
  writing crash dropboxes (`OutOfMemoryError: pthread_create ... Try again`), killing and
  restarting `system_server`. `run` now uses `--pids-limit 4096`; GApps also defaults to
  an 8 GiB memory cap while vanilla stays at 4 GiB.
- **Astrea package missing platform API:** `/system/product/priv-app/DeviceIntelligenceNetworkPrebuiltAstrea`
  (`com.google.android.as.oss`) references `android.system.virtualmachine.VirtualMachineDescriptor`,
  which this Android 17 GSI does not include (no `com.android.virt` APEX). The service
  crash-looped on every boot. It is optional; `assemble gapps` removes that APK before
  packaging. GMS, Play Store, and `com.google.android.as` remain installed.
- **Headless first boot:** On GApps, `infinity-net.sh` now marks the device provisioned,
  disables both Setup Wizard packages on first boot, and starts HOME. This lands on
  Launcher3 so ADB/`verify-adb` works without interacting with the wizard.

### A17 `system_server` CpuTracker busy-loop (100% CPU after 74.57 h uptime)

Symptom: both A17 containers showed `system_server` `CpuTracker` thread at about 100% of one
core; A16 `redroid16` was idle. `dumpsys cpuinfo` was unavailable (`Can't find service: cpuinfo`).
Java stack dump showed:

```text
com.android.server.am.AppProfiler.updateCpuStatsNow(AppProfiler.java:2103)
com.android.server.am.AppProfiler$ProcessCpuThread.run(AppProfiler.java:2265)
```

Cause: Infinity-X's Android 17 `services.jar` compiles out `MONITOR_CPU_USAGE`
(`false`), so `mLastCpuTime` is never set. `ProcessCpuThread` computes
`mLastCpuTime + MONITOR_CPU_MAX_TIME (0x0FFFFFFF ms = 74.57 h) - uptimeMillis`; once host
uptime exceeds 74.57 h, the delay is negative and the thread never sleeps. This is the upstream
Infinity-X issue `ProjectInfinity-X/issue_tracker#93` (unresolved in the 4.3 GSI).

Fix: `patch-services.py` disassembles `classes.dex` in `/system/framework/services.jar` with
baksmali, inserts `mLastCpuTime.set(SystemClock.uptimeMillis())` into
`AppProfiler.updateCpuStatsNow()`, reassembles with smali, and replaces the stored `classes.dex`.
`assemble` runs this patch for both variants and overlays the patched `services.jar`. Live image
tags were updated with the patched jar.

Verified after recreate:
- `CpuTracker` thread state `S` (sleeping), 0.0% CPU; container idle CPU 0.20-0.26%
  (was 100-217%).
- Boot completed in 48s; crash buffer 0; 3-button navigation and network rule retained.
- ADB/launcher checks pass; ws-scrcpy lists both A17 devices plus A16.

### `FLAG_SECURE` windows render black in screenshots and scrcpy

Symptom: after number verification, WhatsApp opened on its two-step verification PIN screen and
the viewer showed a black body with only the status and navigation bars. `adb screencap` of that
screen was a ~23 KB blank image (the launcher is ~6 MB). The window dump showed
`fl=... SECURE ...` for `com.whatsapp/.registration.app.VerifyTwoFactorAuth`. Android blanks
secure windows (and the on-screen keyboard while one has focus) in any screen capture, so this is
the app's own privacy flag, not a rendering or GPU fault.

AOSP has a switch for this, `Settings.Secure.disable_secure_windows`, but
`WindowManagerService$SettingsObserver.updateDisableSecureWindows()` begins with:

```java
if (!SystemProperties.getBoolean(SYSTEM_DEBUGGABLE, false)) { return; }   // ro.debuggable
```

The image is a `user` build (`ro.debuggable=0`, a standard "real device" signal, and `1` would
also allow `adb root` in a privileged container), so setting it did nothing: on the live
container `disable_secure_windows` read `1` while `dumpsys window` still showed
`mDisableSecureWindows=false`.

Fix: `patch-services.py` also patches `classes3.dex`: it removes the
`ro.debuggable` check (`const-string`, `getBoolean`, `move-result`, `if-nez`, `goto`) from
`updateDisableSecureWindows()` and keeps the `const/4 v1, 0x0` that the method reuses as the
`getIntForUser` default and result. The observer is already registered unconditionally and the
method already runs at startup and on change. `infinity-net.sh` then sets
`secure disable_secure_windows 1` once per data volume (marker
`/data/misc/infinity-secure-windows-v1`). Revert with
`settings put secure disable_secure_windows 0`.

### Display mode and refresh rate

SurfaceFlinger on the A17 containers initially reported:

```text
activeMode={resolution=720x1280, vsyncRate=15.00 Hz, dpi=320.00x320.00}
```

while A16 Redroid reported 60.00 Hz. `hwcomposer.redroid.so` reads
`ro.boot.redroid_width/height/dpi/fps`; the A17 entrypoint did not pass them, so Redroid's
composer used its 15 Hz default. Fix:

- `docker-init.sh` now defaults to `1080x2410`, `420 dpi`, `30 Hz` (Pixel 11 Pro stock default
  render mode), overridable with `INFINITY_WIDTH/HEIGHT/DPI/FPS` (`REDROID_*` still accepted).
- The Dokploy Compose service passes `INFINITY_*` explicitly. 30 Hz matches Holtdroid's
  `fps=30` default; 60 Hz measurably increased SwiftShader frame drops on this CPU-only host.
- `infinity-net.sh` installs the `eth0` policy rule first, caps cached processes at 32 via
  sticky DeviceConfig, and on a fresh volume sets 3-button navigation, zero animation scales,
  window blurs disabled, lock screen disabled, stay-awake enabled, and clears the Lineage
  Trust SELinux alert (`trust_warnings=4` via `--lineage` + `lineagetrust` cancel once per
  volume, marker `/data/misc/infinity-trust-warnings-v1`).

Remaining jank is software ANGLE/SwiftShader rendering and shared VPS load. A custom ROM
build does not remove the software-GPU limit.

### Fresh-volume boot failure after host loop numbers pass 127

`apexd-bootstrap` failed with `Failed to open loop device 141` on a new container and init
rebooted (`bootstrap-apexd-failed`). Loop device numbers are host-global; `docker-init.sh`
only created `/dev/block/loop0-127` and no `/dev/loop-control`. Existing containers booted
before loop numbers grew. Fix: create `/dev/loop-control` and loop nodes `0-1023`.
Fresh-volume test booted to Launcher3 in 56s with no notifications, 3-button nav,
animations 0, lock screen disabled, trust_warnings=4, crash buffer 0.

### SELinux and device profile

- Host kernel LSM list is `lockdown,capability,landlock,yama,apparmor,bpf,ima,evm`; SELinux
  is compiled (`CONFIG_SECURITY_SELINUX=y`) but not active in `CONFIG_LSM`. Mounting
  `selinuxfs` in the container fails with `ENODEV`, so `getenforce` remains `Disabled`.
  Enabling SELinux would require a host LSM/boot change and reboot; not done.
- The visible Lineage Trust "SELinux is not enforcing" alert was cleared by setting
  `content://lineagesettings/secure` `trust_warnings=4` (`settings put --lineage secure ...`)
  and invoking `service call lineagetrust 2 i32 1`; other Trust warnings remain enabled.
- `patch-profile.sh` patches all partition `build.prop` files to consistent Pixel 11 Pro
  (`grizzly`) values: model, brand, manufacturer, device/name, board, first API 37, build ID
  `CP4A.261205.008.B2`, incremental `16937301`, SPL `2026-12-05`, description
  `generic_system_google-user 17 CP4A.261205.008.B2 16937301 release-keys`, partition dates,
  UUID, `sdk_full=37.2`, `ro.board.api_level=202604`, `ro.vendor.build.svn=18`,
  `ro.build.ab_update=false`. Product/vendor/ODM/
  system_ext fingerprints are `google/grizzly/grizzly:...`; the shared system partition keeps
  the stock `google/generic_system_google/generic:...` fingerprint.
- `assemble` removes `phh-device-props.sh` from `vndk.rc` so `ro.product.system.*` stays
  generic, and patches `phh-on-boot.sh` to stop overwriting `ro.build.user`/`ro.build.host`
  and re-asserting a fake locked/verified boot. The container reports the real unlocked state
  (`orange`, `unlocked`, `flash.locked=0`, `veritymode=disabled`); `ro.appcompat_override.*`
  and `ro.boot.realme.lockstate` are deleted. There is no verified boot, SELinux or TEE, and
  Play Integrity device verdicts are not possible.
- GApps audit: Play Store (`UnauthenticatedMainActivity`) loads in ~0.4-1.0s and the sign-in
  button opens GMS `MinuteMaidActivity`; Chrome and Google app launch successfully; crash
  buffer 0. GMS and Play Store versions: GMS 26.49.34, Play Store 55.1.11-34. Sign-in was
  opened but not completed (no credentials supplied). Astrea (`com.google.android.as.oss`)
  remains removed.

## Variant and profile changes

- `assemble` expands the 27 signed CAPEX archives to their original inner APEX
  files before boot; Android CAPEX decompression needs SELinux labels absent on
  Ubuntu's kernel. No signing key or APEX payload is changed.
- Overlay from the pinned `redroid/redroid@sha256:7b1e389b...` and Holtdroid compat image
  supplies the container-compatible Android 16 bootstrap (init, servicemanager, vendor HAL
  bootstrap) and ashmem/graphics rc files.
- `/system/system_ext/etc/build.prop` sets `ro.adb.secure=1` and
  `service.adb.tcp.port=5555`; `/adb_keys.pub` is copied into the persistent
  data volume by the entrypoint. `run` publishes the port on 127.0.0.1 only
  (`5556` vanilla, `5557` gapps).
- Pixel 11 Pro model/device/name/brand/fingerprint properties are applied in
  system, vendor and ODM property files; unavailable-feature declarations cover
  fingerprint, face and camera. The public OTA fingerprint is
  profile data only.

## Verification status

Verified on the LuxCyberVerse ARM64 VPS:

- Native ARM64 Docker boot with the self-contained entrypoint:
  `sys.boot_completed=1`; SurfaceFlinger, Zygote, SystemUI and Launcher3 running.
- `ro.product.model=Pixel 11 Pro`; build fingerprint
  `google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys`.
- `/system` still reports Infinity-X 4.3, Android SDK 37.
- Native crash buffer no longer contains the `Kernel configs` abort after
  both libraries were patched.

Current verification records and image digests are in `docs/verification.txt`;
operational procedures are in `docs/production-checklist.md`.
