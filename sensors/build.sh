#!/usr/bin/env bash
# Rebuilds the virtual sensors HAL (AOSP android16-release sensors AIDL example,
# extended with step counter/detector and significant motion).
# Needs: Android NDK r27c (linux-x86_64) at $NDK with libc++'s __config_site
# namespace switched __ndk1 -> __1 (platform libc++ ABI), SDK build-tools 35 aidl
# at $AIDL (36 generates code the r27c binder headers cannot compile), and
# link-time copies of the image's vendor/system libs in $LIBS:
#   vendor: libfmq libbase libcutils libutils; system: libc++ libbinder_ndk liblog.
# AOSP header trees (libfmq, libbase, libutils, libcutils, liblog, libbinder ndk,
# libhardware_legacy, sensors/common aidl_api) are expected under $SRC.
set -euo pipefail
: "${NDK:?}" "${AIDL:?}" "${SRC:?}" "${LIBS:?}"
here=$(cd "$(dirname "$0")" && pwd)
S=$SRC/sensors/aidl/aidl_api/android.hardware.sensors/3
C=$SRC/common/aidl/aidl_api/android.hardware.common/2
F=$SRC/common/fmq/aidl/aidl_api/android.hardware.common.fmq/1
gen=$(mktemp -d); trap 'rm -rf "$gen"' EXIT; mkdir -p "$gen/src" "$gen/include"
"$AIDL" --lang=ndk --structured --stability=vintf --version 3 --hash "$(cat "$S/.hash")" -I "$S" -I "$C" -I "$F" -o "$gen/src" -h "$gen/include" $(find "$S" -name '*.aidl')
"$AIDL" --lang=ndk --structured --stability=vintf --version 2 --hash "$(cat "$C/.hash")" -I "$C" -o "$gen/src" -h "$gen/include" $(find "$C" -name '*.aidl')
"$AIDL" --lang=ndk --structured --stability=vintf --version 1 --hash "$(cat "$F/.hash")" -I "$F" -I "$C" -o "$gen/src" -h "$gen/include" $(find "$F" -name '*.aidl')
mkdir -p "$gen/inc/sensors-impl"; cp "$here"/src/Sensor.h "$here"/src/Sensors.h "$gen/inc/sensors-impl/"
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android35-clang++" -std=c++20 -O2 -fPIE -pie -nostdlib++ \
  -I"$gen/include" -I"$gen/inc" -I"$SRC/bndk/include_platform" -I"$SRC/fmq/include" -I"$SRC/fmq/base" \
  -I"$SRC/base/include" -I"$SRC/libutils/include" -I"$SRC/libcutils/include" -I"$SRC/log/include" \
  -I"$SRC/hl/include" -I"$SRC/libprocessgroup/include" \
  "$here"/src/{Sensors,Sensor,main,wakelock_stub}.cpp $(find "$gen/src" -name '*.cpp') \
  -L"$LIBS" -l:libfmq.so -l:libbase.so -l:libcutils.so -l:libutils.so -l:libbinder_ndk.so -l:liblog.so -l:libc++.so \
  -o "$here/android.hardware.sensors-service.virtual"
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" "$here/android.hardware.sensors-service.virtual"
