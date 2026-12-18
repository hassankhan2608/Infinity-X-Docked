#!/bin/bash
# Patch Infinity-X 4.x Android 17 services.jar:
# AppProfiler$ProcessCpuThread busy-loops after ~74.57 h uptime because
# MONITOR_CPU_USAGE is compiled out and mLastCpuTime is never updated.
# Set mLastCpuTime at the start of updateCpuStatsNow() so ProcessCpuThread waits.
set -euo pipefail
in=${1:?input services.jar}
out=${2:?output services.jar}
project=$(cd "$(dirname "$0")" && pwd)
tools=${SMALI_TOOLS:-$project/artifacts/smali-tools}
shopt -s nullglob
jars=("$tools"/*.jar)
if (( ${#jars[@]} == 0 )); then
 echo "Missing smali tools in $tools; run ./prepare or set SMALI_TOOLS." >&2
 exit 1
fi
command -v java >/dev/null || { echo "java runtime is required to patch services.jar" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/dex"
(cd "$work/dex" && unzip -q "$in" 'classes*.dex')
# AppProfiler is in classes.dex for the Infinity-X 4.3 GSI variants.
test -f "$work/dex/classes.dex"
java -Xmx2g -cp "$tools/*" org.jf.baksmali.Main d --api 37 -j 2 \
 -o "$work/smali" "$work/dex/classes.dex" >/dev/null
python3 - "$work/smali/com/android/server/am/AppProfiler.smali" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
start = s.index('.method public updateCpuStatsNow()V')
end = s.index('.end method', start) + len('.end method')
method = s[start:end]
old = """    invoke-static {}, Landroid/os/SystemClock;->uptimeMillis()J

    move-result-wide v1
"""
new = """    invoke-static {}, Landroid/os/SystemClock;->uptimeMillis()J

    move-result-wide v1

    iget-object v3, p0, Lcom/android/server/am/AppProfiler;->mLastCpuTime:Ljava/util/concurrent/atomic/AtomicLong;

    invoke-virtual {v3, v1, v2}, Ljava/util/concurrent/atomic/AtomicLong;->set(J)V
"""
if method.count(old) != 1:
    raise SystemExit(f"unexpected AppProfiler patch match count: {method.count(old)}")
s = s[:start] + method.replace(old, new) + s[end:]
open(p, 'w').write(s)
PY
java -Xmx2g -cp "$tools/*" org.jf.smali.Main a --api 37 -j 2 \
 -o "$work/classes.dex" "$work/smali" >/dev/null
python3 - "$in" "$out" "$work/classes.dex" <<'PY'
import sys, zipfile
src, dst, patched = sys.argv[1], sys.argv[2], sys.argv[3]
dex = open(patched, 'rb').read()
with zipfile.ZipFile(src) as zin, zipfile.ZipFile(dst, 'w') as zout:
    found = False
    for info in zin.infolist():
        if info.filename == 'classes.dex':
            data = dex
            found = True
        else:
            data = zin.read(info.filename)
        zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
        zi.compress_type = info.compress_type
        zi.external_attr = info.external_attr
        zi.internal_attr = info.internal_attr
        zi.create_system = info.create_system
        zi.comment = info.comment
        zi.extra = info.extra
        zout.writestr(zi, data)
    if not found:
        raise SystemExit('classes.dex not found in services.jar')
PY
