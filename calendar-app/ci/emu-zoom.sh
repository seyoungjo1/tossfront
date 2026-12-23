#!/usr/bin/env bash
# 두 손가락 확대 · 두 번 누르기로 화면이 커지는지: 배포 중인 판(old)과 새 판(new)을 같은 에뮬레이터에서 비교
set -u
PKG=kr.tossfront.calendar
adb root >/dev/null; sleep 2; adb wait-for-device
adb shell settings put global auto_time 0; adb shell "date $(date +%m%d)1000$(date +%Y).00"
adb shell settings put secure immersive_mode_confirmations confirmed
echo "WebView: $(adb shell dumpsys webviewupdate | grep -m1 'Current WebView package')"
adb logcat -G 16M; rc=0
for v in old new; do
  adb uninstall $PKG >/dev/null 2>&1; adb install "$v.apk" || exit 1
  adb shell appops set $PKG SYSTEM_ALERT_WINDOW allow
  adb shell appops set $PKG REQUEST_INSTALL_PACKAGES allow      # 자동 업데이트 안내 창이 시험을 가리지 않게
  adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 25
  adb shell am force-stop $PKG; adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 12      # 첫 실행의 빈 화면 증상을 피한다
  python3 calendar-app/ci/pinch.py $v || rc=1
done
exit $rc
