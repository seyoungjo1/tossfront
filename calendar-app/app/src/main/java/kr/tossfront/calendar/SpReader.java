package kr.tossfront.calendar;

import android.system.Os;
import android.system.OsConstants;

import java.io.ByteArrayOutputStream;
import java.io.FileDescriptor;
import java.nio.charset.StandardCharsets;

/**
 * Waits for a card on the stand's contactless (RF) reader, which sits behind the Sunmi secure processor (SP)
 * on a UART, and reports the card's identifying bytes.
 *
 * How a tap is noticed: the SP's answers to "status" and "poll" for the RF device (SCCL0) differ while a card
 * is on the reader. The answers seen at start (no card) are the baseline; when they change, the reader tries
 * "activate" (03) and "power on" (04) and takes the extra data of the first successful answer (UID / ATS) as
 * the card's identity, then powers the card off and waits until the answers return to the baseline.
 * If those calls fail, the change was not a card and the baseline is re-learned.
 *
 * Only read-type card commands of group 0x12 are sent: 02 poll, 03 activate, 04 power on, 07 power off, 0A status.
 */
final class SpReader implements Runnable {
    interface Callback {
        void card(String hex);        // identity bytes, lower-case hex
        void noId(String detail);     // a card answered but gave no identifying data
        default void trace(String line) { }   // what the reader sees (shown while registering)
    }

    private static final int POLL = 0x02, ACTIVE = 0x03, POWER_ON = 0x04, POWER_OFF = 0x07, STATUS = 0x0A;
    private static final String RF = "SCCL0";
    /** SP device names for contactless cards, from the Sunmi SDK (AidlConstants.CardType). */
    private static final String[] DEVICES = {"Mifare", "SCCL0", "Desfire", "MPLUS", "Felica"};
    /** The device name that returned a card number last time (kept for this app run). */
    private static volatile String goodDev;

    /** The SDK card-type bit for a device name. */
    private static int typeBit(String dev) {
        switch (dev) {
            case "SCCL0": return 1 << 2;
            case "Mifare": return 1 << 3;
            case "Felica": return 1 << 5;
            case "MPLUS": return 1 << 7;
            case "Desfire": return 1 << 8;
            default: return 0;
        }
    }

    private final String path;
    private final Callback cb;
    private volatile boolean running;
    private Thread thread;
    private FileDescriptor fd;
    private int seq;
    private byte[] lastStatus, lastPoll;
    private String lastSig = "";
    private final long t0 = System.currentTimeMillis();

    SpReader(String path, Callback cb) { this.path = path; this.cb = cb; }

    /** true when the reader device exists and this app may read and write it. */
    static boolean available(String path) {
        java.io.File f = new java.io.File(path);
        return f.exists() && f.canRead() && f.canWrite();
    }

    /** One-shot: an instance runs once. To wait again after stop(), make a new SpReader. */
    synchronized void start() {
        if (thread != null) return;
        running = true;
        thread = new Thread(this, "sp-reader");
        thread.start();
    }

    /** Does not wait: the reader thread notices within a few milliseconds, closes the port and ends. */
    synchronized void stop() {
        running = false;
        if (thread != null) thread.interrupt();
    }

    boolean isRunning() { return running; }

    @Override
    public void run() {
        sleep(400);                                         // let a previous reader close the port first
        while (running) {
            try {
                if (open()) watch();
            } catch (Exception ignored) {
            } finally {
                close();
            }
            if (running) sleep(3000);
        }
    }

    private void watch() {
        String base = null;
        boolean present = false;
        cb.trace("받침 리더 연결됨 — 대기 중");
        while (running) {
            String sig = signature();
            if (sig == null) { cb.trace("받침 리더 대답 없음 — 다시 연결합니다"); return; }   // link lost: reopen
            if (!sig.equals(lastSig)) {
                lastSig = sig;
                cb.trace(String.format(java.util.Locale.ROOT, "%.1f초 상태/찾기=%s · 찾기 %s", (System.currentTimeMillis() - t0) / 1000.0, sig, SpProbe.hex(lastPoll, 24)));
            }
            if (base == null) {                             // learn the no-card answers
                String again = signature();
                if (again == null) return;
                if (sig.equals(again)) base = sig;
                sleep(250);
                continue;
            }
            int pc = code(lastPoll);
            boolean now = pc != Integer.MIN_VALUE ? pc >= 0 : !sig.equals(base);   // poll 0 = card on the reader, -12001 = none
            if (now && !present) {
                present = true;
                identify();                                  // once per tap: lift the card and tap again to retry
            } else if (!now) {
                present = false;
            }
            sleep(250);
        }
    }

