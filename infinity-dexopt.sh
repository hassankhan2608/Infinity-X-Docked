#!/system/bin/busybox sh
# Android only optimizes apps while the device is idle with its screen off.
# This container never sleeps, so run the same incremental job once a day.
BB=/system/bin/busybox
$BB sleep 1800
while :; do
 /system/bin/pm bg-dexopt-job >/dev/null 2>&1 || true
 $BB sleep 86400
done
