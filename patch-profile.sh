#!/bin/bash
# Patch extracted Android root build.prop files into a consistent Pixel 11 Pro
# (grizzly, Android 17, build CP4A.261205.008.B2) profile. Some props cannot be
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
sdk_full=37.2
uuid=9ep3sDMvnEcFfQEwfn6Kgn08I6uQDGD6fGTfd-gv1_A

set_prop() {
 local file=$1 key=$2 value=$3
 [[ -f $file ]] || return 0
 local key_re=${key//./\\.} escaped=${value//\\/\\\\}
 escaped=${escaped//&/\\&}
 escaped=${escaped//|/\\|}
 if grep -q "^${key_re}=" "$file"; then
  sed -i "s|^${key_re}=.*|${key}=${escaped}|" "$file"
 else
  if [[ -s $file && -n $(tail -c1 "$file") ]]; then printf '\n' >> "$file"; fi
  printf '%s=%s\n' "$key" "$value" >> "$file"
 fi
}

patch_file() {
 local file=$1
 [[ -f $file ]] || return 0
 # Fabricated boot-state override and an unrelated Realme prop from the GSI.
 sed -i -e '/^ro\.appcompat_override\./d' -e '/^ro\.boot\.realme\.lockstate=/d' "$file"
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
 set_prop "$file" ro.build.uuid "$uuid"
 set_prop "$file" ro.build.version.sdk_full "$sdk_full"
 set_prop "$file" ro.build.backported_fixes.alias_bitset.long_list 242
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
 set_prop "$file" "${build}.version.sdk_full" "$sdk_full"
 set_prop "$file" "${build}.security_patch" "$spl"
 set_prop "$file" "${build}.tags" release-keys
 set_prop "$file" "${build}.type" user
 set_prop "$file" "${build}.date" "$build_date"
 set_prop "$file" "${build}.date.utc" "$build_date_utc"
 set_prop "$file" "${build}.uuid" "$uuid"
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
 set_prop "$root/system/build.prop" sys.use_memfd true
 set_prop "$root/system/build.prop" ro.product.locale en-US
 set_prop "$root/system/build.prop" ro.board.platform malibu
 set_prop "$root/system/build.prop" ro.soc.manufacturer Google
 set_prop "$root/system/build.prop" ro.soc.model 'Tensor G6'
 # Android 17 Pixels keep the shared system partition's generic identity.
 # phh-device-props.sh is removed in assemble so this value survives boot.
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
 set_prop "$root/system/build.prop" ro.system.build.version.sdk_full "$sdk_full"
 set_prop "$root/system/build.prop" ro.system.build.security_patch "$spl"
 set_prop "$root/system/build.prop" ro.system.build.fingerprint "$system_fp"
 set_prop "$root/system/build.prop" ro.system.build.tags release-keys
 set_prop "$root/system/build.prop" ro.system.build.type user
 set_prop "$root/system/build.prop" ro.system.build.date "$build_date"
 set_prop "$root/system/build.prop" ro.system.build.date.utc "$build_date_utc"
 set_prop "$root/system/build.prop" ro.system.build.uuid "$uuid"
 set_prop "$root/system/build.prop" ro.board.api_level 202604

patch_file "$root/system/product/etc/build.prop"
patch_product "$root/system/product/etc/build.prop" ro.product.product ro.product.build
patch_file "$root/system/system_ext/etc/build.prop"
patch_product "$root/system/system_ext/etc/build.prop" ro.product.system_ext ro.system_ext.build

patch_file "$root/vendor/build.prop"
patch_product "$root/vendor/build.prop" ro.product.vendor ro.vendor.build
set_prop "$root/vendor/build.prop" ro.board.api_level 202604
set_prop "$root/vendor/build.prop" ro.vendor.build.svn 18
# No A/B OTA or verified-boot chain exists in this container.
set_prop "$root/vendor/build.prop" ro.build.ab_update false
patch_file "$root/vendor/odm/etc/build.prop"
patch_product "$root/vendor/odm/etc/build.prop" ro.product.odm ro.odm.build
set_prop "$root/vendor/odm/etc/build.prop" ro.odm.build.media_performance_class 37
patch_file "$root/vendor/vendor_dlkm/etc/build.prop"
patch_product "$root/vendor/vendor_dlkm/etc/build.prop" ro.product.vendor_dlkm ro.vendor_dlkm.build
patch_file "$root/vendor/odm_dlkm/etc/build.prop"
patch_product "$root/vendor/odm_dlkm/etc/build.prop" ro.product.odm_dlkm ro.odm_dlkm.build
