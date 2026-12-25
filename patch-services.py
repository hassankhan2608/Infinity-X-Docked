#!/usr/bin/env python3
"""Patch the Infinity-X 4.x Android 17 services.jar pinned in ./variant.

1. AppProfiler$ProcessCpuThread busy-loops at 100% of a core once host uptime
   passes ~74.57 h, because MONITOR_CPU_USAGE is compiled out and mLastCpuTime
   is never updated. Set mLastCpuTime at the start of updateCpuStatsNow().
2. WindowManagerService$SettingsObserver.updateDisableSecureWindows() returns
   early unless ro.debuggable=1, so Settings.Secure.disable_secure_windows is
   ignored on user builds and FLAG_SECURE windows (WhatsApp two-step PIN, Google
   sign-in, Chrome incognito) stay black in screenshots and scrcpy. Drop that
   gate; the setting still defaults to off until infinity-net.sh turns it on.

Usage: patch-services.py IN.jar OUT.jar
Tools: artifacts/smali-tools (./prepare), or SMALI_TOOLS=<dir>. Needs java.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

PROJECT = Path(__file__).resolve().parent
TOOLS = Path(os.environ.get("SMALI_TOOLS", PROJECT / "artifacts" / "smali-tools"))


def method_span(smali, signature):
    start = smali.index(f".method {signature}")
    end = smali.index(".end method", start) + len(".end method")
    return start, end


def patch_app_profiler(smali):
    start, end = method_span(smali, "public updateCpuStatsNow()V")
    method = smali[start:end]
    old = (
        "    invoke-static {}, Landroid/os/SystemClock;->uptimeMillis()J\n\n"
        "    move-result-wide v1\n"
    )
    new = old + (
        "\n    iget-object v3, p0, Lcom/android/server/am/AppProfiler;->mLastCpuTime:"
        "Ljava/util/concurrent/atomic/AtomicLong;\n\n"
        "    invoke-virtual {v3, v1, v2}, Ljava/util/concurrent/atomic/AtomicLong;->set(J)V\n"
    )
    if method.count(old) != 1:
        raise SystemExit(f"unexpected AppProfiler patch match count: {method.count(old)}")
    return smali[:start] + method.replace(old, new) + smali[end:]


# const/4 v1 is kept: it is reused as the getIntForUser default and the result.
DEBUGGABLE_GATE = re.compile(
    r'    const-string v0, "ro\.debuggable"\s+'
    r"(    const/4 v1, 0x0)\s+"
    r"    invoke-static \{v0, v1\}, Landroid/os/SystemProperties;->getBoolean"
    r"\(Ljava/lang/String;Z\)Z\s+"
    r"    move-result v0\s+"
    r"    if-nez v0, :\w+\s+"
    r"    goto :\w+\s+"
)


def patch_secure_windows(smali):
    start, end = method_span(smali, "public updateDisableSecureWindows()V")
    method, count = DEBUGGABLE_GATE.subn(lambda m: m.group(1) + "\n\n", smali[start:end])
    if count != 1:
        raise SystemExit(f"unexpected secure-windows patch match count: {count}")
    return smali[:start] + method + smali[end:]


# (dex in services.jar, smali path of the class in that dex, patch)
PATCHES = (
    ("classes.dex", "com/android/server/am/AppProfiler.smali", patch_app_profiler),
    (
        "classes3.dex",
        "com/android/server/wm/WindowManagerService$SettingsObserver.smali",
        patch_secure_windows,
    ),
)


def java(main_class, *args):
    subprocess.run(
        ["java", "-Xmx2g", "-cp", f"{TOOLS}/*", main_class, *args],
        check=True,
        stdout=subprocess.DEVNULL,
    )


def patch_dex(dex_bytes, patches, work):
    source = work / "in.dex"
    source.write_bytes(dex_bytes)
    smali_dir = work / "smali"
    java("org.jf.baksmali.Main", "d", "--api", "37", "-j", "2", "-o", str(smali_dir), str(source))
    for _, smali_path, patch in patches:
        path = smali_dir / smali_path
        path.write_text(patch(path.read_text(encoding="utf-8")), encoding="utf-8")
    patched = work / "out.dex"
    java("org.jf.smali.Main", "a", "--api", "37", "-j", "2", "-o", str(patched), str(smali_dir))
    return patched.read_bytes()


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src, dst = Path(sys.argv[1]), Path(sys.argv[2])
    if not any(TOOLS.glob("*.jar")):
        raise SystemExit(f"Missing smali tools in {TOOLS}; run ./prepare or set SMALI_TOOLS.")
    if shutil.which("java") is None:
        raise SystemExit("java runtime is required to patch services.jar")
    patched = {}
    with zipfile.ZipFile(src) as zin, tempfile.TemporaryDirectory() as tmp:
        for dex in sorted({patch[0] for patch in PATCHES}):
            work = Path(tmp) / dex
            work.mkdir()
            patched[dex] = patch_dex(
                zin.read(dex), [patch for patch in PATCHES if patch[0] == dex], work
            )
        with zipfile.ZipFile(dst, "w") as zout:
            zout.comment = zin.comment
            for info in zin.infolist():
                zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                zi.compress_type = info.compress_type
                zi.external_attr = info.external_attr
                zi.internal_attr = info.internal_attr
                zi.create_system = info.create_system
                zi.comment = info.comment
                zi.extra = info.extra
                if info.filename.endswith(".dex"):
                    # ART maps stored dex files directly only when 4-byte aligned;
                    # otherwise every process extracts a private copy.
                    data_start = zout.start_dir + 30 + len(info.filename) + len(zi.extra)
                    zi.extra += bytes(-data_start % 4)
                zout.writestr(zi, patched.get(info.filename) or zin.read(info.filename))


if __name__ == "__main__":
    main()
