package kr.tossfront.calendar;

import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothHidDevice;
import android.bluetooth.BluetoothHidDeviceAppSdpSettings;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.content.Context;
import android.os.Build;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;

/**
 * The board as a Bluetooth keyboard for a PC (Android 9+ HID Device profile).
 * register() makes this device show up as "토스 프론트 키보드"; the PC pairs and connects to it like any keyboard.
 * send() types a button's key sequence (see KeySeq). State changes go to the listener as JSON for the screen.
 * Whether the HID Device role is available depends on the device's Bluetooth stack: state() says why when it is not.
 */
@SuppressLint("MissingPermission")
final class BtKeyboard {
    interface Listener { void state(String json); }

    private static final String TAG = "TFCal";
    private final Context ctx;
    private final Listener listener;
    private final Executor exec = Executors.newSingleThreadExecutor();
    private BluetoothAdapter adapter;
    private BluetoothHidDevice hid;
    private boolean registered;
    private BluetoothDevice host;
    private String why = "";

    BtKeyboard(Context c, Listener l) {
        ctx = c.getApplicationContext();
        listener = l;
        BluetoothManager m = ctx.getSystemService(BluetoothManager.class);
        adapter = m == null ? null : m.getAdapter();
    }

    /** Opens the HID Device profile and registers the keyboard. Safe to call again. */
    void register() {
        if (Build.VERSION.SDK_INT < 28) { why = "안드로이드 9 이상이 필요합니다"; push(); return; }
        if (adapter == null) { why = "이 기기에 블루투스가 없습니다"; push(); return; }
        if (!adapter.isEnabled()) { why = "블루투스가 꺼져 있습니다 — 켜 주세요"; push(); return; }
        if (hid != null) { if (!registered) doRegister(); else push(); return; }
        boolean ok;
        try {
            ok = adapter.getProfileProxy(ctx, new BluetoothProfile.ServiceListener() {
                @Override public void onServiceConnected(int profile, BluetoothProfile proxy) {
                    hid = (BluetoothHidDevice) proxy;
                    doRegister();
                }
                @Override public void onServiceDisconnected(int profile) { hid = null; registered = false; why = "블루투스 키보드 기능이 끊겼습니다"; push(); }
            }, BluetoothProfile.HID_DEVICE);
        } catch (SecurityException e) {
            why = "블루투스 권한이 없습니다"; push(); return;
        }
        if (!ok) { why = "이 기기는 블루투스 키보드(HID 장치) 기능을 지원하지 않습니다"; push(); }
    }

    private void doRegister() {
        try {
            BluetoothHidDeviceAppSdpSettings sdp = new BluetoothHidDeviceAppSdpSettings("토스 프론트 키보드", "일정판 버튼 키보드", "tossfront",
                    BluetoothHidDevice.SUBCLASS1_KEYBOARD, KeySeq.DESCRIPTOR);
            boolean ok = hid.registerApp(sdp, null, null, exec, new BluetoothHidDevice.Callback() {
                @Override public void onAppStatusChanged(BluetoothDevice dev, boolean reg) {
                    registered = reg;
                    why = reg ? "" : "키보드 등록이 풀렸습니다 (다른 앱이 키보드로 쓰는 중일 수 있습니다)";
                    if (reg && dev != null) host = dev;
                    push();
                }
                @Override public void onConnectionStateChanged(BluetoothDevice dev, int state) {
                    if (state == BluetoothProfile.STATE_CONNECTED) host = dev;
                    else if (state == BluetoothProfile.STATE_DISCONNECTED && dev != null && dev.equals(host)) host = null;
                    push();
                }
            });
            if (!ok) { why = "키보드 등록을 거절당했습니다 (이 기기 블루투스가 HID 장치 역할을 막아 두었을 수 있습니다)"; push(); }
        } catch (SecurityException e) {
            why = "블루투스 권한이 없습니다"; push();
        } catch (Exception e) {
            why = "키보드 등록 실패: " + e.getClass().getSimpleName(); push();
        }
    }

    /** Connects to a PC that was paired before (address from state().paired). */
    void connect(String address) {
        if (hid == null || !registered) { register(); return; }
        try {
            BluetoothDevice d = adapter.getRemoteDevice(address);
            if (!hid.connect(d)) { why = "연결 요청이 거절됐습니다"; push(); }
        } catch (Exception e) { why = "연결 실패: " + e.getClass().getSimpleName(); push(); }
    }

    /** Types a key sequence on the connected PC. Returns "" or the reason it was not sent. */
    String send(List<String> seq) {
        BluetoothDevice d = connectedHost();
        if (d == null) return "PC 에 연결돼 있지 않습니다";
        final List<KeySeq.Step> steps;
        try { steps = KeySeq.compile(seq); } catch (IllegalArgumentException e) { return e.getMessage(); }
        exec.execute(() -> {
            try {
                for (KeySeq.Step s : steps) {
                    if (s.report == null) { Thread.sleep(s.waitMs); continue; }
                    hid.sendReport(d, 1, s.report);
                    Thread.sleep(12);                         // the PC must see press and release as separate reports
                }
            } catch (Exception e) {
                Log.w(TAG, "키 보내기 실패", e);
            }
        });
        return "";
    }

    private BluetoothDevice connectedHost() {
        if (hid == null || !registered) return null;
        try {
            List<BluetoothDevice> c = hid.getConnectedDevices();
            if (host != null && c.contains(host)) return host;
            return c.isEmpty() ? null : c.get(0);
        } catch (SecurityException e) { return null; }
    }

    /** {supported, enabled, registered, connected, host, why, paired:[{name,address}]} */
    String state() {
        JSONObject o = new JSONObject();
        try {
            BluetoothDevice h = connectedHost();
            o.put("supported", Build.VERSION.SDK_INT >= 28 && adapter != null);
            o.put("enabled", adapter != null && adapter.isEnabled());
            o.put("registered", registered);
            o.put("connected", h != null);
            o.put("host", h == null ? "" : name(h));
            o.put("why", why);
            JSONArray p = new JSONArray();
            if (adapter != null) for (BluetoothDevice d : adapter.getBondedDevices()) {
                int cls = d.getBluetoothClass() == null ? 0 : d.getBluetoothClass().getMajorDeviceClass();
                if (cls == android.bluetooth.BluetoothClass.Device.Major.COMPUTER || cls == 0)
                    p.put(new JSONObject().put("name", name(d)).put("address", d.getAddress()));
            }
            o.put("paired", p);
        } catch (Exception ignored) { }
        return o.toString();
    }

    private static String name(BluetoothDevice d) {
        try { String n = d.getName(); return n == null || n.isEmpty() ? d.getAddress() : n; } catch (SecurityException e) { return d.getAddress(); }
    }

    private void push() { listener.state(state()); }

    static List<String> list(JSONArray a) {
        List<String> out = new ArrayList<>();
        for (int i = 0; i < a.length(); i++) out.add(a.optString(i));
        return out;
    }
}
