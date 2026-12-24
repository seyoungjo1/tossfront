package kr.tossfront.calendar;

import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattServer;
import android.bluetooth.BluetoothGattServerCallback;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.BluetoothStatusCodes;
import android.bluetooth.le.AdvertiseCallback;
import android.bluetooth.le.AdvertiseData;
import android.bluetooth.le.AdvertiseSettings;
import android.bluetooth.le.BluetoothLeAdvertiser;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelUuid;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

/**
 * The same keyboard over Bluetooth Low Energy (HID over GATT), for devices whose Android has the classic
 * HID Device profile switched off (Google's GSI: bluetooth.profile.hid.device.enabled is only settable by the vendor).
 * Here the app itself serves the keyboard as a GATT service, so that profile is not needed.
 *
 * The roles are reversed compared with the classic profile: this device only advertises, the PC opens the connection
 * (also after a restart). A PC that subscribed once is remembered: bonded PCs do not subscribe again when they return.
 */
@SuppressLint("MissingPermission")
final class BleKeyboard {
    interface Owner { void log(String s); void changed(); void fail(String why); String name(BluetoothDevice d); void link(boolean on, int status); boolean wanted(); }

    private static UUID u(int id) { return new UUID(((long) id << 32) | 0x1000L, 0x800000805F9B34FBL); }
    private static final UUID HID = u(0x1812), BATTERY = u(0x180F), INFO = u(0x180A);
    private static final UUID REPORT = u(0x2A4D), CCCD = u(0x2902), REPORT_REF = u(0x2908);
    private static final int R = BluetoothGattCharacteristic.PROPERTY_READ, N = BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            W = BluetoothGattCharacteristic.PROPERTY_WRITE, WN = BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE;
    private static final int PR = BluetoothGattCharacteristic.PERMISSION_READ, PRE = BluetoothGattCharacteristic.PERMISSION_READ_ENCRYPTED,
            PWE = BluetoothGattCharacteristic.PERMISSION_WRITE_ENCRYPTED;

    private final Context ctx;
    private final Owner owner;
    private final BluetoothManager manager;
    private final BluetoothAdapter adapter;
    private final SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ArrayDeque<BluetoothGattService> todo = new ArrayDeque<>();
    private final Semaphore sent = new Semaphore(0);
    private BluetoothGattServer server;
    private BluetoothGattCharacteristic input;
    private boolean advertising;
    private volatile boolean ready, visible;
    private volatile BluetoothDevice host;
    private volatile byte[] keys = KeySeq.RELEASE;

    BleKeyboard(Context c, BluetoothManager m, SharedPreferences p, Owner o) { ctx = c; manager = m; adapter = m.getAdapter(); prefs = p; owner = o; }

    boolean ready() { return ready; }
    BluetoothDevice host() { return host; }
    /** Has this PC used the keyboard over BLE before? (An old classic pairing cannot be used for it.) */
    boolean knows(BluetoothDevice d) { return d != null && prefs.getStringSet("ble", new HashSet<>()).contains(d.getAddress()); }

    void start() { ui.post(this::open); }
    void stop() { ui.post(() -> { ready = visible = advertising = false; host = null; todo.clear(); if (server != null) try { server.close(); } catch (RuntimeException ignored) { } server = null; }); }

    private void open() {
        if (server != null) { if (ready) advertise(); return; }
        try { server = manager.openGattServer(ctx, callback); } catch (RuntimeException e) { owner.log("BLE 서버 오류: " + e); }
        if (server == null) { owner.log("BLE 서버를 열지 못함"); owner.fail("이 기기의 블루투스가 BLE 키보드를 열지 못했습니다"); return; }
        todo.clear(); todo.add(info()); todo.add(battery()); todo.add(hid());
        next();
    }

    private void next() {
        BluetoothGattService s = todo.peek();
        if (s != null) { if (!server.addService(s)) { owner.log("BLE 서비스 추가 거절"); owner.fail("BLE 키보드 등록을 거절당했습니다"); } return; }
        ready = true; owner.log("BLE 키보드 서비스 준비됨");
        advertise();
    }

    // ── what the PC sees ──
    private static BluetoothGattCharacteristic ch(BluetoothGattService s, int id, int prop, int perm) {
        BluetoothGattCharacteristic c = new BluetoothGattCharacteristic(u(id), prop, perm);
        s.addCharacteristic(c);
        return c;
    }

    private static BluetoothGattService info() {
        BluetoothGattService s = new BluetoothGattService(INFO, BluetoothGattService.SERVICE_TYPE_PRIMARY);
        ch(s, 0x2A29, R, PR); ch(s, 0x2A24, R, PR); ch(s, 0x2A50, R, PR);
        return s;
    }

