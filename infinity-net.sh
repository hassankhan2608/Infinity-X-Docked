#!/system/bin/busybox sh
# netd installs Android fwmark rules ending in an unreachable rule and does
# not install a default rule for the container's unmarked Docker eth0 traffic.
# Give unmarked traffic (adbd, ADB port forwarding) the same table netd uses
# for the container's default network, if netd created one for eth0.
BB=/system/bin/busybox
# Install the default-route rule first: ADB and Docker port forwarding need it
# as soon as sys.boot_completed is set, before the slower settings/pm commands.
table=
i=0
while [ -z "$table" ] && [ "$i" -lt 15 ]; do
 table=$($BB ip route show table all 2>/dev/null | \
  $BB awk '$1=="default" && / dev eth0 / {for (j=1;j<=NF;j++) if ($j=="table") {print $(j+1); exit}}')
 [ -n "$table" ] || $BB sleep 2
 i=$((i + 1))
done
if [ -n "$table" ]; then
 $BB ip rule del pref 30000 2>/dev/null || true
 $BB ip rule add pref 30000 lookup "$table" 2>/dev/null || true
fi
# Complete a pending ROOT_CLEAN unroot now that the framework can uninstall
# packages. The marker is created by infinity-entrypoint when ROOT_DEVICE=0
# and ROOT_CLEAN=1 removed the persistent Magisk files; retry until package
# removal succeeds. If root was re-enabled in the meantime, cancel cleanup.
if [ -f /data/misc/infinity-root-clean-manager ]; then
 if $BB grep -q '^enabled=1$' /data/misc/infinity-root/status 2>/dev/null; then
  $BB rm -f /data/misc/infinity-root-clean-manager /data/misc/infinity-root/clean-packages
 else
  clean_ok=1
  if [ -f /data/misc/infinity-root/clean-packages ]; then
   while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    /system/bin/pm uninstall --user 0 "$pkg" >/dev/null 2>&1 || true
    /system/bin/am force-stop "$pkg" >/dev/null 2>&1 || true
    /system/bin/pm path "$pkg" >/dev/null 2>&1 && clean_ok=0
   done < /data/misc/infinity-root/clean-packages
  fi
  /system/bin/pm uninstall --user 0 com.topjohnwu.magisk >/dev/null 2>&1 || true
  /system/bin/am force-stop com.topjohnwu.magisk >/dev/null 2>&1 || true
  /system/bin/pm path com.topjohnwu.magisk >/dev/null 2>&1 && clean_ok=0
  if [ "$clean_ok" = 1 ]; then
   $BB rm -f /data/misc/infinity-root-clean-manager /data/misc/infinity-root/clean-packages
  fi
 fi
fi
# Android sees the host's ~24 GiB RAM rather than this container's cgroup
# limit, so ActivityManager's Android 17 default of 1024 cached processes can
# grow until the cgroup OOM-killer hits the container. Cap at 32 (the legacy
# AOSP value for an 8 GiB device) with a sticky DeviceConfig override that
# ignores server updates and survives reboots.
/system/bin/device_config override activity_manager max_cached_processes 32 >/dev/null 2>&1 || true
# Android drops ADB keys that have not connected for 7 days and deletes adb_keys
# with the last one, which would lock out the viewer. 0 keeps keys forever.
/system/bin/settings put global adb_allowed_connection_time 0 >/dev/null 2>&1 || true
# Default new data volumes to 3-button navigation and reduced UI effects once,
# preserving later user changes.
nav_marker=/data/misc/infinity-nav-initialized
if [ ! -f "$nav_marker" ]; then
 /system/bin/cmd overlay enable-exclusive --user 0 com.android.internal.systemui.navbar.threebutton >/dev/null 2>&1 || true
 /system/bin/settings put secure navigation_mode 0 >/dev/null 2>&1 || true
 /system/bin/settings put global window_animation_scale 0.0 >/dev/null 2>&1 || true
 /system/bin/settings put global transition_animation_scale 0.0 >/dev/null 2>&1 || true
 /system/bin/settings put global animator_duration_scale 0.0 >/dev/null 2>&1 || true
 /system/bin/settings put global disable_window_blurs 1 >/dev/null 2>&1 || true
 # SELinux warning is expected in a container; keep the Trust public-key
 # warning but clear the SELinux bit in LineageSettings and cancel any alert
 # already posted before this service ran.
 /system/bin/settings put --lineage secure trust_warnings 4 >/dev/null 2>&1 || true
 /system/bin/settings put global stay_on_while_plugged_in 7 >/dev/null 2>&1 || true
 /system/bin/settings put system screen_off_timeout 2147483647 >/dev/null 2>&1 || true
 /system/bin/locksettings set-disabled true >/dev/null 2>&1 || true
 /system/bin/input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
 /system/bin/wm dismiss-keyguard >/dev/null 2>&1 || true
 /system/bin/cmd statusbar collapse >/dev/null 2>&1 || true
 /system/bin/input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
 $BB touch "$nav_marker"
