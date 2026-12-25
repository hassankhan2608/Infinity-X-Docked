#!/system/bin/busybox sh
set -u
# Infinity-X-Docked container entrypoint. Needs a Linux host with binder_linux
# and a privileged container; it creates its own Binder superblock, loop
# device nodes and device-mapper node instead of touching host /dev.
BB=/system/bin/busybox

$BB mkdir -p /dev/block /dev/mapper /dev/block/mapper
if [ ! -e /dev/loop-control ]; then
  $BB mknod -m 660 /dev/loop-control c 10 237
fi
# Loop minors are host-global and can be any number up to 1023; create nodes
# in four parallel workers instead of 1024 sequential forks.
create_loops() {
  i=$1
  while [ "$i" -lt 1024 ]; do
    [ -e "/dev/block/loop$i" ] || $BB mknod -m 600 "/dev/block/loop$i" b 7 "$i"
    i=$((i + 4))
  done
}
create_loops 0 &
create_loops 1 &
create_loops 2 &
create_loops 3 &
wait
if [ ! -e /dev/mapper/control ]; then
  $BB mknod -m 660 /dev/mapper/control c 10 236
fi
$BB ln -sfn /dev/mapper/control /dev/device-mapper

# A fresh binderfs gives this container its own Binder context manager.
$BB mkdir -p /dev/.infinity-binderfs
if ! $BB mount -t binder -o stats=global binder /dev/.infinity-binderfs >/dev/null 2>&1; then
  if [ ! -e /dev/.infinity-binderfs/binder ]; then
    echo "infinity-entrypoint: binderfs mount failed; load binder_linux on the host" >&2
    exit 1
  fi
fi
for dev in binder hwbinder vndbinder; do
  $BB chmod 0666 "/dev/.infinity-binderfs/$dev" 2>/dev/null || true
  $BB ln -sfn "/dev/.infinity-binderfs/$dev" "/dev/$dev"
done

# ADB public key: mount it read-only at /adb_keys.pub before container start.
# Existing keys in a persistent /data volume are left intact when absent.
if [ -f /adb_keys.pub ]; then
  $BB mkdir -p /data/misc/adb
  $BB cp /adb_keys.pub /data/misc/adb/adb_keys
  # Match Android's owners for /data/misc/adb (system:shell); adbd runs as shell.
  $BB chown 1000:2000 /data/misc/adb /data/misc/adb/adb_keys
  $BB chmod 2750 /data/misc/adb
  $BB chmod 640 /data/misc/adb/adb_keys
fi

# INFINITY_* variables are the documented names; REDROID_* stay accepted for
# older Compose files. The androidboot.redroid_* argument names themselves are
# read by vendor hooks and must not change.
gpu_mode=${INFINITY_GPU_MODE:-${REDROID_GPU_MODE:-guest}}
gpu_node=${INFINITY_GPU_NODE:-${REDROID_GPU_NODE:-}}
width=${INFINITY_WIDTH:-${REDROID_WIDTH:-1080}}
height=${INFINITY_HEIGHT:-${REDROID_HEIGHT:-2410}}
dpi=${INFINITY_DPI:-${REDROID_DPI:-420}}
fps=${INFINITY_FPS:-${REDROID_FPS:-30}}
# SwiftShader starts one busy render worker per host CPU in every app, whatever
# the container's CPU limit. Fewer workers leave CPU for the UI and stop the
# limit from freezing the whole container. It reads this file from the cwd (/).
render_threads=${INFINITY_RENDER_THREADS:-2}
case "$render_threads" in
 ''|*[!0-9]*|0) echo "infinity-entrypoint: INFINITY_RENDER_THREADS must be a positive number (got '$render_threads')" >&2; exit 2 ;;
esac
printf '[Processor]\nThreadCount=%s\n' "$render_threads" > /SwiftShader.ini
$BB chmod 644 /SwiftShader.ini
gpu_node_arg=
if [ -n "$gpu_node" ]; then
  gpu_node_arg="androidboot.redroid_gpu_node=${gpu_node}"
fi

