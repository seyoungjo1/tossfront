package kr.tossfront.calendar;

import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;

import java.io.ByteArrayOutputStream;
import java.io.FileDescriptor;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeUnit;

/**
 * Probe of the card reader that sits behind the Sunmi secure processor (SP) in the stand.
 * The SP is reached over a UART (921600 8N1 raw). Link check: send 'Q', expect 'A'.
 * Frame: DE seq group cmd lenLE payload xor. Payload: argc, then (u16 LE length, bytes) per argument.
 * Only read-type card commands of group 0x12 are sent here (status, poll, power on/off). Nothing else.
 * Device names inside the SP: SCC0 = contact IC, SCCL0 = contactless (RF), MAG = magnetic stripe.
 */
final class SpProbe {
    static final String[] PATHS = System.getProperty("tfcal.sp") != null ? new String[]{System.getProperty("tfcal.sp")}
            : new String[]{"/dev/ttyS3", "/dev/ttyMT1", "/dev/ttyS1", "/dev/ttyS4"};
    private static final int STATUS = 0x0A, POLL = 0x02, ACTIVE = 0x03, POWER_ON = 0x04, POWER_OFF = 0x07;
    private static final int NO_CARD = -12001;
    private String lastSeen = "";

    private final StringBuilder out = new StringBuilder();
    private FileDescriptor fd;
    private int seq;

    static String run() {
        SpProbe p = new SpProbe();
        try { p.probe(); } catch (Throwable t) { p.line("오류: " + t); }
        finally { p.close(); }
        return p.out.toString();
    }

    private void line(String s) { out.append(s).append('\n'); }

    private void probe() {
        line("SELinux: " + sh("getenforce").trim());
        line("앱 보안 영역: " + sh("id -Z").trim());
        String found = null;
        for (String path : PATHS) {
            java.io.File f = new java.io.File(path);
            if (!f.exists()) { line(path + ": 없음"); continue; }
            line(path + ": 있음 · " + sh("ls -lZ " + path).trim());
            if (found == null) found = path;
        }
        if (found == null) { line("결과: 카드 리더 직렬 장치를 찾지 못했습니다"); return; }
        try {
            fd = Os.open(found, OsConstants.O_RDWR | OsConstants.O_NOCTTY | OsConstants.O_NONBLOCK, 0);
        } catch (ErrnoException e) {
            line(found + " 열기 실패: " + OsConstants.errnoName(e.errno) + " (" + e.getMessage() + ")");
            line("결과: " + (e.errno == OsConstants.EACCES || e.errno == OsConstants.EPERM
                    ? "막혀 있습니다 — 일반 앱은 카드 리더에 접근할 수 없습니다 (루트 필요)" : "열지 못했습니다"));
            return;
        }
        line(found + " 열기: 성공");
        String st = sh("stty -F " + found + " 921600 cs8 -cstopb -parenb -crtscts clocal cread raw -echo");
        line("속도 설정(stty): " + (st.trim().isEmpty() ? "성공" : st.trim()));
        drain();
        write(new byte[]{'Q'});
        byte[] r = readRaw(600);
        line("연결 확인 Q → " + hex(r, 16));
        boolean ok = false;
        for (byte b : r) if (b == 'A') ok = true;
        if (!ok) { line("결과: 장치는 열렸지만 보안 칩이 대답하지 않습니다"); return; }
        line("결과: 보안 칩과 연결됐습니다");
        cmd("IC 꽂힘 상태", STATUS, "SCC0");
        byte[] base = cmd("RF 상태", STATUS, "SCCL0");
        byte[] basePoll = cmd("RF 찾기", POLL, "SCCL0");
        cmd("RF 활성화(03)", ACTIVE, "SCCL0", 0);
        cmd("RF 켜기(04)", POWER_ON, "SCCL0", 0, 256);
        cmd("RF 끄기", POWER_OFF, "SCCL0");
        // 15 seconds: keep asking while the badge is held on the stand, and catch the moment it changes.
        line("— 15초 동안 지켜봅니다: 사원증을 받침의 대는 표시 위에 올렸다가 떼 보세요 —");
        final int bs = lastCodeOf(base), bp = lastCodeOf(basePoll);
        long end = System.currentTimeMillis() + 15000;
        int tries = 0;
        boolean seen = false;
        while (System.currentTimeMillis() < end) {
            tries++;
            byte[] rs = quiet(STATUS, "SCCL0");
            byte[] pl = quiet(POLL, "SCCL0");
            int cs = lastCodeOf(rs), cp = lastCodeOf(pl);
            String now = "상태=" + cs + " 찾기=" + cp;
            if (!now.equals(lastSeen)) {          // timeline: log only when the answers change
                line(String.format(java.util.Locale.ROOT, "%5.1f초  %s · 찾기 대답 %s", (System.currentTimeMillis() - (end - 15000)) / 1000.0, now, pl == null ? "없음" : hex(pl, 40)));
                lastSeen = now;
            }
            boolean changed = (cs != Integer.MIN_VALUE && cs != bs) || (cp != Integer.MIN_VALUE && cp != bp);
            if (changed && !seen) {
                seen = true;
                line("변화 감지 (" + tries + "번째)");
                cmd("RF 상태", STATUS, "SCCL0");
                cmd("RF 찾기", POLL, "SCCL0");
                cmd("RF 활성화(03)", ACTIVE, "SCCL0", 0);
                cmd("RF 켜기(04)", POWER_ON, "SCCL0", 0, 256);
                cmd("RF 끄기", POWER_OFF, "SCCL0");
            }
            sleep(300);
        }
        if (!seen && (bs != Integer.MIN_VALUE && bs != NO_CARD || bp != Integer.MIN_VALUE && bp != NO_CARD))
            line("참고: 처음부터 RF 결과가 '카드 없음(-12001)' 이 아니었습니다 (상태=" + bs + ", 찾기=" + bp + ") — 사원증을 떼고 다시 점검해 보세요");
        line(seen ? "결과: RF 에서 카드 반응이 있었습니다 — 위 값으로 사원증 읽기를 만들 수 있습니다"
                : "결과: 15초 동안 RF 반응 없음 (" + tries + "번 물어봄) — 사원증을 받침의 대는 표시 위에 올려 둔 채 다시 점검해 보세요");
    }

