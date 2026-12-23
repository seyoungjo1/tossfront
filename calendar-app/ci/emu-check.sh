#!/bin/bash
# 에뮬레이터에서 일정판 APK 를 띄워 본다: 설치 → 실행 → 화면 준비(TFCAL_READY) · 화면 오류 없음 · 뒤로 가기로 안 나감 · 화면 찍기
set -u
APK="$1"; OUT="$2"; mkdir -p "$OUT"
adb wait-for-device
adb shell settings put global window_animation_scale 0; adb shell settings put global transition_animation_scale 0
adb shell 'setprop persist.sys.timezone Asia/Seoul' || true
# 시계를 낮 10시로 고정: 밤에 돌면 절전 화면이 일정판을 덮어 터치 시험이 막힌다
adb root >/dev/null 2>&1; sleep 2; adb wait-for-device
adb shell settings put global auto_time 0; adb shell "date $(date +%m%d)1000$(date +%Y).00"; adb shell date
adb shell settings put secure immersive_mode_confirmations confirmed    # "전체 화면" 안내 창이 일정판 앞을 막지 않게
adb shell settings put global hide_error_dialogs 1      # 에뮬레이터 홈 화면 앱의 "응답 없음" 창이 앞을 막지 않게
# 부팅 직후 구글 앱들이 한꺼번에 도는 동안은 재지 않는다: 부하가 가라앉을 때까지 (최대 2분)
for i in $(seq 24); do l=$(adb shell cat /proc/loadavg | cut -d' ' -f1); [ "${l%.*}" -lt 4 ] && break; sleep 5; done; echo "부하 $l (${i}번째 확인)"
adb install -r "$APK" || exit 1
adb shell appops set kr.tossfront.calendar REQUEST_INSTALL_PACKAGES allow      # 자동 업데이트 안내 창이 시험을 가리지 않게
adb logcat -G 16M || true                        # 에뮬레이터의 구글 앱들이 기록을 쏟아내 버퍼가 넘치지 않게
adb logcat -c
adb logcat -s TFCal:V > "$OUT/tfcal-stream.log" 2>/dev/null &   # 일정판 기록만 처음부터 따로 받아 둔다 (버퍼가 넘쳐도 안 잃게)
STREAM=$!
adb shell am start -W -n kr.tossfront.calendar/.MainActivity
ok=""
for i in $(seq 90); do
  if adb shell run-as kr.tossfront.calendar cat files/tfcal_marks.txt 2>/dev/null | grep -q TFCAL_READY \
     || grep -q TFCAL_READY "$OUT/tfcal-stream.log" 2>/dev/null; then ok=1; break; fi
  if ! kill -0 $STREAM 2>/dev/null; then adb logcat -s TFCal:V >> "$OUT/tfcal-stream.log" 2>/dev/null & STREAM=$!; fi   # 따로 받기가 끊겼으면 다시
  sleep 2
done
sleep 4
adb exec-out screencap -p > "$OUT/screen.png"
adb shell input keyevent KEYCODE_BACK; sleep 2
top=$(adb shell dumpsys activity activities | grep -m1 -E "mResumedActivity|topResumedActivity" || true)
kill $STREAM 2>/dev/null; cp "$OUT/tfcal-stream.log" "$OUT/tfcal.log"
adb logcat -d > "$OUT/logcat.txt"
echo "== TFCal 로그"; cat "$OUT/tfcal.log"
echo "== 맨 위 화면: $top"
adb shell run-as kr.tossfront.calendar cat files/tfcal_marks.txt > "$OUT/marks.txt" 2>/dev/null || true
ready=$(grep -m1 -o 'TFCAL_READY[^@]*' "$OUT/marks.txt" "$OUT/tfcal.log" 2>/dev/null | head -1 | sed 's/^[^:]*://' || true)
e1=$(grep -c "console ERROR" "$OUT/tfcal.log" 2>/dev/null); e2=$(grep -vcE "^TFCAL_(READY|KBD|ZOOM)|^$" "$OUT/marks.txt" 2>/dev/null)
errs=$(( ${e1:-0} + ${e2:-0} ))
echo "::notice title=TFCAL::ready='${ready}' console_errors=${errs} top='${top}'"
# 원인을 찾을 수 있게 앱 로그 끝부분을 결과 메모로도 남긴다 (로그 파일을 못 받는 곳에서도 보이게)
tail -n 15 "$OUT/tfcal.log" | sed 's/%/%25/g' | while IFS= read -r line; do echo "::notice title=TFCAL-LOG::${line}"; done
grep -E "chromium|WebView|AndroidRuntime|FATAL" "$OUT/logcat.txt" | grep -iE "error|fatal|exception" | tail -n 8 | while IFS= read -r line; do echo "::notice title=LOGCAT::${line}"; done
if [ -z "$ok" ]; then
  echo "::error::화면 준비 표시(TFCAL_READY)가 나오지 않았습니다"
  python3 calendar-app/ci/shot.py notready || true
  echo "== 앱 프로세스: $(adb shell ps -A -o PID,ETIME,NAME | grep -E "tossfront|webview|sandboxed" | tr -d "\r" | tr "\n" "|")"
  echo "== marks: $(adb shell run-as kr.tossfront.calendar cat files/tfcal_marks.txt 2>&1 | head -3)"
  adb logcat -d | grep -aE " (chromium|cr_|TFCal|WebView|ActivityManager: (Kill|Start proc|Process))" | grep -aE "tossfront|chromium|TFCal|webview" | cut -c1-220 | tail -25
  echo "== 진단: 시스템 기록 줄 수 $(wc -l < "$OUT/logcat.txt"), 일정판 시작 요청 $(grep -c 'START u0.*kr.tossfront.calendar' "$OUT/logcat.txt"), bringBack $(grep -c bringBack "$OUT/logcat.txt"), covered $(grep -c covered "$OUT/logcat.txt")"
  echo "== 기록을 가장 많이 남긴 태그"; awk '{print $5" "$6}' "$OUT/logcat.txt" | sort | uniq -c | sort -rn | head -n 8
  echo "== 가장 흔한 줄 (숫자 지움)"; cut -c33- "$OUT/logcat.txt" | sed -E 's/[0-9]+/N/g' | sort | uniq -c | sort -rn | head -n 6 | cut -c1-200
  grep -E "kr.tossfront.calendar|TFCal|chromium" "$OUT/logcat.txt" | tail -n 15 | cut -c1-200
  exit 1
fi
[ "$errs" = "0" ] || { echo "::error::화면 오류 ${errs}건"; { grep "console ERROR" "$OUT/tfcal.log"; grep -v -E "^TFCAL_(READY|KBD|ZOOM)" "$OUT/marks.txt"; } | head -5 | sed 's/^/::error::/'; exit 1; }
echo "$top" | grep -q kr.tossfront.calendar || { echo "::error::뒤로 가기 뒤 앱이 맨 위에 없습니다"; exit 1; }
echo "모두 통과"