# Keep container writes to these host-global proc files and /dev/kmsg from
# affecting the VPS.
 for p in /proc/sysrq-trigger /proc/sys/kernel/modprobe /proc/sys/kernel/core_pattern /proc/sys/kernel/hotplug /dev/kmsg; do
  if [ -e "$p" ]; then
   $BB mount --bind /dev/null "$p" >/dev/null 2>&1 || true
  fi
 done

# Android's netbpfload turns on unprivileged BPF, which would apply to the whole
# host. Give it a private file; netd holds CAP_BPF instead (see assemble).
bpf_sysctl=/proc/sys/kernel/unprivileged_bpf_disabled
if [ -e "$bpf_sysctl" ]; then
  echo 0 > /dev/.infinity-bpf
  if ! $BB mount --bind /dev/.infinity-bpf "$bpf_sysctl"; then
    echo "infinity-entrypoint: cannot shield $bpf_sysctl from Android" >&2
    exit 1
  fi
fi

# Magisk root is opt-in. The image ships an inert layer; only ROOT_DEVICE=1
# installs the active init hooks and /sbin binaries. ROOT_DEVICE=0 with
# ROOT_CLEAN=1 wipes persistent Magisk state and asks infinity-net to
# uninstall the manager package after the framework starts.
root_device=${ROOT_DEVICE:-0}
root_clean=${ROOT_CLEAN:-0}
case "$root_device" in
 0|1) ;;
 *) echo "infinity-entrypoint: ROOT_DEVICE must be 0 or 1 (got '$root_device')" >&2; exit 2 ;;
esac
case "$root_clean" in
 0|1) ;;
 *) echo "infinity-entrypoint: ROOT_CLEAN must be 0 or 1 (got '$root_clean')" >&2; exit 2 ;;
esac
root_status_dir=/data/misc/infinity-root
bootanim_rc=/system/etc/init/bootanim.rc
$BB mkdir -p "$root_status_dir"
if [ "$root_device" = 1 ]; then
  root_src=/system/etc/infinity-root/magisk
  root_active=/system/etc/init/magisk
  if [ ! -f "$root_src/magisk.apk" ] || [ ! -f "$root_src/version.env" ] ||
     [ ! -f "$root_src/bootanim-addon.rc" ]; then
    echo "infinity-entrypoint: Magisk layer is missing from the image" >&2
    exit 1
  fi
  if [ "$root_clean" = 1 ]; then
    echo "infinity-entrypoint: ROOT_CLEAN=1 is ignored while ROOT_DEVICE=1" >&2
  fi
  # A previous cleanup request must not uninstall the manager while root is on.
  $BB rm -f /data/misc/infinity-root-clean-manager "$root_status_dir/clean-packages"
  $BB mkdir -p /sbin
  $BB rm -rf "$root_active" || exit 1
  $BB cp -a "$root_src" "$root_active" || {
    echo "infinity-entrypoint: failed to activate $root_active" >&2; exit 1;
  }
  if [ ! -f "$bootanim_rc" ]; then
    echo "infinity-entrypoint: $bootanim_rc is missing" >&2
    exit 1
  fi
  if ! $BB grep -q '^# infinity-root-magisk$' "$bootanim_rc" 2>/dev/null; then
    if ! $BB gzip -c "$bootanim_rc" > "$bootanim_rc.gz"; then
      echo "infinity-entrypoint: failed to back up $bootanim_rc" >&2
      exit 1
    fi
    bootanim_tmp="$bootanim_rc.infinity-tmp"
    if ! $BB cat "$bootanim_rc" "$root_src/bootanim-addon.rc" > "$bootanim_tmp" ||
       ! $BB mv "$bootanim_tmp" "$bootanim_rc" ||
       ! $BB grep -q '^# infinity-root-magisk$' "$bootanim_rc"; then
      $BB rm -f "$bootanim_tmp"
      echo "infinity-entrypoint: failed to install Magisk init block" >&2
      exit 1
    fi
  fi
  . "$root_src/version.env"
  printf 'enabled=1\nprovider=magisk\nversion=%s\nversion_code=%s\n' \
    "$MAGISK_VERSION" "$MAGISK_VERSION_CODE" > "$root_status_dir/status"
  echo "infinity-entrypoint: Magisk $MAGISK_VERSION enabled (ROOT_DEVICE=1)" >&2
