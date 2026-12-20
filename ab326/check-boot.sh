#!/bin/bash
# RAM reader 진입 때 이미 읽어 둔 boot 영역 사본으로, 백업이 끝나기 전에 boot 가 가이드와 어떻게 다른지 본다.
# 기기·인터넷을 쓰지 않고 파일만 읽는다.  사용(Windows PowerShell):
#   wsl -d tossfront-ab326 -u root -- bash /mnt/c/tossfront/ab326/check-boot.sh
here="$(cd "$(dirname "$0")" && pwd)"
plf=/root/tossfront-ab326/plf-tools
boot="$(ls -t "$plf"/debian/out/reader-entry-*/boot-read1.img 2> /dev/null | head -n 1)"
[ -n "$boot" ] || { echo "boot 사본을 찾지 못했습니다 ($plf/debian/out/reader-entry-*/boot-read1.img)"; exit 1; }
echo "사본: $boot"
python3 "$here/inspect_backup.py" --boot "$plf" "$boot"
