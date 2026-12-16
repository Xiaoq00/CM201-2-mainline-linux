#!/bin/sh
swapon --show=NAME --noheadings | grep -q '^/dev/zram0$' && swapoff /dev/zram0 || true
zramctl --stop /dev/zram0 2>/dev/null || true