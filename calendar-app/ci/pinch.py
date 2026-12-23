"""Real two-finger pinch, double tap and input focus on the emulator's touch screen; compares the screen before and after.
usage: pinch.py <label>. Prints how much the screen changed and small screenshots."""
import base64, io, re, subprocess, sys, time
from PIL import Image, ImageChops, ImageStat
sh = lambda c: subprocess.run(['adb', 'shell', c], capture_output=True, text=True).stdout
def shot():
    return Image.open(io.BytesIO(subprocess.run(['adb', 'exec-out', 'screencap', '-p'], capture_output=True).stdout)).convert('RGB')
def show(name, im):
    im = im.copy(); im.thumbnail((240, 384)); b = io.BytesIO(); im.save(b, 'JPEG', quality=40); print('SHOT', name, base64.b64encode(b.getvalue()).decode())
label = sys.argv[1]
dev = None
for blk in sh('getevent -pl').split('add device')[1:]:
    if 'multi_touch_1"' in blk or ('ABS_MT_POSITION_X' in blk and dev is None):
        d = re.search(r'(/dev/input/event\d+)', blk)[1]; mx = int(re.search(r'ABS_MT_POSITION_X.*?max (\d+)', blk)[1]); my = int(re.search(r'ABS_MT_POSITION_Y.*?max (\d+)', blk)[1])
        dev = d
        if 'multi_touch_1"' in blk: break
W, H = map(int, re.findall(r'(\d+)x(\d+)', sh('wm size'))[-1])
print('touch device', dev, mx, my, W, H)
def ev(l): return ''.join(f'sendevent {dev} {a} {b} {c};' for a, b, c in l)
def pos(slot, x, y): return [(3, 47, slot), (3, 53, int(x * mx / W)), (3, 54, int(y * my / H))]
def pinch(cy):
    s = ev([(3, 47, 0), (3, 57, 11)] + pos(0, W/2 - 40, cy) + [(3, 58, 80), (3, 47, 1), (3, 57, 12)] + pos(1, W/2 + 40, cy) + [(3, 58, 80), (1, 330, 1), (0, 0, 0)])
    for i in range(1, 13): s += ev(pos(0, W/2 - 40 - i*22, cy) + pos(1, W/2 + 40 + i*22, cy) + [(0, 0, 0)])
    s += ev([(3, 47, 0), (3, 57, 4294967295), (3, 47, 1), (3, 57, 4294967295), (1, 330, 0), (0, 0, 0)])
    sh(s)
def diff(a, b):      # share of clearly different pixels, clock area and bars left out
    box = (0, int(H*.30), W, int(H*.95)); d = ImageChops.difference(a.crop(box), b.crop(box)).convert('L').point(lambda v: 255 if v > 40 else 0)
    return ImageStat.Stat(d).mean[0] / 255 * 100
PKG = 'kr.tossfront.calendar'
def front(): return PKG in sh("dumpsys activity activities | grep -m1 topResumedActivity") and PKG in sh('dumpsys window | grep -m1 mCurrentFocus')
def died():
    return sh(f"logcat -d -b events | grep -aE 'am_(kill|proc_died|crash|anr).*{PKG}' | tail -4; logcat -d -b crash | tail -25; logcat -d | grep -aE 'Killing [0-9]+:{PKG}|Force stopping {PKG}|Force removing.*{PKG}|OOM|lowmemorykiller.*{PKG}' | tail -6; dumpsys activity exit-info {PKG} | grep -aE 'reason=|description=|timestamp=' | head -4")
def ready():
    if front(): return True
    print(f'::warning::{label}: 일정판이 앞에 없음. 이유:\n' + died()); sh(f'am start -W -n {PKG}/.MainActivity'); time.sleep(12)
    return front()
def tap(x, y): sh(f'input tap {int(x)} {int(y)}')
def typing():
    """Settings -> the first text field (keyboard comes up; Android may zoom to the field) -> close keyboard and sheet."""
    tap(W*.913, H*.979); time.sleep(1.5); show(f'{label}-sheet', shot())
    nodes = sh('uiautomator dump /sdcard/u.xml >/dev/null; cat /sdcard/u.xml'); boxes = [list(map(int, re.findall(r'\d+', m))) for m in re.findall(r'class="android.widget.EditText"[^>]*bounds="([^"]*)"', nodes)]
    print('  입력칸', boxes[:4])
    for b in boxes[:2] or [[0, int(H*.2), W, int(H*.24)]]:
        tap((b[0]+b[2])/2, (b[1]+b[3])/2); time.sleep(2); print('  키보드', sh('dumpsys input_method | grep -m1 mInputShown').strip())
        show(f'{label}-typing', shot())
        if 'mInputShown=true' in sh('dumpsys input_method'): sh('input keyevent 4'); time.sleep(1)
    show(f'{label}-afterkeys', shot())
    sh('input keyevent 4'); time.sleep(1)
bad = 0
acts = [('pinch-list', lambda: pinch(H*.5)), ('pinch-month', lambda: pinch(H*.8)), ('pinch-top', lambda: pinch(H*.2)),
        ('doubletap', lambda: sh(f'input tap {W//2} {int(H*.33)} & sleep 0.08; input tap {W//2} {int(H*.33)}')), ('typing', typing)]
for name, act in acts:
    if not ready(): print(f'::error::{label}: 일정판을 앞에 두지 못했습니다'); bad += 1; continue
    a = shot(); act(); time.sleep(1.5); b = shot(); p = diff(a, b); f = front(); bad += p > 8 or not f
    print(f'::notice title={label}::{label} {name}: 화면 달라짐 {p:.1f}%, 일정판이 앞={f}'); show(f'{label}-{name}', b)
    if not f: print('  이유:', died())
m = sh(f'run-as {PKG} cat files/tfcal_marks.txt'); print('== marks', re.findall('TFCAL_ZOOM.*', m))
sys.exit(1 if bad and label == 'new' else 0)
