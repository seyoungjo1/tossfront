#!/usr/bin/env bash
# 자동 업데이트를 실제로 해 본다: 옛 버전을 깔고, 시험용 서버에 새 버전을 올려 두면 스스로 바뀌고 일정판이 다시 뜨는지.
# 허용 안 됨 · 파일 변조 · 다른 서명은 설치하지 않아야 한다.
set -u
OLD=$1; NEW=$2; PKG=kr.tossfront.calendar; D=$(mktemp -d); fail=0
say() { if [ "$1" = 0 ]; then echo "::notice::통과 $2"; else echo "::error::실패 $2 — $(trace | tail -3 | tr '\n' '/')"; fail=1; fi; }
trace() { adb shell run-as $PKG cat files/update_trace.txt 2>/dev/null | tr -d '\r'; }
ver() { adb shell dumpsys package $PKG | grep -m1 versionName | tr -d ' \r' | cut -d= -f2; }
json() { echo "{\"version\":\"1.0.1\",\"code\":1000001,\"sha256\":\"$1\",\"file\":\"app.apk\",\"note\":\"시험\"}" > "$D/version.json"; }
start() { adb shell am force-stop $PKG; adb shell run-as $PKG rm -f files/update_trace.txt; adb shell am start -W -n $PKG/.MainActivity >/dev/null; }
wait_for() { for i in $(seq "$2"); do trace | grep -q "$1" && return 0; sleep 1; done; return 1; }
adb root >/dev/null 2>&1; sleep 2; adb wait-for-device
adb shell settings put global auto_time 0; adb shell "date $(date +%m%d)1000$(date +%Y).00" >/dev/null
adb shell settings put global hide_error_dialogs 1; adb shell settings put secure immersive_mode_confirmations confirmed
adb install -r "$OLD" || exit 1
adb shell appops set $PKG SYSTEM_ALERT_WINDOW allow
(cd "$D" && python3 -m http.server 8099 >/dev/null 2>&1) & srv=$!
adb reverse tcp:8099 tcp:8099
adb shell "run-as $PKG sh -c 'mkdir -p files; echo http://localhost:8099/ > files/update_url.txt'"

echo "== 1) 자동 설치를 허용하지 않은 상태"
cp "$NEW" "$D/app.apk"; good=$(sha256sum "$NEW" | cut -d' ' -f1); json "$good"; start
wait_for "허용이 필요" 60; say $? "허용 전에는 설치하지 않고 알려 줌"; [ "$(ver)" = 1.0.0 ]; say $? "버전 그대로 ($(ver))"
adb shell appops set $PKG REQUEST_INSTALL_PACKAGES allow

echo "== 2) 파일이 바뀐 경우"
json "$(printf 0%.0s $(seq 64))"; start
wait_for "원본과 다릅니다" 60; say $? "지문이 다르면 거절"

echo "== 3) 다른 사람이 서명한 경우"
keytool -genkeypair -keystore "$D/../x$$.jks" -storepass 123456 -keypass 123456 -alias x -keyalg RSA -dname CN=x >/dev/null 2>&1
"$(ls -d "$ANDROID_HOME"/build-tools/*/ | sort -V | tail -1)apksigner" sign --ks "$D/../x$$.jks" --ks-pass pass:123456 --out "$D/app.apk" "$NEW"
json "$(sha256sum "$D/app.apk" | cut -d' ' -f1)"; start
wait_for "서명이 다릅니다" 60; say $? "서명이 다르면 거절"; [ "$(ver)" = 1.0.0 ]; say $? "버전 그대로 ($(ver))"

echo "== 4) 정상: 아무것도 누르지 않음"
cp "$NEW" "$D/app.apk"; json "$good"; r0=$(adb shell run-as $PKG cat files/tfcal_marks.txt 2>/dev/null | grep -c TFCAL_READY); start; t0=$(date +%s)
for i in $(seq 90); do [ "$(ver)" = 1.0.1 ] && break; sleep 1; done
[ "$(ver)" = 1.0.1 ]; say $? "스스로 새 버전으로 바뀜 ($(ver), $(( $(date +%s) - t0 ))초)"
for i in $(seq 60); do n=$(adb shell run-as $PKG cat files/tfcal_marks.txt | grep -c TFCAL_READY); [ "$n" -ge $((r0 + 2)) ] && break; sleep 1; done
[ "$n" -ge $((r0 + 2)) ]; say $? "새 버전 일정판이 화면까지 그려짐 (준비 표시 $r0 → $n)"
adb shell dumpsys activity activities | grep topResumedActivity | grep -q $PKG; say $? "일정판이 맨 앞"
wait_for "최신 버전입니다" 60; say $? "새 버전이 스스로 최신임을 확인"
python3 calendar-app/ci/shot.py update-end 2>/dev/null
echo "== 업데이트 기록"; trace; kill $srv; [ $fail = 0 ] && echo "업데이트 시험 통과"; exit $fail
