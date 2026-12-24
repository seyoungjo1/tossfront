package kr.tossfront.calendar;

import android.Manifest;
import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothClass;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothHidDevice;
import android.bluetooth.BluetoothHidDeviceAppSdpSettings;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileWriter;
import java.text.SimpleDateFormat;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;

/**
 * The board as a Bluetooth keyboard for a PC (Android 9+ HID Device profile).
 *
 * Being paired is not enough: the PC must also open the keyboard (HID) connection. So after registering, and after a PC
 * pairs, this class asks for that connection itself, and a button pressed without one asks again.
 * Where Android has that profile switched off (no answer to the request), BleKeyboard takes over; this class stays in front of it.
 * There is one instance per process: the Bluetooth stack accepts a single registered keyboard app, and a second instance
 * (activity recreated) would be refused because of the first.
 * Every step is kept in a short trace, shown on the pad, because the outcome depends on the device and on the PC.
 */
@SuppressLint("MissingPermission")
final class BtKeyboard {
    interface Listener { void state(String json); void pairingDone(); boolean focused(); void pairingAsked(); }

    private static final String TAG = "TFCal";
    private static final int PROXY_MS = 4000, CONNECT_MS = 12000, AFTER_BOND_MS = 2500;
    private static final String REPAIR = " — PC 의 블루투스 목록에서 이 기기를 지우고, 이 화면을 띄운 채 다시 추가하세요";

    @SuppressLint("StaticFieldLeak")   // application context only
    private static BtKeyboard inst;

    static synchronized BtKeyboard get(Context c, Listener l) {
        if (inst == null) inst = new BtKeyboard(c);
        inst.listener = l;
        return inst;
    }

    private final Context ctx;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Executor sender = Executors.newSingleThreadExecutor();      // key sequences (they wait)
    private final Executor events = Executors.newSingleThreadExecutor();      // stack callbacks: must not wait behind a sequence
    private final SharedPreferences prefs;
    private final BluetoothAdapter adapter;
    private final ArrayDeque<String> trace = new ArrayDeque<>();
    private volatile Listener listener;
    private volatile BluetoothHidDevice hid;
    private volatile boolean binding, registered;
    private volatile BluetoothDevice host, target;                            // connected PC, PC being connected
    private volatile String why = "";
    private volatile BleKeyboard ble;                                         // set = this device uses the BLE keyboard

    /** A PC has used this keyboard before: worth getting ready as soon as the app starts. */
    static boolean used(Context c) { return c.getSharedPreferences("kbd", Context.MODE_PRIVATE).contains("host"); }

    private void useBle() {
        prefs.edit().putString("noHid", Build.FINGERPRINT).apply();           // this Android build has no HID Device: skip the wait next time
        if (ble == null) {
            log("BLE 키보드로 전환");
            ble = new BleKeyboard(ctx, ctx.getSystemService(BluetoothManager.class), prefs, new BleKeyboard.Owner() {
                @Override public void log(String s) { BtKeyboard.this.log(s); }
                @Override public void changed() { if (ble.host() != null) { why = ""; target = null; } push(); }
                @Override public void fail(String w) { BtKeyboard.this.fail(w); }
                @Override public String name(BluetoothDevice d) { return BtKeyboard.name(d); }
                @Override public void link(boolean on, int status) { ui.post(() -> linked(on, status)); }
                @Override public boolean wanted() { return waiting || !pairedPcs().isEmpty(); }
            });
            chip();
        }
        why = ""; ble.start();
    }

    // Android asks "pair with this PC?" in a window of its own. While that may be on screen the board must not jump back in front of it
    private static volatile long pairingUntil;
    static boolean pairing() { return android.os.SystemClock.elapsedRealtime() < pairingUntil; }
    private final Runnable pairingOver = () -> { pairingUntil = 0; Listener l = listener; if (l != null) l.pairingDone(); };
    void pairingWindow(long ms) {
        pairingUntil = android.os.SystemClock.elapsedRealtime() + ms;
        ui.removeCallbacks(pairingOver); ui.postDelayed(pairingOver, ms);
    }

