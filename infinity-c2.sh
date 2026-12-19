#!/system/bin/sh
# Runs from vendor redroid.c2.rc when ro.boot.use_redroid_c2=1. On guest
# rendering (/dev/dma_heap/system present) drop the BLOB pool so the software
# H.264 encoder used by scrcpy works. The ro.boot.redroid_gpu_mode property name
# is read by vendor hooks and must stay.
setprop debug.stagefright.c2inputsurface -1
setprop debug.stagefright.ccodec 4
if [ "$(getprop ro.boot.redroid_gpu_mode guest)" = guest ] && [ -e /dev/dma_heap/system ]; then
    setprop debug.stagefright.c2-poolmask 327680
else
    setprop debug.stagefright.c2-poolmask 851968
fi
