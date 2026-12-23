#!/bin/bash
# 에뮬레이터에서 '전용 화면(잠금 꺼짐)' 동작을 실제로 잰다:
#   1) 화면 맨 아래에서 위로 밀어 ◀ ● ■ 버튼 줄을 꺼낸 뒤 얼마 만에 다시 숨는지 (화면 아래쪽을 찍어 밀기 전과 비교)
#   2) ● (홈) · ■ (최근 앱) 으로 빠져나간 뒤 일정판이 얼마 만에 다시 맨 앞에 오는지
# 기기처럼 3버튼 줄로 바꾸고 '다른 앱 위에 표시' 를 허용한 상태에서 잰다.
set -u
OUT="$1"; mkdir -p "$OUT"
PKG=kr.tossfront.calendar
adb shell cmd overlay enable com.android.internal.systemui.navbar.threebutton || true
sleep 3
adb shell appops set $PKG SYSTEM_ALERT_WINDOW allow
echo "== 블루투스 권한 부여: $(adb shell pm grant $PKG android.permission.BLUETOOTH_CONNECT 2>&1 | tr -d "\r") / $(adb shell pm grant $PKG android.permission.BLUETOOTH_ADVERTISE 2>&1 | tr -d "\r") / $(adb shell dumpsys package $PKG | grep -E "BLUETOOTH_(CONNECT|ADVERTISE): granted" | tr -d " \r" | tr "\n" " ")"
adb shell am force-stop $PKG
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 15                                   # 화면 준비 + 잠금 화면 서비스 시작
# 시작 조건: 입력을 받는 창이 일정판이어야 한다 (에뮬레이터가 버튼 줄을 바꾸며 런처를 다시 띄워, 런처가 포커스를 쥔 채 남을 때가 있다)
focus() { adb shell dumpsys window | grep -m1 mCurrentFocus | tr -d "\r"; }
for i in 1 2 3; do
  focus | grep -q "$PKG" && break
  echo "::warning::시작 때 포커스가 일정판이 아님 ($i): $(focus)"
  adb shell am force-stop $PKG; sleep 2; adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 12
done
focus | grep -q "$PKG" || {
  echo "== 포커스 진단"; adb shell dumpsys window | tr -d "\r" | grep -E "mCurrentFocus|mFocusedApp|mFocusedWindow|mTopFullscreen|mDisplayFrozen|mTransitioning|mAnimatingRecents|isKeyguardShowing" | head -12
  adb shell dumpsys window windows | tr -d "\r" | grep -E "Window #|mViewVisibility|isOnScreen|isVisible|mHasSurface|mDrawState" | head -40
  adb shell dumpsys activity activities | tr -d "\r" | grep -E "^ *\* Task|Hist|state=|visibleRequested|mPausingActivity|Transition" | head -30
  adb logcat -d | grep -E "WindowManagerShell|ShellTransitions|Transition.*(timeout|stuck|abort)|ANR in" | tail -12; }