    /** "status-code/poll-code" for the RF device, or null when the SP does not answer. */
    private String signature() {
        byte[] s = cmd(STATUS), p = cmd(POLL);
        if (s == null || p == null) return null;
        lastStatus = s; lastPoll = p;
        return code(s) + "/" + code(p) + "/" + extra(s).length + "/" + extra(p).length;
    }

    /** Reads the card's identity; returns null when neither call succeeded (no card). */
    private byte[] identify() {
        byte[] best = null;
        boolean answered = false;
        // 1) the answers that just changed may already carry the card's data (poll first)
        for (byte[] r : new byte[][]{lastPoll, lastStatus}) {
            byte[] data = extra(r);
            if (code(r) >= 0 && data.length >= 4) { best = data; cb.trace("번호: 찾기/상태 대답에서 " + data.length + "바이트"); break; }
        }
        // 2) otherwise open the card under each SP device name the Sunmi SDK uses for contactless cards
        //    (AidlConstants.CardType: NFC "SCCL0", MIFARE "Mifare", DESFIRE "Desfire", MIFARE_PLUS "MPLUS", FELICA "Felica").
        //    On the device "SCCL0" detects the badge (poll 0) but cannot open it (-12520): a MIFARE badge is not ISO 14443-4.
        if (best == null) {
            String[] order = DEVICES;
            if (goodDev != null) { order = new String[DEVICES.length + 1]; order[0] = goodDev; System.arraycopy(DEVICES, 0, order, 1, DEVICES.length); }
            outer:
            for (String dev : order) {
                StringBuilder t = new StringBuilder(dev + ":");
                for (int k = 0; k < 4; k++) {
                    byte[] r;
                    String what;
                    if (k == 0) { r = cmdOn(dev, POLL); what = "찾기"; }
                    else if (k == 1) { r = cmdOn(dev, ACTIVE, 0); what = "활성화"; }
                    else if (k == 2) { r = cmdOn(dev, ACTIVE, typeBit(dev)); what = "활성화" + typeBit(dev); }
                    else { r = cmdOn(dev, POWER_ON, 0, 256); what = "켜기"; }
                    int rc = code(r);
                    byte[] data = extra(r);
                    t.append(' ').append(what).append('=').append(r == null ? "없음" : String.valueOf(rc)).append(data.length > 0 ? "+" + data.length + "B" : "");
                    if (r != null && rc >= 0) answered = true;
                    if (r != null && rc >= 0 && data.length >= 4) { best = data; goodDev = dev; t.append(" ✓"); cb.trace(t.toString()); break outer; }
                }
                cb.trace(t.toString());
                cmdOn(dev, POWER_OFF);
            }
        }
        if (best != null) {
            byte[] uid = uid(best);
            cb.trace("카드 번호(앞부분) " + hex(uid) + " · 전체 " + hex(best));
            cb.card(hex(uid));
            return best;
        }
        if (answered) { cb.noId("카드가 대답했지만 번호가 없습니다"); return new byte[0]; }
        cb.trace("카드 번호를 얻지 못함 — 사원증을 뗐다가 다시 대면 다시 시도합니다");
        return null;
    }

    // ── link ──

    private boolean open() {
        try {
            fd = Os.open(path, OsConstants.O_RDWR | OsConstants.O_NOCTTY | OsConstants.O_NONBLOCK, 0);
        } catch (Exception e) {
            fd = null;
            return false;
        }
        SpProbe.sh("stty -F " + path + " 921600 cs8 -cstopb -parenb -crtscts clocal cread raw -echo");
        drain();
        write(new byte[]{'Q'});
        long end = System.currentTimeMillis() + 800;
        byte[] b = new byte[64];
        while (System.currentTimeMillis() < end) {
            int n = readSome(b);
            for (int i = 0; i < n; i++) if (b[i] == 'A') { seq = 0; return true; }
            if (n <= 0) sleep(10);
        }
        return false;
    }

    private void close() {
        if (fd != null) try { Os.close(fd); } catch (Exception ignored) { }
        fd = null;
    }

    /** Sends one group-0x12 card command for the RF device (SCCL0 is added here; args are int32 only) and returns the reply payload, or null. */
    private byte[] cmd(int c, Object... args) { return cmdOn(RF, c, args); }

