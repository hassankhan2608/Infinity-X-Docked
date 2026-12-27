#!/usr/bin/env bash
# Rebuilds redroid's gralloc with YV12 lock_ycbcr support. Without it the
# software video decoders cannot write frames and every video stays black.
# Sources: remote-android/vendor_redroid@1686c18 gralloc/ (Apache-2.0) plus the
# YV12 patch from michaelbrusegard/infra packages/hermes-android-image (MIT).
# Needs the same $NDK, $SRC and $LIBS as sensors/build.sh; $SRC also needs AOSP
# hardware/libhardware (libhardware) and system/core/libsystem (libsystem).
set -euo pipefail
: "${NDK:?}" "${SRC:?}" "${LIBS:?}"
here=$(cd "$(dirname "$0")" && pwd)
bin=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
"$bin/aarch64-linux-android35-clang++" -O2 -Wall -fPIC -shared -fno-exceptions -fno-rtti \
  -nostdlib++ -DLOG_TAG='"gralloc"' -I"$SRC/libhardware" -I"$SRC/libhardware/include" \
  -I"$SRC/libcutils/include" -I"$SRC/libsystem/include" -I"$SRC/log/include" \
  -Wl,-soname,gralloc.redroid.so -Wl,--no-undefined -Wl,-z,relro,-z,now \
  -Wl,-z,max-page-size=16384 -L"$LIBS" -o "$here/gralloc.redroid.so" "$here"/src/*.cpp \
  -l:liblog.so -l:libcutils.so -l:libc++.so
"$bin/llvm-strip" "$here/gralloc.redroid.so"
