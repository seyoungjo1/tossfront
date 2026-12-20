#!/bin/bash
# 시험용 가짜 rkdeveloptool. 상태는 $FAKE_DEV 폴더(가짜 sysfs 의 장치 한 개)와 $FAKE_EMMC(가짜 eMMC 파일)에 둔다.
#   rl LBA COUNT FILE : 가짜 eMMC 에서 읽기     wl LBA FILE : 쓰기     rd : 재부팅(순정 Loader 상태는 유지하지 않고 사라짐)
set -u
echo "rk $*" >> "$FAKE_LOG"
case "$1" in
    rl) dd if="$FAKE_EMMC" of="$4" bs=512 skip="$2" count="$3" status=none ;;
    wl) dd if="$3" of="$FAKE_EMMC" bs=512 seek="$2" conv=notrunc status=none ;;
    rd) rm -rf "$FAKE_DEV"; echo "rebooted" >> "$FAKE_LOG" ;;
    *) exit 1 ;;
esac
