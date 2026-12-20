package kr.tossfront.calendar;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.MulticastSocket;
import java.net.SocketTimeoutException;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;

/**
 * PC 직접 연결(랜 케이블) 받기 — 안드로이드 기능 없이 java.net 만 쓴다 (PC 에서도 시험할 수 있게).
 *
 *  · 찾기   UDP 8687 : PC 가 "TFCAL?" 를 IPv6 all-nodes(ff02::1) · IPv4 브로드캐스트로 보내면 "TFCAL!{…}" 로 답한다
 *  · 받기   TCP 8686 : PUT /tfcal/calendar · /tfcal/memo  (머리 X-TFCal-Key: 연결 코드 6자리)
 *                       GET /tfcal/hello  → {app, version, name}  (코드 없이)
 *  받은 것은 dir/lan-<이름>.json 으로 저장하고 listener 에 알린다. 공유기가 없는 직결에서도 되도록
 *  케이블을 꽂으면 저절로 생기는 IPv6 내부 주소(fe80::)로도 받는다.
 */
public class LanServer {
    public static final int HTTP_PORT = 8686, FIND_PORT = 8687;
    private static final int MAX_BODY = 8 * 1024 * 1024;
    private static final String[] NAMES = {"calendar", "memo"};

    public interface Listener { void onReceived(String name); }

    private final File dir;
    private final String code, version, name;
    private final Listener listener;
    private volatile boolean running;
    private ServerSocket server;
    private MulticastSocket finder;
    private final HashSet<String> joined = new HashSet<>();
    private volatile long lastAt;
    private volatile String lastFrom = "";

    public LanServer(File dir, String code, String version, String name, Listener listener) {
        this.dir = dir; this.code = code; this.version = version; this.name = name; this.listener = listener;
    }

    public synchronized void start(int httpPort, int findPort) throws IOException {
        if (running) return;
        running = true;
        server = new ServerSocket();
        server.setReuseAddress(true);
        server.bind(new InetSocketAddress(httpPort));                 // 모든 주소 (IPv4 · IPv6)
        finder = new MulticastSocket(null);
        finder.setReuseAddress(true);
        finder.setBroadcast(true);
        finder.bind(new InetSocketAddress(findPort));
        finder.setSoTimeout(30000);
        joinAllNodes();
        Thread a = new Thread(this::acceptLoop, "tfcal-lan-http"); a.setDaemon(true); a.start();
        Thread b = new Thread(this::findLoop, "tfcal-lan-find"); b.setDaemon(true); b.start();
    }

    public void start() throws IOException { start(HTTP_PORT, FIND_PORT); }

    public synchronized void stop() {
        running = false;
        try { if (server != null) server.close(); } catch (IOException ignored) { }
        if (finder != null) finder.close();
    }

    public int httpPort() { return server == null ? 0 : server.getLocalPort(); }
    public int findPort() { return finder == null ? 0 : finder.getLocalPort(); }
    public long lastAt() { return lastAt; }
    public String lastFrom() { return lastFrom; }

    public File file(String n) { return new File(dir, "lan-" + n + ".json"); }

    public String read(String n) {
        if (!valid(n)) return null;
        File f = file(n);
        if (!f.isFile()) return null;
        try (InputStream in = new java.io.FileInputStream(f)) { return new String(readAll(in, MAX_BODY), StandardCharsets.UTF_8); }
        catch (IOException e) { return null; }
    }

    private static boolean valid(String n) { for (String x : NAMES) if (x.equals(n)) return true; return false; }

    private String hello() {
        return "{\"app\":\"tfcal\",\"version\":\"" + esc(version) + "\",\"name\":\"" + esc(name) + "\",\"port\":" + httpPort() + "}";
    }