    /** How this chip advertises: it decides which path Android uses to report an incoming BLE connection. */
    private void chip() {
        try {
            log("블루투스 칩: 확장 광고 " + (adapter.isLeExtendedAdvertisingSupported() ? "지원" : "없음") + " · 동시 광고 " + (adapter.isMultipleAdvertisementSupported() ? "지원" : "없음")
                    + " · 최대 " + adapter.getLeMaximumAdvertisingDataLength() + "바이트");
        } catch (RuntimeException e) { log("칩 정보 오류: " + e); }
    }

    // ── what the new PC is doing, shown on the pad while it is awaited ──
    private volatile String step = "";
    private volatile boolean waiting, reached;                                // waiting for a new PC; one has reached this device
    private final Runnable nobody = () -> {
        if (!waiting) return;
        waiting = false; step = ""; if (ble != null) ble.rest();
        log("2분이 지남: " + (reached ? "PC 가 붙었지만 페어링이 끝나지 않음" : "붙어 온 PC 가 없음"));
        fail(reached ? "PC 가 붙었지만 페어링이 끝나지 않았습니다 — [진단 기록] 을 봐 주세요" : "2분 동안 PC 의 연결 요청이 오지 않았습니다");
    };
    private void await_() {
        waiting = true; reached = false; step = "PC 를 기다리는 중 — PC 에서 '" + BLE_NAME + "' 를 고르세요";
        ui.removeCallbacks(nobody); ui.postDelayed(nobody, 120000);
    }
    private void linked(boolean on, int status) {
        if (!waiting) return;
        if (on) { reached = true; why = ""; step = "PC 가 붙었습니다 — 페어링 확인을 기다리는 중"; }
        else if (ble != null && ble.host() == null) { step = ""; if (why.isEmpty()) why = "PC 가 붙었다가 페어링 전에 끊었습니다 (끊김 " + status + ")"; }
        push();
    }

    private static String unbond(int r) {
        String[] t = {"", "인증 실패", "거절됨", "취소됨 (수락 창을 누르지 않음)", "PC 가 응답 없음", "검색 중이라 실패", "시간 초과", "너무 자주 시도함 (잠시 뒤 다시)", "PC 쪽에서 취소함", "지움"};
        return r > 0 && r < t.length ? t[r] : "";
    }

    static final String BLE_NAME = "Toss Keyboard";
    /** A name of its own, so that the PC's list does not mix this keyboard up with the device's old entry ("GMS on ARM64"). */
    private void rename() {
        try { if (!BLE_NAME.equals(adapter.getName())) log("이름 바꾸기 → " + adapter.setName(BLE_NAME)); } catch (RuntimeException e) { log("이름 바꾸기 오류: " + e); }
    }

    private volatile boolean bonding;
    private volatile long pressedAt;
    /**
     * A new PC is awaited: only now (or while a paired PC is away) is the keyboard advertised.
     * (Up to 1.10.2 this started a short device search so that Android would ask "pair?" in a window. On the Toss Front the Bluetooth
     * stack restarted itself seconds after each search, which broke the PC's attempt. The question now comes as a notification.)
     */
    void awaitPc() {
        log("──── [새 PC 연결] 누름");
        pressedAt = android.os.SystemClock.elapsedRealtime();
        why = ""; rename(); if (ble != null && ble.host() == null) { diedNow = 0; await_(); ble.start(); } push();
    }

    // "Pair with this PC?" is on screen or in the notifications: the board lets Android's own window through
    private static volatile long askingUntil;
    static boolean asking() { return android.os.SystemClock.elapsedRealtime() < askingUntil; }

    // ── did somebody switch Bluetooth off, or did its process die? Switching off is saved in the settings first; a death is not ──
    private long offAt;
    private boolean switchedOff() {
        try { return android.provider.Settings.Global.getInt(ctx.getContentResolver(), android.provider.Settings.Global.BLUETOOTH_ON, 1) == 0; }
        catch (RuntimeException e) { return true; }
    }
    private boolean died;
    private int deaths, diedNow;                                             // since the app started; since [새 PC 연결]
    private String ago(long t) { return t == 0 ? "" : " · [새 PC 연결] " + (android.os.SystemClock.elapsedRealtime() - t) / 1000 + "초 뒤"; }