fi
# Show FLAG_SECURE windows (WhatsApp two-step PIN, Google sign-in, Chrome
# incognito, lock-screen setup) in screenshots and scrcpy instead of a black
# screen. WindowManager only honors this setting because patch-services.py drops
# its ro.debuggable gate. Applied once per data volume, so a later
# `settings put secure disable_secure_windows 0` sticks.
secure_marker=/data/misc/infinity-secure-windows-v1
if [ ! -f "$secure_marker" ]; then
 /system/bin/settings put secure disable_secure_windows 1 >/dev/null 2>&1 && $BB touch "$secure_marker"
fi
# Container GApps images have no display-based setup flow. Provision the
# first boot and return to the launcher so ADB and scrcpy work immediately.
if /system/bin/pm path com.google.android.gms >/dev/null 2>&1; then
 provisioned=$(/system/bin/settings get global device_provisioned 2>/dev/null | $BB tr -d '\r')
 if [ "$provisioned" != 1 ]; then
  /system/bin/settings put global device_provisioned 1 >/dev/null 2>&1 || true
  /system/bin/settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
  for pkg in com.google.android.pixel.setupwizard com.google.android.setupwizard; do
   /system/bin/pm disable-user --user 0 "$pkg" >/dev/null 2>&1 || true
   /system/bin/am force-stop "$pkg" >/dev/null 2>&1 || true
  done
  /system/bin/am start -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null 2>&1 || true
 fi
fi
# Disable optional apps and Google extras on every boot. Core telephony
# services stay enabled; only their UI apps are disabled, matching a headless
# container with no modem. GMS, Play Store, GSF, Chrome, Contacts, Gboard,
# Launcher, Clock and Calculator remain available. Re-asserting every boot is
# required: Telecom re-enables TelecomUi for user 0 each boot, Play can install
# config/extras after first boot, and app updates can reset disabled state.
for pkg in \
  com.android.dialer \
  com.android.messaging \
  com.android.server.telecomui \
  com.android.cellbroadcastreceiver \
  com.android.cellbroadcastreceiver.module \
  com.android.smspush \
  com.android.bips \
  com.android.musicfx \
  com.android.egg \
  com.android.dreams.basic \
  com.android.dreams.phototable \
  com.android.wallpaper.livepicker \
  com.android.wallpaperbackup \
  com.android.printspooler \
  com.android.bluetoothmidiservice \
  com.android.simappdialog \
  com.android.stk \
  com.android.devicediagnostics \
  com.android.dynsystem \
  org.lineageos.aperture; do
 /system/bin/pm disable-user --user 0 "$pkg" >/dev/null 2>&1 || true
 /system/bin/am force-stop "$pkg" >/dev/null 2>&1 || true
done
if /system/bin/pm path com.google.android.gms >/dev/null 2>&1; then
 for pkg in \
  com.google.android.googlequicksearchbox \
  com.google.android.apps.turbo \
  com.google.android.turboadapter \
  com.google.android.gms.location.history \
  com.google.android.configupdater \
  com.google.android.partnersetup \
  com.google.android.settings.intelligence \
  com.google.android.projection.gearhead \
  com.google.android.apps.restore \
  com.google.android.apps.setupwizard.searchselector \
  com.google.android.apps.work.clouddpc \
  com.google.android.flipendo \
  com.google.android.apps.aiwallpapers \
  com.google.android.apps.emojiwallpaper \
  com.google.android.apps.magicportrait \
  com.google.android.tag \
  com.google.android.as \
  com.google.android.apps.wellbeing \
  com.google.android.printservice.recommendation \
  com.google.android.apps.googlecamera.fishfood \
  com.google.android.wallpaper.effects \
  com.google.android.setupwizard \
  com.google.android.pixel.setupwizard \
  android.autoinstalls.config.google.nexus \
  com.google.android.marvin.talkback \
  com.google.android.accessibility.switchaccess; do
  /system/bin/pm disable-user --user 0 "$pkg" >/dev/null 2>&1 || true
  /system/bin/am force-stop "$pkg" >/dev/null 2>&1 || true
 done