    /**
     * IPv6 '같은 선의 모든 기기'(ff02::1) 그룹에 랜 카드마다 가입한다. 리눅스(안드로이드)는 가입 없이도 받지만
     * 윈도우 등은 가입한 소켓에만 넘겨주므로 확실하게. 케이블을 나중에 꽂아도 되게 30초마다 새 카드를 다시 본다.
     */
    private void joinAllNodes() {
        try {
            InetAddress all = InetAddress.getByName("ff02::1");
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                try {
                    if (!ni.isUp() || ni.isLoopback() || !ni.supportsMulticast() || joined.contains(ni.getName())) continue;
                    finder.joinGroup(new InetSocketAddress(all, 0), ni);
                    joined.add(ni.getName());
                } catch (IOException ignored) { }
            }
        } catch (Exception ignored) { }
    }

    // ── 찾기 (UDP) ──
    private void findLoop() {
        byte[] buf = new byte[512];
        while (running) {
            try {
                DatagramPacket p = new DatagramPacket(buf, buf.length);
                try { finder.receive(p); } catch (SocketTimeoutException t) { joinAllNodes(); continue; }
                String msg = new String(p.getData(), 0, p.getLength(), StandardCharsets.UTF_8);
                if (!msg.startsWith("TFCAL?")) continue;
                byte[] out = ("TFCAL!" + hello()).getBytes(StandardCharsets.UTF_8);
                finder.send(new DatagramPacket(out, out.length, p.getSocketAddress()));
            } catch (IOException e) {
                if (!running) return;
            }
        }
    }

    // ── 받기 (HTTP) ──
    private void acceptLoop() {
        while (running) {
            try {
                final Socket s = server.accept();
                Thread t = new Thread(() -> handle(s), "tfcal-lan-conn"); t.setDaemon(true); t.start();
            } catch (IOException e) {
                if (!running) return;
            }
        }
    }

    private void handle(Socket s) {
        try (Socket sock = s) {
            sock.setSoTimeout(20000);
            InputStream in = sock.getInputStream();
            String head = readHead(in);
            if (head == null) return;
            String[] lines = head.split("\r\n");
            String[] req = lines[0].split(" ");
            if (req.length < 2) { reply(sock, 400, "{\"ok\":false,\"error\":\"bad request\"}"); return; }
            String method = req[0], path = req[1];
            int len = 0; String key = "";
            for (int i = 1; i < lines.length; i++) {
                int c = lines[i].indexOf(':');
                if (c < 0) continue;
                String k = lines[i].substring(0, c).trim().toLowerCase(Locale.ROOT), v = lines[i].substring(c + 1).trim();
                if (k.equals("content-length")) { try { len = Integer.parseInt(v); } catch (NumberFormatException e) { len = -1; } }
                if (k.equals("x-tfcal-key")) key = v;
            }
            if (method.equals("GET") && path.equals("/tfcal/hello")) { reply(sock, 200, hello()); return; }
            if (!method.equals("PUT") || !path.startsWith("/tfcal/") || !valid(path.substring(7))) { reply(sock, 404, "{\"ok\":false,\"error\":\"not found\"}"); return; }
            if (!MessageDigest.isEqual(key.getBytes(StandardCharsets.UTF_8), code.getBytes(StandardCharsets.UTF_8))) {
                reply(sock, 403, "{\"ok\":false,\"error\":\"연결 코드가 다릅니다\"}"); return;
            }
            if (len < 0 || len > MAX_BODY) { reply(sock, 413, "{\"ok\":false,\"error\":\"too large\"}"); return; }
            byte[] body = readN(in, len);
            String n = path.substring(7);
            File tmp = new File(dir, "lan-" + n + ".json.tmp");
            try (OutputStream o = new FileOutputStream(tmp)) { o.write(body); }
            if (!tmp.renameTo(file(n))) { reply(sock, 500, "{\"ok\":false,\"error\":\"저장 실패\"}"); return; }
            lastAt = System.currentTimeMillis();
            InetAddress from = sock.getInetAddress();
            lastFrom = from == null ? "" : from.getHostAddress();
            reply(sock, 200, "{\"ok\":true,\"bytes\":" + body.length + "}");
            if (listener != null) listener.onReceived(n);
        } catch (IOException ignored) {
        }
    }

    private static String readHead(InputStream in) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        int c, m = 0;
        while ((c = in.read()) >= 0) {
            b.write(c);
            m = (c == '\r' || c == '\n') ? m + 1 : 0;
            if (m == 4) return new String(b.toByteArray(), StandardCharsets.ISO_8859_1).trim();
            if (b.size() > 16384) return null;
        }
        return null;
    }

    private static byte[] readN(InputStream in, int n) throws IOException {
        byte[] out = new byte[n];
        int off = 0;
        while (off < n) { int r = in.read(out, off, n - off); if (r < 0) throw new IOException("짧은 본문"); off += r; }
        return out;
    }

    private static byte[] readAll(InputStream in, int max) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        byte[] buf = new byte[16384]; int r;
        while ((r = in.read(buf)) >= 0) { b.write(buf, 0, r); if (b.size() > max) throw new IOException("too large"); }
        return b.toByteArray();
    }

    private static void reply(Socket s, int code, String json) throws IOException {
        byte[] body = json.getBytes(StandardCharsets.UTF_8);
        String h = "HTTP/1.1 " + code + " X\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: " + body.length + "\r\nConnection: close\r\n\r\n";
        OutputStream o = s.getOutputStream();
        o.write(h.getBytes(StandardCharsets.ISO_8859_1)); o.write(body); o.flush();
    }

    static String esc(String s) { return s == null ? "" : s.replace("\\", "\\\\").replace("\"", "\\\""); }

    /** 이 기기의 주소들 (화면에 보여 주기용) — 랜 케이블 쪽 IPv4 · IPv6 내부 주소 */
    public static List<String> addresses() {
        List<String> out = new ArrayList<>();
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    String h = a.getHostAddress();
                    int pct = h.indexOf('%');
                    if (pct >= 0) h = h.substring(0, pct);
                    out.add(ni.getName() + " " + (a instanceof Inet6Address ? "[" + h + "]" : h));
                }
            }
        } catch (Exception ignored) { }
        return out;
    }
}