    private BtKeyboard(Context c) {
        ctx = c.getApplicationContext();
        prefs = ctx.getSharedPreferences("kbd", Context.MODE_PRIVATE);
        BluetoothManager m = ctx.getSystemService(BluetoothManager.class);
        adapter = m == null ? null : m.getAdapter();
        IntentFilter f = new IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED);
        f.addAction(BluetoothDevice.ACTION_BOND_STATE_CHANGED);
        f.addAction(BluetoothDevice.ACTION_PAIRING_REQUEST);
        f.addAction(BluetoothDevice.ACTION_ACL_CONNECTED);
        f.addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED);
        f.addAction(BluetoothAdapter.ACTION_SCAN_MODE_CHANGED);
        f.addAction(BluetoothAdapter.ACTION_LOCAL_NAME_CHANGED);
        if (Build.VERSION.SDK_INT >= 33) ctx.registerReceiver(radio, f, Context.RECEIVER_EXPORTED); else ctx.registerReceiver(radio, f);
    }

    private final BroadcastReceiver radio = new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
            if (BluetoothAdapter.ACTION_STATE_CHANGED.equals(i.getAction())) {
                int s = i.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1);
                long now = android.os.SystemClock.elapsedRealtime();
                if (s == BluetoothAdapter.STATE_ON) {
                    log("블루투스 켜짐" + (died ? " (" + (now - offAt + 500) / 1000 + "초 만에 스스로 다시 시작)" : ""));
                    register();
                    if (died && waiting) { step = "블루투스가 저절로 다시 시작됐습니다 — PC 에서 '" + BLE_NAME + "' 를 다시 고르세요"; push(); }
                }
                else if (s == BluetoothAdapter.STATE_OFF) {
                    died = !switchedOff();
                    offAt = now; askingUntil = 0;
                    log(died ? "블루투스가 저절로 죽음 (" + ++deaths + "번째)" + ago(pressedAt) : "블루투스 꺼짐 (직접 끔)");
                    hid = null; binding = registered = false; host = target = null; if (ble != null) ble.stop();
                    if (!died || ++diedNow >= 3) { waiting = false; step = ""; }       // three times is enough: leave Bluetooth alone
                    fail(died ? "블루투스가 저절로 다시 시작됐습니다 (" + deaths + "번째) — [죽은 이유 찾기] 를 눌러 주세요" : "블루투스가 꺼져 있습니다 — 켜 주세요");
                }
                return;
            }
            if (BluetoothAdapter.ACTION_SCAN_MODE_CHANGED.equals(i.getAction())) {
                int m = i.getIntExtra(BluetoothAdapter.EXTRA_SCAN_MODE, -1);
                if (ble != null) log("일반 블루투스 " + (m == BluetoothAdapter.SCAN_MODE_CONNECTABLE_DISCOVERABLE ? "검색됨 (PC 목록에 같은 이름이 하나 더 보일 수 있음)" : m == BluetoothAdapter.SCAN_MODE_CONNECTABLE ? "숨김" : "꺼짐"));
                return;
            }
            if (BluetoothAdapter.ACTION_LOCAL_NAME_CHANGED.equals(i.getAction())) { log("이 기기 이름: " + i.getStringExtra(BluetoothAdapter.EXTRA_LOCAL_NAME)); if (ble != null) ble.renamed(); push(); return; }
            BluetoothDevice d = i.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);
            if (BluetoothDevice.ACTION_ACL_CONNECTED.equals(i.getAction()) || BluetoothDevice.ACTION_ACL_DISCONNECTED.equals(i.getAction())) {
                if (ble == null || d == null) return;
                boolean on = BluetoothDevice.ACTION_ACL_CONNECTED.equals(i.getAction());
                int t = i.getIntExtra("android.bluetooth.device.extra.TRANSPORT", 0);          // BluetoothDevice.EXTRA_TRANSPORT (API 33)
                log("신호 " + (on ? "붙음" : "떨어짐") + " [" + (t == BluetoothDevice.TRANSPORT_LE ? "BLE" : t == BluetoothDevice.TRANSPORT_BREDR ? "일반" : "?") + "] " + name(d));
                if (on && t == BluetoothDevice.TRANSPORT_BREDR && pairing() && ble.host() == null)
                    fail("PC 가 키보드가 아닌 일반 블루투스 항목으로 붙었습니다 — PC 목록을 닫았다 다시 열고 '" + BLE_NAME + "' 를 고르세요");
                return;
            }
            if (BluetoothDevice.ACTION_PAIRING_REQUEST.equals(i.getAction())) {
                int v = i.getIntExtra(BluetoothDevice.EXTRA_PAIRING_VARIANT, -1), key = i.getIntExtra(BluetoothDevice.EXTRA_PAIRING_KEY, -1);
                log("페어링 물음: " + name(d) + " (방식 " + v + (key >= 0 ? " · 확인 번호 " + String.format(Locale.ROOT, "%06d", key) : "") + ")");
                pairingWindow(45000); askingUntil = android.os.SystemClock.elapsedRealtime() + 45000;
                if (waiting) { step = "PC 가 페어링을 요청했습니다 — 위에 뜬 알림에서 [페어링 및 연결] 을 누르세요"; push(); }
                Listener l = listener; if (l != null) l.pairingAsked();
                return;
            }
            int s = i.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1);
            if (d == null) return;
            bonding = s == BluetoothDevice.BOND_BONDING;
            if (s == BluetoothDevice.BOND_BONDING) { log("페어링 중: " + name(d)); pairingWindow(45000); return; }
            pairingWindow(500); askingUntil = 0;
            int r = i.getIntExtra("android.bluetooth.device.extra.REASON", 0);                  // hidden extra: why the pairing ended
            if (s != BluetoothDevice.BOND_BONDED && r != 0 && r != 9) fail("페어링이 안 됐습니다 — " + unbond(r));
            log("페어링 " + (s == BluetoothDevice.BOND_BONDED ? "됨" : "풀림 " + r + " " + unbond(r)) + ": " + name(d) + " (키보드 등록 " + (ready() ? "됨" : "안 됨") + ")");
            if (s == BluetoothDevice.BOND_BONDED && isPc(d) && ble == null) {
                // The PC normally opens the keyboard connection itself right after pairing; ask only if it did not
                ui.postDelayed(() -> { if (connectedHost() == null && target == null) connect(d.getAddress()); }, AFTER_BOND_MS);
            }
            push();
        }
    };

    boolean permitted() {
        return Build.VERSION.SDK_INT < 31 || (ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
                && ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_ADVERTISE) == PackageManager.PERMISSION_GRANTED);
    }

    /** Opens the HID Device profile and registers the keyboard. Safe to call again. */
    void register() {
        if (Build.VERSION.SDK_INT < 28) { fail("안드로이드 9 이상이 필요합니다"); return; }
        if (adapter == null) { fail("이 기기에 블루투스가 없습니다"); return; }
        if (!permitted()) { fail("블루투스 권한이 없습니다 — 앱 정보에서 '근처 기기' 를 허용하세요"); return; }
        if (!adapter.isEnabled()) { fail("블루투스가 꺼져 있습니다 — 켜 주세요"); return; }
        if (ble != null || Build.FINGERPRINT.equals(prefs.getString("noHid", ""))) { useBle(); return; }
        if (hid != null) { if (!registered) doRegister(); else { push(); autoConnect(); } return; }
        if (binding) return;
        binding = true;
        boolean ok;
        try {
            ok = adapter.getProfileProxy(ctx, new BluetoothProfile.ServiceListener() {
                @Override public void onServiceConnected(int profile, BluetoothProfile proxy) {
                    binding = false; hid = (BluetoothHidDevice) proxy;
                    log("HID 기능 열림");
                    doRegister();
                }
                @Override public void onServiceDisconnected(int profile) {
                    binding = false; hid = null; registered = false; host = target = null;
                    log("HID 기능 끊김"); fail("블루투스 키보드 기능이 끊겼습니다");
                }
            }, BluetoothProfile.HID_DEVICE);
        } catch (RuntimeException e) { ok = false; log("HID 기능 오류: " + e); }
        log("HID 기능 요청 → " + ok);
        if (!ok) { binding = false; useBle(); return; }
        ui.postDelayed(() -> {
            if (hid != null || !binding) return;
            binding = false;
            log("HID 기능 응답 없음 (이 안드로이드에서 꺼져 있음)"); useBle();
        }, PROXY_MS);
    }

    private void doRegister() {
        BluetoothHidDevice h = hid;
        if (h == null) return;
        try {
            BluetoothHidDeviceAppSdpSettings sdp = new BluetoothHidDeviceAppSdpSettings("토스 프론트 키보드", "일정판 버튼 키보드", "tossfront",
                    BluetoothHidDevice.SUBCLASS1_KEYBOARD, KeySeq.DESCRIPTOR);
            boolean ok = h.registerApp(sdp, null, null, events, callback);
            log("키보드 등록 요청 → " + ok);
            if (!ok) fail("키보드 등록을 거절당했습니다 (다른 앱이 키보드로 쓰는 중이거나 이 기기가 막아 두었습니다)");
        } catch (RuntimeException e) {
            log("키보드 등록 오류: " + e); fail("키보드 등록 실패: " + e.getClass().getSimpleName());
        }
    }

    private final BluetoothHidDevice.Callback callback = new BluetoothHidDevice.Callback() {
        @Override public void onAppStatusChanged(BluetoothDevice dev, boolean reg) {
            registered = reg;
            log("키보드 등록 " + (reg ? "됨" : "풀림") + (dev == null ? "" : " / 이전 PC " + name(dev)));
            if (!reg) { host = target = null; why = "키보드 등록이 풀렸습니다 — 버튼을 누르면 다시 등록합니다"; push(); return; }
            why = ""; push();
            ui.post(BtKeyboard.this::autoConnect);
        }
        @Override public void onConnectionStateChanged(BluetoothDevice dev, int state) {
            log("PC 연결 상태 " + state + " (" + (state == 0 ? "끊김" : state == 1 ? "연결 중" : state == 2 ? "연결됨" : "끊는 중") + "): " + name(dev));
            if (state == BluetoothProfile.STATE_CONNECTED) {
                host = dev; target = null; why = "";
                prefs.edit().putString("host", dev.getAddress()).apply();
            } else if (state == BluetoothProfile.STATE_DISCONNECTED) {
                if (dev.equals(host)) host = null;
                if (dev.equals(target)) { target = null; why = name(dev) + " 이(가) 키보드 연결을 받지 않습니다" + REPAIR; }
            }
            push();
        }
        // The PC asks for these while it sets the keyboard up; without an answer it waits and may give up
        @Override public void onGetReport(BluetoothDevice dev, byte type, byte id, int size) {
            BluetoothHidDevice h = hid; if (h == null) return;
            boolean ok;
            if (type == BluetoothHidDevice.REPORT_TYPE_INPUT) ok = h.replyReport(dev, type, id, KeySeq.RELEASE);
            else if (type == BluetoothHidDevice.REPORT_TYPE_OUTPUT) ok = h.replyReport(dev, type, id, new byte[1]);
            else ok = h.reportError(dev, BluetoothHidDevice.ERROR_RSP_UNSUPPORTED_REQ);
            log("PC 요청 GET_REPORT " + type + "/" + id + " → " + ok);
        }
        @Override public void onSetReport(BluetoothDevice dev, byte type, byte id, byte[] data) {   // Caps/Num Lock lights
            BluetoothHidDevice h = hid; if (h == null) return;
            log("PC 요청 SET_REPORT " + type + "/" + id + " → " + h.reportError(dev, BluetoothHidDevice.ERROR_RSP_SUCCESS));
        }
        @Override public void onVirtualCableUnplug(BluetoothDevice dev) { log("PC 가 키보드를 제거함: " + name(dev)); }
    };

    /** Reconnects to the PC used last, or to the only paired PC. */
    private void autoConnect() {
        if (!registered || connectedHost() != null || target != null) return;
        BluetoothDevice d = usualPc();
        if (d != null) connect(d.getAddress());
    }

    private BluetoothDevice usualPc() {
        String last = prefs.getString("host", "");
        List<BluetoothDevice> pcs = pairedPcs();
        for (BluetoothDevice d : pcs) if (d.getAddress().equals(last)) return d;
        return pcs.size() == 1 ? pcs.get(0) : null;
    }

    /** Opens the keyboard connection to a paired PC; registers first when that was lost (then autoConnect follows). */
    void connect(String address) {
        if (ble != null) {                                          // over BLE the PC opens the connection: be visible and wait
            BluetoothDevice d = adapter.getRemoteDevice(address);
            if (ble.host() != null) { push(); return; }
            if (!ble.knows(d)) { fail("예전 방식으로 페어링된 PC 입니다" + REPAIR); return; }
            target = d; why = ""; log(name(d) + " 이(가) 다시 붙기를 기다림"); ble.start(); push();
            ui.postDelayed(() -> { if (d.equals(target)) { target = null; if (ble.host() == null) fail(name(d) + " 이(가) 붙지 않습니다 — PC 의 블루투스를 껐다 켜 보세요"); } }, CONNECT_MS);
            return;
        }
        if (hid == null || !registered) { prefs.edit().putString("host", address).apply(); register(); return; }
        try {
            BluetoothDevice d = adapter.getRemoteDevice(address);
            if (d.equals(connectedHost())) { push(); return; }
            target = d; why = "";
            boolean ok = hid.connect(d);
            log(name(d) + " 에 키보드 연결 요청 → " + ok);
            if (!ok) { target = null; fail("연결 요청이 거절됐습니다"); return; }
            push();
            ui.postDelayed(() -> {
                if (!d.equals(target) || connectedHost() != null) return;
                target = null; log("연결 시간 초과: " + name(d));
                fail(name(d) + " 이(가) 응답하지 않습니다" + REPAIR);
            }, CONNECT_MS);
        } catch (RuntimeException e) { target = null; log("연결 오류: " + e); fail("연결 실패: " + e.getClass().getSimpleName()); }
    }

    /** Types a key sequence on the connected PC. Returns "" or the reason it was not sent. */
    String send(List<String> seq) {
        final List<KeySeq.Step> steps;
        try { steps = KeySeq.compile(seq); } catch (IllegalArgumentException e) { return e.getMessage(); }
        BluetoothDevice d = connectedHost();
        if (d == null) {
            log("버튼 눌림: 연결된 PC 없음");
            if (target != null) return name(target) + " 에 연결하는 중입니다 — 연결되면 다시 눌러 주세요";
            if (!ready()) { ui.post(this::register); return "키보드를 다시 준비하는 중입니다 — 잠시 뒤 눌러 주세요"; }
            BluetoothDevice pc = usualPc();
            if (pc != null) { ui.post(() -> connect(pc.getAddress())); return name(pc) + " 에 연결합니다 — 연결되면 다시 눌러 주세요"; }
            return pairedPcs().isEmpty() ? "페어링된 PC 가 없습니다 — [새 PC 연결] 을 누르세요" : "위에서 연결할 PC 를 고르세요";
        }
        sender.execute(() -> {
            BluetoothHidDevice h = hid; BleKeyboard b = ble;
            int bad = 0, n = 0;
            try {
                for (KeySeq.Step s : steps) {
                    if (s.report == null) { Thread.sleep(s.waitMs); continue; }
                    n++; if (b != null ? !b.send(s.report) : h == null || !h.sendReport(d, 1, s.report)) bad++;
                    Thread.sleep(12);                         // the PC must see press and release as separate reports
                }
            } catch (Exception e) { log("키 보내기 오류: " + e); }
            log("키 신호 " + n + "개 보냄" + (bad > 0 ? ", 거절 " + bad + "개" : ""));
            if (bad > 0) fail("PC 로 키를 보내지 못했습니다"); else push();
        });
        return "";
    }

    boolean isBle() { return ble != null; }
    private boolean ready() { BleKeyboard b = ble; return b != null ? b.ready() : registered; }

    private BluetoothDevice connectedHost() {
        BleKeyboard b = ble;
        if (b != null) return b.host();
        BluetoothHidDevice h = hid;
        if (h == null || !registered) return null;
        try {
            List<BluetoothDevice> c = h.getConnectedDevices();
            BluetoothDevice cur = host;
            return cur != null && c.contains(cur) ? cur : c.isEmpty() ? null : c.get(0);
        } catch (RuntimeException e) { return null; }
    }

    private static boolean isPc(BluetoothDevice d) {
        BluetoothClass k = d.getBluetoothClass();
        int cls = k == null ? 0 : k.getMajorDeviceClass();
        return cls == BluetoothClass.Device.Major.COMPUTER || cls == BluetoothClass.Device.Major.MISC || cls == BluetoothClass.Device.Major.UNCATEGORIZED;
    }

    private List<BluetoothDevice> pairedPcs() {
        List<BluetoothDevice> out = new ArrayList<>();
        try { if (adapter != null) for (BluetoothDevice d : adapter.getBondedDevices()) if (ble != null ? ble.knows(d) : isPc(d)) out.add(d); } catch (RuntimeException ignored) { }
        return out;
    }

    /** {supported, enabled, registered, connected, connecting, host, me, why, paired:[{name,address}], trace:[…]} */
    String state() {
        JSONObject o = new JSONObject();
        try {
            BluetoothDevice h = connectedHost(), t = target;
            o.put("supported", Build.VERSION.SDK_INT >= 28 && adapter != null);
            o.put("enabled", adapter != null && adapter.isEnabled());
            o.put("registered", ready());
            o.put("ble", ble != null);
            int old = 0;                                           // paired the classic way: of no use to the BLE keyboard
            if (ble != null) for (BluetoothDevice d : adapter.getBondedDevices()) if (isPc(d) && !ble.knows(d)) old++;
            o.put("old", old);
            o.put("connected", h != null);
            o.put("connecting", h == null && t != null ? name(t) : "");
            o.put("host", h == null ? "" : name(h));
            if (h != null) { waiting = false; step = ""; }
            o.put("why", why);
            o.put("step", step);
            o.put("deaths", deaths);
            JSONArray p = new JSONArray();
            for (BluetoothDevice d : pairedPcs()) p.put(new JSONObject().put("name", name(d)).put("address", d.getAddress()));
            o.put("paired", p);
            synchronized (trace) { o.put("trace", new JSONArray(trace)); }
            String me = null;
            try { me = adapter == null ? null : adapter.getName(); } catch (SecurityException ignored) { }
            o.put("me", me == null ? "" : me);                     // the name a PC lists this device under
        } catch (Exception e) { Log.w(TAG, "kbd state", e); }
        return o.toString();
    }

    private static String name(BluetoothDevice d) {
        if (d == null) return "?";
        try { String n = d.getName(); return n == null || n.isEmpty() ? d.getAddress() : n; } catch (SecurityException e) { return d.getAddress(); }
    }

    private void fail(String reason) { why = reason; push(); }

    private void push() { Listener l = listener; if (l != null) l.state(state()); }

    private final Runnable refresh = this::push;

    private void log(String s) {
        Log.i(TAG, "kbd: " + s);
        String line = new SimpleDateFormat("HH:mm:ss", Locale.ROOT).format(new Date()) + " " + s;
        synchronized (trace) {
            trace.add(line); while (trace.size() > 60) trace.poll();
            ui.removeCallbacks(refresh); ui.postDelayed(refresh, 150);         // the record on the pad follows by itself
            if ((ctx.getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0) return;   // file is for the emulator test
            try (FileWriter w = new FileWriter(new File(ctx.getFilesDir(), "kbd_trace.txt"), true)) { w.write(line + "\n"); } catch (Exception ignored) { }
        }
    }

    static List<String> list(JSONArray a) {
        List<String> out = new ArrayList<>();
        for (int i = 0; i < a.length(); i++) out.add(a.optString(i));
        return out;
    }
}
