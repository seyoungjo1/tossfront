#!/bin/bash
# 에뮬레이터에서 '전용 화면(잠금 꺼짐)' 동작을 실제로 잰다:
#   1) 화면 맨 아래에서 위로 밀어 ◀ ● ■ 버튼 줄을 꺼낸 뒤 얼마 만에 다시 숨는지 (화면 아래쪽을 찍어 밀기 전과 비교)
#   2) ● (홈) · ■ (최근 앱) 으로 빠져나간 뒤 일정판이 얼마 만에 다시 맨 앞에 오는지
# 기기처럼 3버튼 줄로 바꾸고 '다른 앱 위에 표시' 를 허용한 상태에서 잰다.
set -u
OUT="$1"; mkdir -p "$OUT"
PKG=kr.tossfront.calendar
pip install -q pillow >/dev/null 2>&1 || true
adb shell cmd overlay enable com.android.internal.systemui.navbar.threebutton || true
sleep 3
adb shell appops set $PKG SYSTEM_ALERT_WINDOW allow
adb shell am force-stop $PKG
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 15                                   # 화면 준비 + 잠금 화면 서비스 시작
read -r W H < <(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' ')
echo "화면 ${W}x${H}"
top() { adb shell dumpsys activity activities | grep -m1 -E "topResumedActivity|mResumedActivity"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png"; }
fail=0

# ── 1) 버튼 줄 숨기기 ──
shot k0
adb shell input swipe $((W / 2)) $((H - 2)) $((W / 2)) $((H - 420)) 120
sleep 0.15; shot k1
sleep 0.6;  shot k2
sleep 2.5;  shot k3
python3 - "$OUT" <<'PY'
import sys
from PIL import Image, ImageChops
d = sys.argv[1]
def strip(n):
    im = Image.open('%s/%s.png' % (d, n)).convert('L')
    w, h = im.size
    return im.crop((0, int(h * 0.94), w, h))
def diff(a, b):
    x = ImageChops.difference(strip(a), strip(b)).getdata()
    return sum(x) / len(x)
d1, d2, d3 = diff('k0', 'k1'), diff('k0', 'k2'), diff('k0', 'k3')
print('아래쪽 차이(밀기 전 대비)  0.15초: %.1f   0.75초: %.1f   3초: %.1f' % (d1, d2, d3))
appeared, gone = d1 > 3, d2 < 1.5
print('::notice title=NAVBAR::버튼 줄 나타남=%s, 0.75초 안에 숨음=%s (차이 %.1f → %.1f)' % (appeared, gone, d1, d2))
open('%s/navbar.txt' % d, 'w').write('%d %d\n' % (appeared, gone))
PY
read -r appeared gone < "$OUT/navbar.txt"
[ "$appeared" = 1 ] || echo "::warning::밀어도 버튼 줄이 화면에 나타나지 않았습니다 (이 에뮬레이터에서는 숨김을 잴 수 없음)"
if [ "$appeared" = 1 ] && [ "$gone" != 1 ]; then echo "::error::버튼 줄이 0.75초 안에 숨지 않았습니다"; fail=1; fi

# ── 2) ● · ■ 로 나가면 다시 맨 앞으로 ──
for key in KEYCODE_HOME KEYCODE_APP_SWITCH; do
  adb shell input keyevent $key
  t0=$(date +%s%N); back=""
  sleep 0.3
  for i in $(seq 40); do
    if top | grep -q "$PKG"; then back=$(( ($(date +%s%N) - t0) / 1000000 )); break; fi
    sleep 0.2
  done
  if [ -n "$back" ]; then echo "::notice title=KIOSK::$key 뒤 ${back}ms 만에 일정판이 다시 맨 앞"
  else echo "::error::$key 뒤 8초 안에 일정판이 돌아오지 않았습니다 (맨 앞: $(top))"; fail=1; fi
  sleep 2
done
shot k4
adb logcat -d -s TFCal | tail -n 20 > "$OUT/kiosk-tfcal.log"
[ "$fail" = 0 ] && echo "전용 화면 시험 통과"
exit $fail
