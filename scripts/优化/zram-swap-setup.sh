#!/bin/sh
# zram 交换：1GB 压缩内存，优先级 100（高于 eMMC swapfile 的 10）
set -e
MODDIR=/usr/local/lib/boxmods

grep -q '^zsmalloc ' /proc/modules || insmod "$MODDIR/zsmalloc.ko"
grep -q '^zram ' /proc/modules || insmod "$MODDIR/zram.ko"

# 模块加载后 /dev/zram0 会自动出现但容量为 0，必须显式设容量
CUR=$(cat /sys/block/zram0/disksize 2>/dev/null || echo 0)
if [ "$CUR" = "0" ] || [ -z "$CUR" ]; then
    zramctl /dev/zram0 --size 1024M --algorithm lzo-rle
fi

if ! swapon --show=NAME --noheadings 2>/dev/null | grep -q '^/dev/zram0$'; then
    mkswap /dev/zram0 >/dev/null
    swapon -p 100 /dev/zram0
fi
echo "zram swap ready: $(zramctl -n -o NAME,DISKSIZE,ALGORITHM /dev/zram0)"