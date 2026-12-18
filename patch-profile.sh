#!/bin/bash
# Patch extracted Android root build.prop files into a consistent Pixel 11 Pro
# (grizzly, Android 17, build CD1A.260714.001.A9) profile. Some props cannot be
# passed through /init argv because init splits values on whitespace.
set -euo pipefail
root=${1:?root directory containing system/ and vendor/}
fp=google/grizzly/grizzly:17/CP4A.261205.008.B2/16937301:user/release-keys
system_fp=google/generic_system_google/generic:17/CP4A.261205.008.B2/16937301:user/release-keys
id=CP4A.261205.008.B2
inc=16937301
desc='generic_system_google-user 17 CP4A.261205.008.B2 16937301 release-keys'
host=331444dd6efc
build_date='Mon Nov 16 05:29:41 UTC 2026'
build_date_utc=1794806981
spl=2026-12-05

set_prop() {
 local file=$1 key=$2 value=$3
 [[ -f $file ]] || return 0
 if grep -q "^${key}=" "$file"; then
  sed -i "s|^${key}=.*|${key}=${value}|" "$file"
 else
  printf '%s=%s\n' "$key" "$value" >> "$file"
 fi
}

patch_file() {
 local file=$1
 [[ -f $file ]] || return 0
 set_prop "$file" ro.build.id "$id"
 set_prop "$file" ro.build.display.id "$id"
 set_prop "$file" ro.build.version.incremental "$inc"
 set_prop "$file" ro.build.description "$desc"
 set_prop "$file" ro.build.flavor generic_system_google-user
 set_prop "$file" ro.build.user android-build
 set_prop "$file" ro.build.host "$host"
 set_prop "$file" ro.build.date "$build_date"
 set_prop "$file" ro.build.date.utc "$build_date_utc"
 set_prop "$file" ro.build.version.release 17
 set_prop "$file" ro.build.version.release_or_codename 17
 set_prop "$file" ro.build.version.security_patch "$spl"
 set_prop "$file" ro.build.characteristics nosdcard
 set_prop "$file" ro.build.fingerprint "$fp"
 set_prop "$file" ro.build.tags release-keys
 set_prop "$file" ro.build.type user
 chmod 644 "$file"
}

patch_product() {
 local file=$1 prefix=$2 build=$3
 [[ -f $file ]] || return 0
 set_prop "$file" "${prefix}.brand" google
 set_prop "$file" "${prefix}.manufacturer" Google
 set_prop "$file" "${prefix}.device" grizzly
 set_prop "$file" "${prefix}.name" grizzly
 set_prop "$file" "${prefix}.model" 'Pixel 11 Pro'
 set_prop "$file" "${build}.id" "$id"
 set_prop "$file" "${build}.version.incremental" "$inc"
 set_prop "$file" "${build}.version.release" 17
 set_prop "$file" "${build}.version.release_or_codename" 17
 set_prop "$file" "${build}.version.sdk" 37
 set_prop "$file" "${build}.security_patch" "$spl"
 set_prop "$file" "${build}.tags" release-keys
 set_prop "$file" "${build}.type" user
 set_prop "$file" "${build}.fingerprint" "$fp"
 chmod 644 "$file"
}

 patch_file "$root/system/build.prop"
 set_prop "$root/system/build.prop" ro.product.brand google
 set_prop "$root/system/build.prop" ro.product.manufacturer Google
 set_prop "$root/system/build.prop" ro.product.device grizzly
 set_prop "$root/system/build.prop" ro.product.name grizzly
 set_prop "$root/system/build.prop" ro.product.model 'Pixel 11 Pro'
 set_prop "$root/system/build.prop" ro.product.board grizzly
 set_prop "$root/system/build.prop" ro.product.first_api_level 37
 set_prop "$root/system/build.prop" ro.product.locale en-US
 set_prop "$root/system/build.prop" ro.board.platform malibu
 set_prop "$root/system/build.prop" ro.soc.manufacturer Google
 set_prop "$root/system/build.prop" ro.soc.model 'Tensor G6'
 # Android 17 Pixels keep the shared system partition's generic identity.
 set_prop "$root/system/build.prop" ro.product.system.brand google
 set_prop "$root/system/build.prop" ro.product.system.manufacturer Google
 set_prop "$root/system/build.prop" ro.product.system.device generic
 set_prop "$root/system/build.prop" ro.product.system.name generic_system_google
 set_prop "$root/system/build.prop" ro.product.system.model 'Generic System'
 set_prop "$root/system/build.prop" ro.system.build.id "$id"
 set_prop "$root/system/build.prop" ro.system.build.version.incremental "$inc"
 set_prop "$root/system/build.prop" ro.system.build.version.release 17
 set_prop "$root/system/build.prop" ro.system.build.version.release_or_codename 17
 set_prop "$root/system/build.prop" ro.system.build.version.sdk 37
 set_prop "$root/system/build.prop" ro.system.build.security_patch "$spl"
 set_prop "$root/system/build.prop" ro.system.build.fingerprint "$system_fp"
 set_prop "$root/system/build.prop" ro.system.build.tags release-keys
 set_prop "$root/system/build.prop" ro.system.build.type user

patch_file "$root/system/product/etc/build.prop"
patch_product "$root/system/product/etc/build.prop" ro.product.product ro.product.build
patch_file "$root/system/system_ext/etc/build.prop"
patch_product "$root/system/system_ext/etc/build.prop" ro.product.system_ext ro.system_ext.build

patch_file "$root/vendor/build.prop"
patch_product "$root/vendor/build.prop" ro.product.vendor ro.vendor.build
patch_file "$root/vendor/odm/etc/build.prop"
patch_product "$root/vendor/odm/etc/build.prop" ro.product.odm ro.odm.build
patch_file "$root/vendor/vendor_dlkm/etc/build.prop"
patch_product "$root/vendor/vendor_dlkm/etc/build.prop" ro.product.vendor_dlkm ro.vendor_dlkm.build
patch_file "$root/vendor/odm_dlkm/etc/build.prop"
patch_product "$root/vendor/odm_dlkm/etc/build.prop" ro.product.odm_dlkm ro.odm_dlkm.build