    /** Same as cmd() but does not log; returns the payload or null. */
    private byte[] quiet(int c, Object... args) {
        int len = out.length();
        byte[] p = cmd("", c, args);
        out.setLength(len);
        return p;
    }

    private static int lastCodeOf(byte[] payload) {
        if (payload == null || payload.length < 8 || payload[1] < 1 || (payload[2] & 0xff) != 4 || payload[3] != 0) return Integer.MIN_VALUE;
        return (payload[4] & 0xff) | (payload[5] & 0xff) << 8 | (payload[6] & 0xff) << 16 | payload[7] << 24;
    }

    /** Sends one card command and logs the result code and the reply payload. Returns the payload or null. */
    private byte[] cmd(String label, int c, Object... args) {
        ByteArrayOutputStream pl = new ByteArrayOutputStream();
        pl.write(args.length);
        for (Object a : args) {
            byte[] v;
            if (a instanceof String) {
                byte[] s = ((String) a).getBytes(StandardCharsets.US_ASCII);
                v = new byte[s.length + 1];
                System.arraycopy(s, 0, v, 0, s.length);
            } else {
                int n = (Integer) a;
                v = new byte[]{(byte) n, (byte) (n >> 8), (byte) (n >> 16), (byte) (n >> 24)};
            }
            pl.write(v.length & 0xff); pl.write(v.length >> 8); pl.write(v, 0, v.length);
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
        write(f);
        byte[] rep = readFrame(1500);
        if (rep == null) { line(label + ": 대답 없음"); return null; }
        int len = (rep[4] & 0xff) | (rep[5] & 0xff) << 8;
        byte[] payload = new byte[len];
        System.arraycopy(rep, 6, payload, 0, len);
        String code = "";
        if (len >= 8 && payload[1] >= 1 && (payload[2] & 0xff) == 4 && payload[3] == 0) {
            int v = (payload[4] & 0xff) | (payload[5] & 0xff) << 8 | (payload[6] & 0xff) << 16 | payload[7] << 24;
            code = " 결과=" + v + (v == -12001 ? "(카드 없음)" : "");
        }
        line(label + ":" + code + " · " + hex(payload, 48));
        return payload;
    }

    private byte[] readFrame(int ms) {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        long end = System.currentTimeMillis() + ms;
        byte[] one = new byte[512];
        while (System.currentTimeMillis() < end) {
            int n = readSome(one);
            if (n > 0) b.write(one, 0, n);
            byte[] a = b.toByteArray();
            int s = 0;
            while (s < a.length && (a[s] & 0xff) != 0xDE) s++;
            if (a.length - s >= 6) {
                int len = (a[s + 4] & 0xff) | (a[s + 5] & 0xff) << 8;
                if (a.length - s >= len + 7) {
                    byte[] f = new byte[len + 7];
                    System.arraycopy(a, s, f, 0, f.length);
                    return f;
                }
            }
            if (n <= 0) sleep(10);
        }
        return null;
    }

    private byte[] readRaw(int ms) {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        long end = System.currentTimeMillis() + ms;
        byte[] one = new byte[64];
        while (System.currentTimeMillis() < end) {
            int n = readSome(one);
            if (n > 0) { b.write(one, 0, n); if (b.size() > 0 && one[n - 1] == 'A') break; }
            else sleep(10);
        }
        return b.toByteArray();
    }

    private int readSome(byte[] buf) {
        try { return Os.read(fd, buf, 0, buf.length); } catch (Exception e) { return -1; }
    }

    private void drain() { byte[] t = new byte[256]; for (int i = 0; i < 20 && readSome(t) > 0; i++) { } }

    private void write(byte[] b) {
        try { Os.write(fd, b, 0, b.length); } catch (Exception e) { line("쓰기 실패: " + e.getMessage()); }
    }

    private void close() {
        if (fd != null) try { Os.close(fd); } catch (Exception ignored) { }
        fd = null;
    }

    private static void sleep(long ms) { try { Thread.sleep(ms); } catch (InterruptedException ignored) { } }

    static String hex(byte[] b, int max) {
        StringBuilder s = new StringBuilder();
        for (int i = 0; i < b.length && i < max; i++) s.append(String.format("%02X ", b[i] & 0xff));
        if (b.length > max) s.append("… (").append(b.length).append("바이트)");
        return b.length == 0 ? "(없음)" : s.toString().trim();
    }

    /** Runs a shell command as this app and returns stdout+stderr (short). */
    static String sh(String c) {
        try {
            Process p = new ProcessBuilder("/system/bin/sh", "-c", c).redirectErrorStream(true).start();
            p.waitFor(3, TimeUnit.SECONDS);
            InputStream in = p.getInputStream();
            byte[] buf = new byte[2048];
            int n = in.available() > 0 ? in.read(buf) : 0;
            p.destroy();
            return n > 0 ? new String(buf, 0, n, StandardCharsets.UTF_8) : "";
        } catch (Exception e) {
            return e.getClass().getSimpleName();
        }
    }
}
