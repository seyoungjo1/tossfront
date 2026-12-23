"""A virtual PC (Bumble, over the Android emulator's netsim radio) that pairs with the board and uses it as a keyboard.
Checks the whole path on a real Android Bluetooth stack: register -> pair -> keyboard connection -> key reports.
It is not Windows and not the Toss Front's own Bluetooth chip: those still need the real device."""
import asyncio, glob, os, re, subprocess, sys, time
from bumble import hci, sdp
from bumble.core import BT_BR_EDR_TRANSPORT, BT_HUMAN_INTERFACE_DEVICE_SERVICE
from bumble.device import Device, DeviceConfiguration
from bumble.hid import Host as HidHost
from bumble.transport import open_transport

PKG = 'kr.tossfront.calendar'
fails = 0


def ok(name, cond, extra=''):
    global fails
    fails += 0 if cond else 1
    print(('::notice::통과 ' if cond else '::error::실패 ') + name + (f' — {extra}' if extra else ''), flush=True)
    return cond


def adb(*a):
    return subprocess.run(['adb', 'shell', *a], capture_output=True, text=True, timeout=60).stdout.strip()


def trace():
    return adb('run-as', PKG, 'cat', 'files/kbd_trace.txt')


def nodes():
    adb('uiautomator', 'dump', '/sdcard/u.xml')
    x = adb('cat', '/sdcard/u.xml')
    out = []
    for m in re.finditer(r'<node [^>]*>', x):
        n = m.group(0)
        g = lambda k: (re.search(k + r'="([^"]*)"', n) or [0, ''])[1]
        b = list(map(int, re.findall(r'\d+', g('bounds'))))
        if len(b) == 4:
            out.append((g('text') or g('content-desc'), (b[0] + b[2]) // 2, (b[1] + b[3]) // 2))
    return out


def tap(pattern, quiet=False):
    for t, x, y in nodes():
        if re.search(pattern, t, re.I):
            adb('input', 'tap', str(x), str(y))
            print(f'  [누름] {t}', flush=True)
            return True
    if not quiet:
        print(f'  [없음] {pattern}: ' + ' | '.join(t for t, _, _ in nodes() if t)[:400], flush=True)
    return False


def shot(name):
    """Screenshot as a small JPEG in the log (artifacts are not always reachable)."""
    import base64, io
    from PIL import Image
    im = Image.open(io.BytesIO(subprocess.run(['adb', 'exec-out', 'screencap', '-p'], capture_output=True).stdout)).convert('RGB')
    im.thumbnail((300, 480)); b = io.BytesIO(); im.save(b, 'JPEG', quality=45)
    print(f'SHOT {name} {base64.b64encode(b.getvalue()).decode()}', flush=True)


def pad(what):
    """Taps the keyboard pad by position: the WebView does not always report its buttons to uiautomator."""
    w, h = map(int, re.findall(r'(\d+)x(\d+)', adb('wm', 'size'))[-1]); d = int(re.findall(r'\d+', adb('wm', 'density'))[-1]) / 160
    x, y = {'new': (75 * d, 101 * d), 'desktop': (w * .18, h * .80)}[what]
    adb('input', 'tap', str(int(x)), str(int(y))); print(f'  [패드 누름] {what} {int(x)},{int(y)} (화면 {w}x{h}, 배율 {d})', flush=True)


async def until(f, sec):
    end = time.time() + sec
    while time.time() < end:
        if f():
            return True
        await asyncio.sleep(0.5)
    return False


run = lambda f, *a, **k: asyncio.get_running_loop().run_in_executor(None, lambda: f(*a, **k))


def netsim_spec():
    dirs = [os.environ.get('XDG_RUNTIME_DIR', ''), os.environ.get('TMPDIR', ''), '/tmp', *glob.glob('/tmp/android-*'), *glob.glob('/run/user/*')]
    for d in dirs:
        for f in glob.glob(os.path.join(d, 'netsim*.ini')) if d else []:
            print('netsim ini:', f, open(f).read().replace('\n', ' '), flush=True)
            m = re.search(r'grpc\.port=(\d+)', open(f).read())
            if m:
                return f'android-netsim:localhost:{m[1]},name=pc'
    sys.exit('::error::netsim ini 파일을 찾지 못했습니다')


async def main():
    addr = adb('settings', 'get', 'secure', 'bluetooth_address')
    print('보드 블루투스 주소:', addr, '/ 이름:', adb('settings', 'get', 'secure', 'bluetooth_name'), flush=True)
    async with await open_transport(netsim_spec()) as (src, sink):
        cfg = DeviceConfiguration(name='TEST-PC', address=hci.Address('F0:F1:F2:F3:F4:F5'), class_of_device=0x02010C, classic_enabled=True, le_enabled=False)
        pc = Device.from_config_with_hci(cfg, src, sink)
        got = []
        host = HidHost(pc)
        host.on('interrupt_data', lambda p: got.append(bytes(p)))
        hands = []
        host.on('handshake', lambda r: hands.append(r))
        host.on('control_data', lambda p: hands.append(bytes(p)))
        await pc.power_on()
        await pc.set_discoverable(True)
        await pc.set_connectable(True)

        print('== 1) 패드 열기 → 키보드 등록', flush=True)
        ok('키보드로 등록됨', await until(lambda: '키보드 등록 됨' in trace(), 20), trace().replace('\n', ' / '))
        await run(shot, 'pad'); await run(pad, 'new'); await asyncio.sleep(3); await run(shot, 'discoverable')
        ok('검색 허용 창에서 허용', await run(tap, r'^(allow|허용)$')); await asyncio.sleep(2)

        print('== 2) PC 가 페어링만 하고 키보드 연결은 하지 않음 → 일정판이 스스로 연결', flush=True)
        c = await asyncio.wait_for(pc.connect(addr, transport=BT_BR_EDR_TRANSPORT), 30)

        async def consent():
            for i in range(20):
                if await run(tap, r'^(pair|pair & connect|페어링|ok|확인)$', i % 5 != 4):
                    return
                if i == 3:                                   # shown as a notification instead of a dialog
                    adb('cmd', 'statusbar', 'expand-notifications'); await asyncio.sleep(1)
                    await run(tap, r'pair|페어링')
                await asyncio.sleep(0.5)
        t = asyncio.create_task(consent())
        await asyncio.wait_for(c.authenticate(), 60)
        await asyncio.wait_for(c.encrypt(), 20)
        t.cancel()
        await run(shot, 'paired')
        s = sdp.Client(c)
        await s.connect()
        recs = await s.search_services([BT_HUMAN_INTERFACE_DEVICE_SERVICE])
        await s.disconnect()
        ok('PC 가 본 서비스 목록에 키보드(HID)가 있음', len(recs) == 1, f'{len(recs)}개')
        up = lambda: host.l2cap_ctrl_channel is not None and host.l2cap_intr_channel is not None
        ok('페어링 뒤 일정판이 다시 맨 앞', await until(lambda: 'kr.tossfront' in adb('dumpsys activity activities | grep topResumedActivity'), 10))
        ok('페어링 뒤 일정판이 키보드 연결을 맺음', await until(up, 25))
        ok('일정판도 연결됨으로 앎', await until(lambda: '연결됨' in trace(), 8))
        await asyncio.sleep(1)

        async def press(what):
            got.clear()
            await run(pad, what); await asyncio.sleep(2)
            print('  받은 신호:', [g.hex() for g in got][:8], flush=True)
            return got[:]
        r = await press('desktop')
        ok('버튼 → PC 가 Win+D 누름과 뗌을 받음', [x.hex() for x in r] == ['a1010800000000000000', 'a1010800070000000000', 'a1010000000000000000'])      # Win, Win+D, release

        print('== 3) PC 의 상태 요청에 응답', flush=True)
        host.get_report(1, 1, 0); await asyncio.sleep(2)
        ok('GET_REPORT 응답', len(hands) > 0, str(hands)); hands.clear()
        host.set_report(2, b'\x01\x02'); await asyncio.sleep(2)
        ok('SET_REPORT(Caps Lock 표시등) 응답 성공', len(hands) > 0 and hands[0] == 0, str(hands))

        print('== 4) PC 가 끊은 뒤 버튼 → 다시 연결', flush=True)
        await host.disconnect_interrupt_channel()
        try: await asyncio.wait_for(host.disconnect_control_channel(), 5)
        except Exception as e: print('  (끊기)', repr(e))
        await asyncio.sleep(4)
        await press('desktop')
        ok('버튼을 누르니 다시 연결됨', await until(up, 20))
        await asyncio.sleep(1)
        r = await press('desktop')
        ok('다시 연결된 뒤 버튼이 PC 에 도착', len(r) == 3)
    print('== 진단 기록\n' + trace(), flush=True)


def run_main(main, limit=420):
    try:
        asyncio.run(asyncio.wait_for(main(), limit))
    except BaseException as e:
        print('== 진단 기록\n' + trace(), flush=True)
        print('화면:', ' | '.join(t for t, _, _ in nodes() if t)[:600], flush=True)
        print(f'::error::시험 중단: {e!r}', flush=True)
        raise
    print('모두 통과' if not fails else f'실패 {fails}')
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    run_main(main)
