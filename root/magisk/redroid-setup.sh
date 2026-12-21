#!/system/bin/sh
# Seed Magisk's persistent runtime directory from the read-only layer and add
# a Magisk module exposing /system/bin/su (and magisk beside it, so the manager
# does not report a foreign su) for apps that only probe that path.
source_dir=/system/etc/init/magisk
target_dir=/data/adb/magisk
. "$source_dir/version.env"
version_marker="$target_dir/.infinity-magisk-$MAGISK_VERSION-$MAGISK_VERSION_CODE"
su_path_module=/data/adb/modules/redroid_su_path
su_path_marker=/data/adb/.infinity-magisk-su-path-v2

if [ ! -e "$su_path_marker" ] || [ ! -L "$su_path_module/system/bin/su" ] ||
    [ "$(readlink "$su_path_module/system/bin/magisk" 2>/dev/null)" != /sbin/magisk ] ||
    [ "$(readlink "$su_path_module/system/bin/su" 2>/dev/null)" != /sbin/su ]; then
    rm -rf "$su_path_module"
    mkdir -p "$su_path_module/system/bin"
    printf '%s\n' \
        'id=redroid_su_path' \
        'name=redroid su path compatibility' \
        'version=1.0' \
        'versionCode=1' \
        'author=infinity-x-docked' \
        'description=Expose Magisk su and magisk at /system/bin' \
        > "$su_path_module/module.prop"
    ln -s /sbin/su "$su_path_module/system/bin/su"
    ln -s /sbin/magisk "$su_path_module/system/bin/magisk"
    chown -R 0:0 "$su_path_module"
    chmod 0755 "$su_path_module" "$su_path_module/system" "$su_path_module/system/bin"
    chmod 0644 "$su_path_module/module.prop"
    touch "$su_path_marker"
fi

if [ -e "$version_marker" ]; then
    exit 0
fi

mkdir -p /data/adb
rm -rf "$target_dir"
mkdir -p "$target_dir"
for file in "$source_dir"/*; do
    case "$file" in
        *.apk|*/version.env|*/source.env|*/bootanim-addon.rc|*/.ready|*/.source|*/redroid-*.sh) continue ;;
    esac
    [ -f "$file" ] || continue
    cp -p "$file" "$target_dir/"
done
chown -R 0:0 "$target_dir"
chmod 0755 "$target_dir"
chmod 0755 "$target_dir"/* 2>/dev/null || true
touch "$version_marker"