    private static BluetoothGattService battery() {
        BluetoothGattService s = new BluetoothGattService(BATTERY, BluetoothGattService.SERVICE_TYPE_PRIMARY);
        ch(s, 0x2A19, R | N, PR).addDescriptor(new BluetoothGattDescriptor(CCCD, PR | BluetoothGattCharacteristic.PERMISSION_WRITE));
        return s;
    }

    private BluetoothGattService hid() {
        BluetoothGattService s = new BluetoothGattService(HID, BluetoothGattService.SERVICE_TYPE_PRIMARY);
        ch(s, 0x2A4A, R, PRE);                                               // HID information
        ch(s, 0x2A4B, R, PRE);                                               // report map
        ch(s, 0x2A4C, WN, PWE);                                              // control point (suspend)
        ch(s, 0x2A4E, R | WN, PRE | PWE);                                    // protocol mode
        input = ch(s, 0x2A4D, R | N, PRE);                                   // keys → PC
        input.addDescriptor(new BluetoothGattDescriptor(CCCD, PRE | PWE));
        input.addDescriptor(new BluetoothGattDescriptor(REPORT_REF, PRE));
        ch(s, 0x2A4D, R | W | WN, PRE | PWE).addDescriptor(new BluetoothGattDescriptor(REPORT_REF, PRE));   // Caps/Num Lock lights
        return s;
    }

    private byte[] value(BluetoothGattCharacteristic c) {
        switch ((int) (c.getUuid().getMostSignificantBits() >> 32)) {
            case 0x2A29: return "tossfront".getBytes(StandardCharsets.US_ASCII);
            case 0x2A24: return "calendar keyboard".getBytes(StandardCharsets.US_ASCII);
            case 0x2A50: return new byte[]{1, (byte) 0xFF, (byte) 0xFF, 1, 0, 1, 0};     // PnP id, company "none"
            case 0x2A19: return new byte[]{100};
            case 0x2A4A: return new byte[]{0x11, 0x01, 0, 0x03};
            case 0x2A4B: return KeySeq.DESCRIPTOR;
            case 0x2A4E: return new byte[]{1};
            case 0x2A4D: return (c.getProperties() & N) != 0 ? keys : new byte[1];
            default: return new byte[0];
        }
    }