fi
# Provider and setup defaults that only need to run once per data volume.
apps_marker=/data/misc/infinity-apps-lean-v4
if [ ! -f "$apps_marker" ]; then
 if /system/bin/pm path com.google.android.gms >/dev/null 2>&1; then
  # Keep screenshot markup functional (lean-v2 disabled it on existing volumes).
  /system/bin/pm enable --user 0 com.google.android.markup >/dev/null 2>&1 || true
  # Setup Wizard normally selects the default IME; the stripped container flow
  # does not, and Gboard can boot in disabled-until-used state.
  /system/bin/pm enable --user 0 com.google.android.inputmethod.latin >/dev/null 2>&1 || true
  $BB sleep 1
  /system/bin/ime enable --user 0 com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME >/dev/null 2>&1 || true
  /system/bin/ime set --user 0 com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME >/dev/null 2>&1 || true
  # Baseline verifier settings (stock default is enabled); actual Play Protect
  # scanning depends on Play Store sign-in and its UI toggle.
  /system/bin/settings put global package_verifier_enable 1 >/dev/null 2>&1 || true
  /system/bin/settings put secure package_verifier_user_consent 1 >/dev/null 2>&1 || true
 fi
 $BB touch "$apps_marker"
fi
# TrustInterfaceService runs at PHASE_BOOT_COMPLETED and may race this service
# on first boot. Once per data volume, re-apply the preference and cancel any
# alert after system_server has finished booting, then leave the launcher
# foreground.
trust_marker=/data/misc/infinity-trust-warnings-v1
if [ ! -f "$trust_marker" ]; then
 /system/bin/settings put --lineage secure trust_warnings 4 >/dev/null 2>&1 || true
 $BB sleep 4
 /system/bin/service call lineagetrust 2 i32 1 >/dev/null 2>&1 || true
 $BB touch "$trust_marker"
fi
# No battery hardware exists. dumpsys battery state is in-memory only, so set a
# deterministic charging state every boot; SystemUI otherwise draws '?'.
# Order matters: mark AC powered and 100% BEFORE present=1, otherwise
# BatteryService sees present with level 0 and critically-low-battery shutdown.
/system/bin/dumpsys battery set ac 1 >/dev/null 2>&1 || true
/system/bin/dumpsys battery set level 100 >/dev/null 2>&1 || true
/system/bin/dumpsys battery set status 2 >/dev/null 2>&1 || true
/system/bin/dumpsys battery set present 1 >/dev/null 2>&1 || true
# One-time UI defaults for a headless container in IST: manual timezone and
# brightness (no NITZ or light sensor), screensaver/lockscreen-sound/taskbar
# education leftovers cleared.
ui_marker=/data/misc/infinity-ui-defaults-v1
if [ ! -f "$ui_marker" ]; then
 /system/bin/settings put global auto_time_zone 0 >/dev/null 2>&1 || true
 /system/bin/setprop persist.sys.timezone Asia/Kolkata >/dev/null 2>&1 || true
 /system/bin/settings put system screen_brightness_mode 0 >/dev/null 2>&1 || true
 /system/bin/settings put system screen_brightness 180 >/dev/null 2>&1 || true
 /system/bin/settings put secure screensaver_activate_on_sleep 0 >/dev/null 2>&1 || true
 /system/bin/settings put secure screensaver_activate_on_dock 0 >/dev/null 2>&1 || true
 /system/bin/settings put system lockscreen_sounds_enabled 0 >/dev/null 2>&1 || true
 /system/bin/settings put secure launcher_taskbar_education_showing 0 >/dev/null 2>&1 || true
 $BB touch "$ui_marker"
fi
/system/bin/wm dismiss-keyguard >/dev/null 2>&1 || true
/system/bin/cmd statusbar collapse >/dev/null 2>&1 || true
/system/bin/input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
# Play Store installs its Play Auto Install config shortly after first boot,
# after the lean block above ran. Catch it when it appears; disabled-user stays
# sticky across updates, so later boots only re-check it once.
if /system/bin/pm path com.google.android.gms >/dev/null 2>&1; then
 tries=0
 while [ "$tries" -lt 20 ]; do
  if /system/bin/pm path android.autoinstalls.config.google.nexus >/dev/null 2>&1; then
   /system/bin/pm disable-user --user 0 android.autoinstalls.config.google.nexus >/dev/null 2>&1 || true
   /system/bin/am force-stop android.autoinstalls.config.google.nexus >/dev/null 2>&1 || true
   /system/bin/pm list packages -d --user 0 2>/dev/null | $BB grep -qx 'package:android.autoinstalls.config.google.nexus' && break
  fi
  $BB sleep 3
  tries=$((tries + 1))
 done
fi
