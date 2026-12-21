#!/system/bin/sh
# Install the bundled Magisk manager APK after boot_completed, without
# fighting Magisk's own stub or a newer/repackaged manager.
manager_apk=/system/etc/init/magisk/magisk.apk
manager_package=com.topjohnwu.magisk
. /system/etc/init/magisk/version.env
manager_version_code=$MAGISK_VERSION_CODE
install_marker=/data/adb/magisk/.infinity-manager-$MAGISK_VERSION

mark_installed() {
    touch "$install_marker"
    chmod 0600 "$install_marker"
}

installed_manager_is_current() {
    installed_version=$(
        pm dump "$manager_package" 2>/dev/null |
            sed -n 's/^[[:space:]]*versionCode=\([0-9][0-9]*\).*/\1/p' |
            head -n 1
    )
    case "$installed_version" in
        '' | *[!0-9]*) return 1 ;;
    esac
    [ "$installed_version" -ge "$manager_version_code" ]
}

if [ -f "$install_marker" ] && installed_manager_is_current; then
    exit 0
fi
if installed_manager_is_current; then
    mark_installed
    exit 0
fi

# Do not restore the original package when Magisk repackaged (hid) it.
repackaged_manager=$(
    /sbin/magisk --sqlite \
        "SELECT value FROM strings WHERE key='requester'" 2>/dev/null |
        sed -n 's/^value=//p' |
        head -n 1
)
if [ -n "$repackaged_manager" ] &&
    pm path "$repackaged_manager" >/dev/null 2>&1; then
    mark_installed
    exit 0
fi

if pm install -r -g "$manager_apk" &&
    installed_manager_is_current; then
    mark_installed
    exit 0
fi

rm -f "$install_marker"
exit 1