    /** Same, for another SP device name (Sunmi SDK CardType: NFC "SCCL0", MIFARE "Mifare", DESFIRE "Desfire", ...). */
    private byte[] cmdOn(String device, int c, Object... args) {
        ByteArrayOutputStream pl = new ByteArrayOutputStream();
        pl.write(args.length + 1);
        byte[] dev = (device + "\0").getBytes(StandardCharsets.US_ASCII);
        pl.write(dev.length); pl.write(0); pl.write(dev, 0, dev.length);
        for (Object a : args) {
            int n = (Integer) a;
            pl.write(4); pl.write(0);
            pl.write(n); pl.write(n >> 8); pl.write(n >> 16); pl.write(n >> 24);
        }
        byte[] p = pl.toByteArray();
        byte[] f = new byte[p.length + 7];
        f[0] = (byte) 0xDE; f[1] = (byte) (seq++ & 0xff); f[2] = 0x12; f[3] = (byte) c;
        f[4] = (byte) p.length; f[5] = (byte) (p.length >> 8);
        System.arraycopy(p, 0, f, 6, p.length);
        int x = 0;
        for (int i = 0; i < f.length - 1; i++) x ^= f[i];
        f[f.length - 1] = (byte) x;
        drain();
        if (!write(f)) return null;
        byte[] rep = readFrame(1500);
        if (rep == null || (rep[3] & 0xff) != c) return null;
        int len = (rep[4] & 0xff) | (rep[5] & 0xff) << 8;
        byte[] payload = new byte[len];
        System.arraycopy(rep, 6, payload, 0, len);
        return payload;
    }

    /** First argument of a reply payload: the signed 32-bit result, or Integer.MIN_VALUE. */
    static int code(byte[] p) {
        if (p == null || p.length < 8 || p[1] < 1 || (p[2] & 0xff) != 4 || p[3] != 0) return Integer.MIN_VALUE;
        return (p[4] & 0xff) | (p[5] & 0xff) << 8 | (p[6] & 0xff) << 16 | p[7] << 24;
    }

    /**
     * Only the leading card number (UID) is used to register and unlock, so later bytes that change from read to read
     * do not matter. If a length byte (4, 7 or 10 = UID sizes) leads the data, that many bytes follow it; otherwise the
     * first 7 bytes (or all, if shorter).
     */
    static byte[] uid(byte[] d) {
        for (int at = 0; at <= 1 && at < d.length; at++) {
            int n = d[at] & 0xff;
            if ((n == 4 || n == 7 || n == 10) && d.length >= at + 1 + n) return java.util.Arrays.copyOfRange(d, at + 1, at + 1 + n);
        }
        return java.util.Arrays.copyOf(d, Math.min(7, d.length));
    }

    /** All arguments after the result, concatenated (the card's UID / ATS / ATR). */
    static byte[] extra(byte[] p) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        if (p == null || p.length < 2) return new byte[0];
        int argc = p[1] & 0xff, i = 2;
        for (int a = 0; a < argc && i + 2 <= p.length; a++) {
            int n = (p[i] & 0xff) | (p[i + 1] & 0xff) << 8;
            i += 2;
            if (i + n > p.length) break;
            if (a > 0) out.write(p, i, n);
            i += n;
        }
        return out.toByteArray();
    }

    private byte[] readFrame(int ms) {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        long end = System.currentTimeMillis() + ms;
        byte[] buf = new byte[512];
        while (System.currentTimeMillis() < end && running) {
            int n = readSome(buf);
            if (n > 0) b.write(buf, 0, n);
            byte[] a = b.toByteArray();
            int s = 0;
            while (s < a.length && (a[s] & 0xff) != 0xDE) s++;
            if (a.length - s >= 6) {
                int len = (a[s + 4] & 0xff) | (a[s + 5] & 0xff) << 8;
                if (a.length - s >= len + 7) {
                    byte[] f = new byte[len + 7];
                    System.arraycopy(a, s, f, 0, f.length);
                    int x = 0;
                    for (int i = 0; i < f.length - 1; i++) x ^= f[i];
                    return x == (f[f.length - 1] & 0xff) || (x & 0xff) == (f[f.length - 1] & 0xff) ? f : null;
                }
            }
            if (n <= 0) sleep(5);
        }
        return null;
    }

    private int readSome(byte[] buf) {
        try { return Os.read(fd, buf, 0, buf.length); } catch (Exception e) { return -1; }
    }

    private void drain() { byte[] t = new byte[256]; for (int i = 0; i < 20 && readSome(t) > 0; i++) { } }

    private boolean write(byte[] b) {
        try { Os.write(fd, b, 0, b.length); return true; } catch (Exception e) { return false; }
    }

    private static void sleep(long ms) { try { Thread.sleep(ms); } catch (InterruptedException ignored) { } }

    static String hex(byte[] b) {
        StringBuilder s = new StringBuilder();
        for (byte x : b) s.append(String.format(java.util.Locale.ROOT, "%02x", x & 0xff));
        return s.toString();
    }
}
