"""A virtual PC that uses the board as a Bluetooth LE keyboard, on an Android whose HID Device profile is switched off
(the state of the real device: the request returns true and nothing answers). Like Windows it is a dual-mode PC that uses its public
address and derives the classic key too, but it is not Windows and not the real radio chip."""
import asyncio, json, re, subprocess, time, urllib.request
import websockets
from bumble import hci
from bumble.core import BT_BR_EDR_TRANSPORT, UUID, AdvertisingData
from bumble.device import Device, DeviceConfiguration, Peer
from bumble.keys import MemoryKeyStore
from bumble.pairing import PairingConfig, PairingDelegate
from bumble.transport import open_transport
import bt_pc as B
from bt_pc import PKG, adb, ok, pad, run, shot, tap, trace, until

HID = UUID.from_16_bits(0x1812)
_K = PairingDelegate.KeyDistribution
ALL_KEYS = _K.DISTRIBUTE_ENCRYPTION_KEY | _K.DISTRIBUTE_IDENTITY_KEY | _K.DISTRIBUTE_SIGNING_KEY | _K.DISTRIBUTE_LINK_KEY
PUBLIC = hci.OwnAddressType.PUBLIC
KEYS = ['0800000000000000', '0800070000000000', '0000000000000000']      # Win, Win+D, release


def count(s): return trace().count(s)


async def page(js):
    """Runs a line of script in the board's page: what is really on the pad (uiautomator does not always report the WebView)."""
    pid = adb('pidof', PKG).split()[0]; subprocess.run(['adb', 'forward', 'tcp:9333', 'localabstract:webview_devtools_remote_' + pid], check=True, capture_output=True)
    t = json.load(urllib.request.urlopen('http://127.0.0.1:9333/json', timeout=5))
    u = [x for x in t if x.get('type') == 'page'][0]['webSocketDebuggerUrl']
    async with websockets.connect(u, origin=None, max_size=None) as ws:
        await ws.send(json.dumps({'id': 1, 'method': 'Runtime.evaluate', 'params': {'expression': js, 'returnByValue': True}}))
        while True:
            m = json.loads(await asyncio.wait_for(ws.recv(), 5))
            if m.get('id') == 1: return m['result']['result'].get('value')


async def shows(js, text, sec):
    end = time.time() + sec; v = ''
    while time.time() < end:
        v = await page(js) or ''
        if text in v: return True
        await asyncio.sleep(0.4)
    print('  화면에 있는 것:', v[-400:], flush=True); return False


STATE, LOG = "document.getElementById('kbdState').textContent", "(document.getElementById('kbdLog').hidden ? '' : document.getElementById('kbdLog').textContent)"
LOGBTN = "document.getElementById('kbdLogBtn').click(); 'ok'"