else
  # Neutralize any previously activated layer (reused container filesystem).
  if [ -f "$bootanim_rc.gz" ] && [ -f "$bootanim_rc" ]; then
    $BB gzip -dc "$bootanim_rc.gz" > "$bootanim_rc.infinity-tmp" &&
      $BB mv "$bootanim_rc.infinity-tmp" "$bootanim_rc" &&
      $BB rm -f "$bootanim_rc.gz" || true
  fi
  $BB rm -rf /system/etc/init/magisk 2>/dev/null || true
  $BB rm -f /sbin/magisk /sbin/su 2>/dev/null || true
  if [ "$root_clean" = 1 ]; then
    $BB rm -rf /data/adb/magisk /data/adb/modules /data/adb/modules_update \
      /data/adb/post-fs-data.d /data/adb/service.d \
      /data/adb/magisk.db /data/adb/magisk.db-journal \
      /data/adb/magisk.db-wal /data/adb/magisk.db-shm \
      /data/adb/.infinity-magisk-su-path-v2
    $BB mkdir -p /data/misc
    $BB touch /data/misc/infinity-root-clean-manager
    printf 'enabled=0\nprovider=none\ncleaned=1\n' > "$root_status_dir/status"
  else
    printf 'enabled=0\nprovider=none\n' > "$root_status_dir/status"
  fi
fi

exec /init qemu=1 \
  ro.hw_timeout_multiplier=2 \
  androidboot.hardware=redroid \
  androidboot.use_memfd=1 \
  androidboot.redroid_gpu_mode="${gpu_mode}" \
  $gpu_node_arg \
  androidboot.redroid_width="${width}" \
  androidboot.redroid_height="${height}" \
  androidboot.redroid_dpi="${dpi}" \
  androidboot.redroid_fps="${fps}" \
  ro.product.brand=google \
  ro.product.manufacturer=Google \
  ro.product.device=grizzly \
  ro.product.name=grizzly \
  ro.product.board=grizzly \
  ro.product.first_api_level=37 \
  ro.product.locale=en-US \
  ro.board.platform=malibu \
  ro.soc.manufacturer=Google \
  ro.product.vendor_dlkm.brand=google \
  ro.product.vendor_dlkm.manufacturer=Google \
  ro.product.vendor_dlkm.device=grizzly \
  ro.product.vendor_dlkm.name=grizzly \
  ro.build.id=CP4A.261205.008.B2 \
  ro.build.display.id=CP4A.261205.008.B2 \
  ro.build.version.incremental=16937301 \
  ro.build.flavor=generic_system_google-user \
  ro.build.user=android-build \
  ro.build.host=331444dd6efc \
  ro.build.version.security_patch=2026-12-05 \
  ro.build.characteristics=nosdcard \
  ro.build.fingerprint=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys \
  ro.product.build.id=CP4A.261205.008.B2 \
  ro.product.build.version.incremental=16937301 \
  ro.product.build.fingerprint=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys \
  ro.system.build.id=CP4A.261205.008.B2 \
  ro.system.build.version.incremental=16937301 \
  ro.system.build.fingerprint=google/generic_system_google/generic:17/CP4A.261205.008.B2/16937301:user/release-keys \
  ro.system_ext.build.id=CP4A.261205.008.B2 \
  ro.system_ext.build.version.incremental=16937301 \
  ro.system_ext.build.fingerprint=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys \
  ro.odm.build.id=CP4A.261205.008.B2 \
  ro.odm.build.version.incremental=16937301 \
  ro.odm.build.fingerprint=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys \
  ro.vendor.build.id=CP4A.261205.008.B2 \
  ro.vendor.build.version.incremental=16937301 \
  ro.vendor.build.version.release_or_codename=17 \
  ro.vendor.build.fingerprint=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys \
  ro.vendor_dlkm.build.id=CP4A.261205.008.B2 \
  ro.vendor_dlkm.build.version.incremental=16937301 \
  ro.vendor_dlkm.build.version.release_or_codename=17 \
  ro.vendor_dlkm.build.fingerprint=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys \
  "$@"