focus | grep -q "$PKG" || { echo "::error::일정판이 포커스를 받지 못했습니다: $(focus)"; exit 1; }
read -r W H < <(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' ')
echo "화면 ${W}x${H}"
top() { adb shell dumpsys activity activities | grep -m1 -E "topResumedActivity|mResumedActivity"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png"; }
fail=0

# ── 1) 버튼 줄 숨기기 ── 시스템이 보고하는 버튼 줄 표시 상태(dumpsys window)로 판정한다 (화면 사진은 에뮬레이터 그래픽 오류로 검게 찍힐 때가 있다)
navraw() { adb shell dumpsys window 2>/dev/null | tr -d '\r' | grep -iE "navigationBars|NavigationBar0" | grep -iE "visible|mClientVisible|isVisible|mHasSurface" | head -n 6; }
navvis() { navraw | grep -m1 -iE "type=navigationBars" | grep -oiE "[^a-z]visible=(true|false)" | head -1 | grep -oiE "true|false"; }
echo "== 밀기 전 버튼 줄 보고"; navraw | cut -c1-200
v0=$(navvis)
adb shell input swipe $((W / 2)) $((H - 2)) $((W / 2)) $((H - 420)) 120
sleep 0.05; v1=$(navvis); echo "== 민 직후"; navraw | cut -c1-200
sleep 0.35; v2=$(navvis); echo "== +0.4초"; navraw | cut -c1-200
sleep 2.5;  v3=$(navvis)
echo "::notice title=NAVBAR::버튼 줄 보임  밀기 전=${v0:-?}  민 직후=${v1:-?}  +0.4초=${v2:-?}  +3초=${v3:-?}"
if [ "$v1" = true ] && [ "$v2" != false ]; then echo "::error::버튼 줄이 0.4초 안에 숨지 않았습니다"; fail=1; fi
[ -n "$v1" ] || echo "::warning::시스템 보고에서 버튼 줄 상태를 읽지 못했습니다 (위 원문 참고)"

# ── 2) 손가락으로 오른쪽 밀기 → 키보드 패드 (실제 안드로이드 터치) ──
before=$(adb shell run-as $PKG cat files/tfcal_marks.txt 2>/dev/null | grep -c "TFCAL_KBD open")
adb shell input swipe $((W / 5)) $((H / 2)) $((W * 4 / 5)) $((H / 2)) 200
sleep 1.2
after=$(adb shell run-as $PKG cat files/tfcal_marks.txt 2>/dev/null | grep -c "TFCAL_KBD open")
echo "== 밀기 뒤 맨 앞 창: $(adb shell dumpsys window | grep -m1 mCurrentFocus | tr -d "\r")"
echo "== 밀기 뒤 맨 앞 화면: $(top | tr -d "\r")"
if [ "$after" -gt "$before" ]; then echo "::notice title=KBD::손가락 오른쪽 밀기 → 키보드 패드 열림"
else echo "::error::손가락으로 오른쪽으로 밀어도 키보드 패드가 열리지 않았습니다"; fail=1; fi
adb shell input swipe $((W * 4 / 5)) $((H / 2)) $((W / 5)) $((H / 2)) 200      # 왼쪽으로 밀어 일정판으로
sleep 1
echo "== 왼쪽 밀기 뒤 맨 앞 창: $(adb shell dumpsys window | grep -m1 mCurrentFocus | tr -d "\r")"

# ── 3) ● · ■ 로 나가면 다시 맨 앞으로 ──
for key in KEYCODE_HOME KEYCODE_APP_SWITCH; do
  adb shell input keyevent $key
  t0=$(date +%s%N); back=""
  sleep 0.1
  for i in $(seq 80); do
    if top | grep -q "$PKG"; then back=$(( ($(date +%s%N) - t0) / 1000000 )); break; fi
    sleep 0.1
  done
  if [ -n "$back" ]; then echo "::notice title=KIOSK::$key 뒤 ${back}ms 만에 일정판이 다시 맨 앞"
  else echo "::error::$key 뒤 8초 안에 일정판이 돌아오지 않았습니다 (맨 앞: $(top))"; fail=1; fi
  echo "  ($key 뒤) $(adb logcat -d -s TFCal | grep -E 'covered|bringBack' | tail -n 3 | tr '\n' ' ' | cut -c1-300)"
  sleep 2
done
# ── 4) 안드로이드가 앱을 죽여도 (플레이 서비스가 다시 시작될 때 등) 일정판이 스스로 다시 뜨는지 ──
pid=$(adb shell pidof $PKG | tr -d "\r"); adb shell kill -9 $pid; t0=$(date +%s%N); back=""
for i in $(seq 100); do
  np=$(adb shell pidof $PKG | tr -d "\r"); [ -n "$np" ] && [ "$np" != "$pid" ] && top | grep -q "$PKG" && { back=$(( ($(date +%s%N) - t0) / 1000000 )); break; }
  sleep 0.2
done
if [ -n "$back" ]; then echo "::notice title=KILL::앱이 죽은 뒤 ${back}ms 만에 일정판이 다시 뜸"
else echo "::error::앱이 죽은 뒤 20초 안에 일정판이 다시 뜨지 않았습니다"; fail=1; fi
shot k4
adb logcat -d -s TFCal | tail -n 20 > "$OUT/kiosk-tfcal.log"
echo "== 다시 띄우기 기록"; grep -E "covered|bringBack" "$OUT/kiosk-tfcal.log" | tail -n 12 | cut -c1-160
[ "$fail" = 0 ] && echo "전용 화면 시험 통과"
exit $fail
