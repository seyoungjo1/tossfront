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
sh('settings put system pointer_location 0')
bad = 0
for name, act in (('pinch-list', lambda: pinch(H*.5)), ('pinch-month', lambda: pinch(H*.8)), ('doubletap', lambda: sh(f'input tap {W//2} {int(H*.33)} & sleep 0.08; input tap {W//2} {int(H*.33)}'))):
    a = shot(); act(); time.sleep(1.5); b = shot(); p = diff(a, b); bad += p > 8
    print(f'::notice title={label}::{name}: 화면 달라짐 {p:.1f}% {"← 확대됨(또는 화면이 바뀜)" if p > 8 else "그대로"}'); show(f'{label}-{name}', b)
m = sh('run-as kr.tossfront.calendar cat files/tfcal_marks.txt'); print('== marks', re.findall('TFCAL_ZOOM.*', m))
sys.exit(1 if bad and label == 'new' else 0)
