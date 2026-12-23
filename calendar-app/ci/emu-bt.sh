#!/usr/bin/env bash
# 에뮬레이터의 블루투스(netsim)에 가상 PC 를 붙여 키보드 패드를 끝까지 시험한다.
set -u
APK=$1; PC=${2:-bt_pc.py}; PKG=kr.tossfront.calendar
# 시계를 낮 10시로 고정: 밤에 돌면 절전 화면이 일정판을 덮어 터치 시험이 막힌다
adb root >/dev/null 2>&1; sleep 2; adb wait-for-device
adb shell settings put global auto_time 0; adb shell "date $(date +%m%d)1000$(date +%Y).00"; adb shell date
adb shell settings put global hide_error_dialogs 1
adb logcat -G 16M; adb install -r "$APK"
adb shell pm grant $PKG android.permission.BLUETOOTH_CONNECT
adb shell pm grant $PKG android.permission.BLUETOOTH_ADVERTISE
adb shell appops set $PKG SYSTEM_ALERT_WINDOW allow
adb shell appops set $PKG REQUEST_INSTALL_PACKAGES allow      # 자동 업데이트 안내 창이 시험을 가리지 않게
if [ "$PC" = ble_pc.py ]; then      # 실제 기기(GSI)처럼 HID 장치 기능을 끈다
  adb shell cmd bluetooth_manager disable; sleep 4
  adb shell setprop bluetooth.profile.hid.device.enabled false; adb shell "pkill -f com.google.android.bluetooth; pkill -f com.android.bluetooth"; sleep 3
fi
adb shell cmd bluetooth_manager enable; sleep 5
adb shell settings put secure immersive_mode_confirmations confirmed      # "전체 화면" 안내 창이 패드를 덮지 않게
echo "== HID 장치 기능 설정: $(adb shell getprop | grep -i 'bluetooth.profile.hid' | tr -d '\r' | tr '\n' ' ')"
adb shell am start -W -n $PKG/.MainActivity
for i in $(seq 60); do adb shell run-as $PKG cat files/tfcal_marks.txt 2>/dev/null | grep -q TFCAL_READY && break; sleep 2; done
sleep 6
read -r W H <<< "$(adb shell wm size | tail -1 | grep -oE '[0-9]+x[0-9]+' | tr x ' ')"
adb shell input swipe $((W / 5)) $((H / 2)) $((W * 4 / 5)) $((H / 2)) 200; sleep 2
python3 calendar-app/ci/$PC; rc=$?
adb exec-out screencap -p > out-bt.png
echo "== 앱이 죽은 기록"; adb logcat -d -b crash | tail -40; adb logcat -d -b all | grep -aE "am_kill|am_proc_died|am_crash|am_anr|Process $PKG|Killing .*$PKG|Force stopping $PKG|lowmemorykiller.*$PKG" | tail -15
adb shell dumpsys activity exit-info $PKG | head -30
adb logcat -d | grep -iE "HidDevice|btif_hd|bta_hd|hidd_|TFCal *: kbd" | tail -60 > out-bt.log
[ $rc = 0 ] || tail -30 out-bt.log
exit $rc