async def main():
    async with await open_transport(B.netsim_spec()) as (src, sink):
        pc = Device.from_config_with_hci(DeviceConfiguration(name='TEST-PC', address=hci.Address('F0:F1:F2:F3:F4:F5'), le_enabled=True, classic_enabled=True, class_of_device=0x02010C), src, sink)
        pc.keystore = MemoryKeyStore()
        # like Windows: secure pairing with a number to compare
        pc.pairing_config_factory = lambda c: PairingConfig(sc=True, mitm=True, bonding=True, identity_address_type=PairingConfig.AddressType.PUBLIC,
                                                            delegate=PairingDelegate(PairingDelegate.DISPLAY_OUTPUT_AND_YES_NO_INPUT, ALL_KEYS, ALL_KEYS))
        await pc.power_on()

        async def find(sec=25):
            seen = asyncio.get_running_loop().create_future(); names = {}
            def adv(a):
                n = a.data.get(AdvertisingData.COMPLETE_LOCAL_NAME) or a.data.get(AdvertisingData.SHORTENED_LOCAL_NAME)
                if n: names[str(a.address)] = n
                ids = [x for t in (AdvertisingData.COMPLETE_LIST_OF_16_BIT_SERVICE_CLASS_UUIDS, AdvertisingData.INCOMPLETE_LIST_OF_16_BIT_SERVICE_CLASS_UUIDS) for x in (a.data.get(t) or [])]
                if HID in ids and str(a.address) in names and not seen.done(): seen.set_result((a.address, names[str(a.address)]))
            pc.on('advertisement', adv); await pc.start_scanning(filter_duplicates=False)
            try: return await asyncio.wait_for(seen, sec)
            except asyncio.TimeoutError: return None, None
            finally: await pc.stop_scanning(); pc.remove_listener('advertisement', adv)

        async def keyboard(c, got, subscribe):
            p = Peer(c); await p.discover_services(); s = [x for x in p.services if x.uuid == HID]
            if not s: return None
            await s[0].discover_characteristics()
            for ch in s[0].characteristics: await ch.discover_descriptors()
            rep = [ch for ch in s[0].characteristics if ch.uuid == UUID.from_16_bits(0x2A4D)]
            inp = [ch for ch in rep if ch.get_descriptor(UUID.from_16_bits(0x2902))][0]
            if subscribe: return p, s[0], rep, inp
            p.gatt_client.notification_subscribers.setdefault(inp.handle, set()).add(lambda v: got.append(bytes(v)))    # a bonded PC does not subscribe again
            return p, s[0], rep, inp

        async def press(got):
            got.clear(); await run(pad, 'desktop'); await asyncio.sleep(2)
            print('  받은 신호:', [g.hex() for g in got][:8], flush=True)
            return [g.hex() for g in got]

        print('== 1) HID 기능이 꺼진 안드로이드 → BLE 키보드로 전환', flush=True)
        ok('실제 기기와 같은 증상(HID 응답 없음)이 재현됨', await until(lambda: 'HID 기능 응답 없음' in trace(), 25), trace().replace('\n', ' / '))
        ok('BLE 키보드 준비', await until(lambda: 'BLE 키보드 서비스 준비됨' in trace(), 15)); await asyncio.sleep(3)
        ok('누르기 전에는 BLE 신호를 내보내지 않음', '보이는 중' not in trace())
        await run(pad, 'new'); await asyncio.sleep(2); await run(shot, 'ble-new')
        foc = adb('dumpsys window | grep -m1 mCurrentFocus'); ok('패드가 그대로 앞에 있음(검색 허용 창 없음)', PKG in foc, foc.strip())
        ok('이름이 Toss Keyboard 로 바뀜', await until(lambda: '이 기기 이름: Toss Keyboard' in trace(), 8)); await asyncio.sleep(1)
        a, n = await find()
        ok('PC 목록에 이름과 함께 키보드로 보임', a is not None and str(n) == 'Toss Keyboard', f'{n}')

        print('== 1-2) PC 에서 일반 블루투스 항목을 잘못 고른 경우', flush=True)
        try:
            x = await asyncio.wait_for(pc.connect(adb('settings', 'get', 'secure', 'bluetooth_address'), transport=BT_BR_EDR_TRANSPORT), 20)
            ok('기록에 일반으로 붙었다고 남음', await until(lambda: '신호 붙음 [일반]' in trace(), 8)); await run(shot, 'classic-pick')
            await x.disconnect(); await asyncio.sleep(2)
        except Exception as e: print(f'::warning::일반 블루투스로는 붙지 않음: {e!r}')

        print('== 1-3) PC 가 붙었다가 페어링 없이 끊음 → 이유가 화면에 남음', flush=True)
        await page(LOGBTN)
        await run(pad, 'new'); await asyncio.sleep(3)
        ok('화면: 기다리는 중이라고 나옴', await shows(STATE, 'PC 를 기다리는 중', 8))
        a, _ = await find()
        x = await asyncio.wait_for(pc.connect(a, own_address_type=PUBLIC), 30)
        ok('화면: 붙었다고 바로 나옴 (아무것도 누르지 않음)', await shows(STATE, 'PC 가 붙었습니다', 8))
        ok('화면의 진단 기록에도 바로 나옴', await shows(LOG, 'BLE 연결됨', 5))
        await x.disconnect(); await asyncio.sleep(3)
        ok('화면: 끊긴 이유가 지워지지 않고 남음', await shows(STATE, '페어링 전에 끊었습니다', 5)); await run(shot, 'ble-dropped')
        await page(LOGBTN); await run(pad, 'new'); await asyncio.sleep(2)
        a, _ = await find()

        print('== 2) PC 가 연결하고 페어링', flush=True)
        c = await asyncio.wait_for(pc.connect(a, own_address_type=PUBLIC), 30)

        taps = []
        async def consent():                                # first the notification ("Pair & connect"), then Android's window ("Pair")
            for i in range(40):
                ns = await run(B.nodes); seen = ' | '.join(t for t, _, _ in ns if t)
                for pat in (r'^(pair (&amp;|&) connect|페어링 및 연결)$', r'^(pair|페어링|ok|확인)$'):
                    hit = [(t, x, y) for t, x, y in ns if re.search(pat, t, re.I)]
                    if hit:
                        adb('input', 'tap', str(hit[0][1]), str(hit[0][2])); taps.append(hit[0][0]); print(f'  [누름] {hit[0][0]}', flush=True)
                        await run(shot, 'ble-ask%d' % len(taps)); await asyncio.sleep(1.5)
                        print('    그 뒤 맨 앞: ' + adb('dumpsys window | grep -m1 mCurrentFocus').strip()[-90:], flush=True)
                        if len(taps) > 2 and len(set(taps)) == 1:          # the button did nothing: say what is on screen, try the notification itself
                            print('    화면: ' + seen[:400], flush=True)
                            body = [(t, x, y) for t, x, y in ns if re.search(r'tap to pair|페어링하려면', t, re.I)]
                            if body: adb('input', 'tap', str(body[0][1]), str(body[0][2])); print(f'  [누름] {body[0][0]}', flush=True); await asyncio.sleep(1.5)
                        break
                else:
                    if i % 4 == 3: print('  수락 창 없음: ' + seen[:300], flush=True)
                await asyncio.sleep(0.5)
        t = asyncio.create_task(consent())
        await asyncio.wait_for(c.pair(), 60); t.cancel()
        ok('페어링되고 암호화됨', c.is_encrypted)
        ok('알림이 저절로 내려와 [페어링 및 연결] → [페어링] 순서로 누름', len(taps) >= 2 and 'connect' in taps[0].lower(), str(taps))
        ok('기기 검색을 하지 않음', '페어링 창 준비' not in trace())
        ok('여기까지 블루투스가 꺼지거나 죽지 않음', '죽음' not in trace() and '꺼짐' not in trace())
        got = []
        _, s, rep, inp = await keyboard(c, got, True)
        val = {}
        for x in (0x2A4A, 0x2A4B, 0x2A4E):
            val[x] = bytes(await [ch for ch in s.characteristics if ch.uuid == UUID.from_16_bits(x)][0].read_value())
        ok('PC 가 키보드 정보를 읽음', val[0x2A4B][:4].hex() == '05010906' and len(val[0x2A4B]) > 40 and val[0x2A4E] == b'\x01', f'{len(val[0x2A4B])}바이트')
        refs = sorted([bytes(await ch.get_descriptor(UUID.from_16_bits(0x2908)).read_value()).hex() for ch in rep])
        ok('입력 · 출력 보고서 번호가 맞음', refs == ['0101', '0102'], str(refs))
        await inp.subscribe(lambda v: got.append(bytes(v)))
        ok('일정판이 연결됨으로 앎', await until(lambda: '키 받기를 켬' in trace(), 8))
        ok('페어링 뒤 일정판이 다시 맨 앞', await until(lambda: PKG in adb('dumpsys activity activities | grep topResumedActivity'), 10))
        await asyncio.sleep(1); await run(shot, 'ble-connected')
        ok('버튼 → PC 가 Win+D 누름과 뗌을 받음', await press(got) == KEYS)
        out = [ch for ch in rep if ch is not inp][0]
        await out.write_value(b'\x02', with_response=True); ok('Caps Lock 표시등 쓰기를 받아 줌', True)

        keys = (await pc.keystore.get_all())[0][1]
        async def stored(_): return keys
        pc.keystore.get = stored                                       # the board uses changing addresses; the PC knows it by its key

        async def back(name, seen):
            a, _ = await find(40)
            if not ok(name + ': 다시 보임', a is not None): return None
            c = await asyncio.wait_for(pc.connect(a, own_address_type=PUBLIC), 30); await asyncio.wait_for(c.encrypt(), 20)
            got.clear(); await keyboard(c, got, False)
            ok(name + ': 일정판이 PC 를 알아봄', await until(lambda: count('(페어링됨)') > seen, 8))
            await asyncio.sleep(1)
            ok(name + ': 버튼이 PC 에 도착', await press(got) == KEYS)
            return c

        print('== 3) PC 가 꺼졌다 켜짐', flush=True)
        seen = count('(페어링됨)'); await c.disconnect(); await asyncio.sleep(3)
        c = await back('PC 재시작', seen)

        print('== 4) 일정판 앱이 다시 시작됨 (업데이트 · 재부팅)', flush=True)
        seen = count('(페어링됨)')
        adb('am', 'force-stop', PKG); await asyncio.sleep(2)
        try: await c.disconnect()
        except Exception as e: print('  (이미 끊김)', repr(e))
        ready = lambda: adb('run-as', PKG, 'cat', 'files/tfcal_marks.txt').count('TFCAL_READY')
        r0 = ready(); adb('am', 'start', '-W', '-n', PKG + '/.MainActivity'); ok('앱 다시 뜸', await until(lambda: ready() > r0, 60)); await asyncio.sleep(5)
        w, h = map(int, re.findall(r'(\d+)x(\d+)', adb('wm', 'size'))[-1])
        adb('input', 'swipe', str(w // 5), str(h // 2), str(w * 4 // 5), str(h // 2), '200'); await asyncio.sleep(2)
        await back('앱 재시작', seen)
        await run(shot, 'ble-end')

        print('== 5) 블루투스가 저절로 죽었다 살아남 (실제 기기에서 본 증상) → 기록에 구분되어 남음', flush=True)
        await page(LOGBTN); n0 = count('보이는 중'); seen = count('(페어링됨)')
        adb('pkill -9 -f com.google.android.bluetooth; pkill -9 -f com.android.bluetooth')
        ok('기록: 저절로 죽었다고 남음', await until(lambda: '블루투스가 저절로 죽음 (1번째)' in trace(), 20))
        ok('기록: 스스로 다시 시작했다고 남음', await until(lambda: '스스로 다시 시작' in trace(), 40))
        ok('다시 키보드로 보임', await until(lambda: count('보이는 중') > n0, 30))
        ok('[죽은 이유 찾기] 단추가 나옴', await page("document.getElementById('kbdWhy') ? 'yes' : 'no'") == 'yes')
        ok('화면에도 나옴', await shows(STATE + " + ' / ' + " + LOG, '저절로', 8)); await run(shot, 'ble-died')
        await page(LOGBTN); await asyncio.sleep(1)
        await back('블루투스가 죽은 뒤', seen)
        print('== 5-2) 직접 껐다 켬 → 저절로 죽은 것과 구분', flush=True)
        adb('cmd', 'bluetooth_manager', 'disable')
        ok('기록: 직접 껐다고 남음', await until(lambda: '블루투스 꺼짐 (직접 끔)' in trace(), 20) and count('저절로 죽음') == 1)
        n1 = count('블루투스 켜짐'); adb('cmd', 'bluetooth_manager', 'enable')
        ok('다시 켜짐', await until(lambda: count('블루투스 켜짐') > n1, 30))
    print('== 진단 기록\n' + trace(), flush=True)


B.run_main(main, 480)