    private void reply(BluetoothDevice d, int id, int offset, byte[] v) {
        BluetoothGattServer s = server; if (s == null) return;
        if (offset > v.length) s.sendResponse(d, id, BluetoothGatt.GATT_INVALID_OFFSET, offset, null);
        else s.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, offset, Arrays.copyOfRange(v, offset, v.length));
    }

    private final BluetoothGattServerCallback callback = new BluetoothGattServerCallback() {
        @Override public void onServiceAdded(int status, BluetoothGattService s) {
            ui.post(() -> {
                if (server == null) return;
                if (status != BluetoothGatt.GATT_SUCCESS) { owner.log("BLE 서비스 추가 실패 " + status); owner.fail("BLE 키보드 등록 실패 (" + status + ")"); return; }
                todo.poll(); next();
            });
        }
        @Override public void onConnectionStateChange(BluetoothDevice d, int status, int state) {
            boolean on = state == BluetoothProfile.STATE_CONNECTED;
            owner.log("BLE " + (on ? "연결됨" : "끊김 " + status) + ": " + owner.name(d) + (on ? d.getBondState() == BluetoothDevice.BOND_BONDED ? " (페어링됨)" : " (페어링 전)" : ""));
            owner.link(on, status);
            if (on) { if (d.getBondState() == BluetoothDevice.BOND_BONDED && knows(d)) setHost(d); }
            else {
                if (d.equals(host)) { host = null; keys = KeySeq.RELEASE; owner.changed(); }
                ui.postDelayed(BleKeyboard.this::advertise, 300);
            }
        }
        @Override public void onCharacteristicReadRequest(BluetoothDevice d, int id, int offset, BluetoothGattCharacteristic c) {
            if (offset == 0 && c.getUuid().equals(u(0x2A4B))) owner.log("PC 가 키보드 정보를 읽음: " + owner.name(d));
            reply(d, id, offset, value(c));
        }
        @Override public void onCharacteristicWriteRequest(BluetoothDevice d, int id, BluetoothGattCharacteristic c, boolean prepared, boolean respond, int offset, byte[] v) {
            if (respond && server != null) server.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, offset, v);
        }
        @Override public void onDescriptorReadRequest(BluetoothDevice d, int id, int offset, BluetoothGattDescriptor e) {
            boolean in = (e.getCharacteristic().getProperties() & N) != 0;
            if (e.getUuid().equals(REPORT_REF)) reply(d, id, offset, new byte[]{1, (byte) (in ? 1 : 2)});      // report id 1, input / output
            else reply(d, id, offset, new byte[]{(byte) (d.equals(host) ? 1 : 0), 0});
        }
        @Override public void onDescriptorWriteRequest(BluetoothDevice d, int id, BluetoothGattDescriptor e, boolean prepared, boolean respond, int offset, byte[] v) {
            if (respond && server != null) server.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, offset, v);
            if (!e.getUuid().equals(CCCD) || !e.getCharacteristic().getUuid().equals(REPORT) || v == null || v.length == 0) return;
            boolean on = (v[0] & 1) != 0;
            owner.log("PC 가 키 받기를 " + (on ? "켬" : "끔") + ": " + owner.name(d));
            Set<String> s = new HashSet<>(prefs.getStringSet("ble", new HashSet<>()));
            if (on ? s.add(d.getAddress()) : s.remove(d.getAddress())) prefs.edit().putStringSet("ble", s).apply();
            if (on) setHost(d); else if (d.equals(host)) { host = null; owner.changed(); }
        }
        @Override public void onExecuteWrite(BluetoothDevice d, int id, boolean execute) { if (server != null) server.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, 0, null); }
        @Override public void onNotificationSent(BluetoothDevice d, int status) { sent.release(); }
    };

    private void setHost(BluetoothDevice d) {
        host = d;
        prefs.edit().putString("host", d.getAddress()).apply();
        ui.post(this::hide);
        owner.changed();
    }

    // ── being visible to PCs ── only while none is connected
    void advertise() {
        if (!ready || advertising || host != null || !owner.wanted()) { owner.changed(); return; }      // no PC wanted: send nothing
        BluetoothLeAdvertiser a = adapter.getBluetoothLeAdvertiser();
        if (a == null) { owner.log("BLE 알림(advertise) 미지원"); owner.fail("이 기기의 블루투스 칩이 BLE 키보드로 보이기를 지원하지 않습니다"); return; }
        String n = adapter.getName();
        int len = n == null ? 99 : n.getBytes(StandardCharsets.UTF_8).length;
        boolean first = len <= 22, fits = len <= 29;            // 31 bytes: flags 3 + service 4 + name 2+n; else the name goes in the scan response
        advertising = true;
        try {
            a.startAdvertising(new AdvertiseSettings.Builder().setConnectable(true).setTimeout(0)
                            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH).build(),
                    new AdvertiseData.Builder().addServiceUuid(new ParcelUuid(HID)).setIncludeDeviceName(first).build(),
                    new AdvertiseData.Builder().setIncludeDeviceName(fits && !first).build(), adv);
        } catch (RuntimeException e) { advertising = false; owner.log("BLE 알림 오류: " + e); owner.fail("BLE 키보드로 보이기 실패: " + e.getClass().getSimpleName()); }
    }

    /** The device name changed: advertise again with the new one. */
    void renamed() { ui.post(() -> { if (advertising) { hide(); ui.postDelayed(this::advertise, 300); } }); }

    /** Nobody is awaited any more. */
    void rest() { ui.post(() -> { if (advertising && !owner.wanted()) { hide(); owner.log("BLE 신호 끔"); owner.changed(); } }); }

    private void hide() {
        if (!advertising) return;
        advertising = false;
        BluetoothLeAdvertiser a = adapter.getBluetoothLeAdvertiser();
        if (a != null) try { a.stopAdvertising(adv); } catch (RuntimeException ignored) { }
    }

    private final AdvertiseCallback adv = new AdvertiseCallback() {
        @Override public void onStartSuccess(AdvertiseSettings s) { visible = true; owner.log("BLE 키보드로 보이는 중"); owner.changed(); }
        @Override public void onStartFailure(int code) {
            if (code == ADVERTISE_FAILED_ALREADY_STARTED) { visible = true; owner.changed(); return; }
            advertising = false; owner.log("BLE 알림 실패 " + code); owner.fail("BLE 키보드로 보이기 실패 (오류 " + code + ")");
        }
    };

    /** Sends one 8-byte report and waits until the stack took it. Called from the sender thread. */
    boolean send(byte[] report) throws InterruptedException {
        BluetoothDevice d = host; BluetoothGattServer s = server;
        if (d == null || s == null) return false;
        keys = report; sent.drainPermits();
        if (!notify(s, d, report)) return false;
        return sent.tryAcquire(1500, TimeUnit.MILLISECONDS);
    }

    @SuppressWarnings("deprecation")
    private boolean notify(BluetoothGattServer s, BluetoothDevice d, byte[] v) {
        if (Build.VERSION.SDK_INT >= 33) return s.notifyCharacteristicChanged(d, input, false, v) == BluetoothStatusCodes.SUCCESS;
        input.setValue(v);
        return s.notifyCharacteristicChanged(d, input, false);
    }
}
