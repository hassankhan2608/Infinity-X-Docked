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
