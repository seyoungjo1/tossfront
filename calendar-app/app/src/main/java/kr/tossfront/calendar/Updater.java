package kr.tossfront.calendar;

import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;

/**
 * Keeps the app up to date from the download page (version.json next to the APK).
 * New version → download → check size, SHA-256, package, version and signer → install when nobody is using the board.
 * Android 12+ lets an app update itself without asking, once "install unknown apps" is allowed for it; BootReceiver then
 * brings the board back. Android itself also refuses an APK signed with another key.
 */
final class Updater {
    static final String BASE = "https://seyoungjo1.github.io/tossfront/calendar/download/";
    private static final String TAG = "TFCal";
    private static final long FIRST = 60_000, EVERY = 3 * 3600_000L, WAIT = 30_000, IDLE = 3 * 60_000, RETRY = 24 * 3600_000L;
    private static final int MAX = 80 << 20;

    interface Listener { void changed(String json); void confirm(Intent i); }

    private static Updater inst;
    static volatile long lastTouch = SystemClock.elapsedRealtime();

    static synchronized Updater get(Context c, Listener l) {
        if (inst == null) inst = new Updater(c.getApplicationContext());
        if (l != null) inst.listener = l;
        return inst;
    }

    private final Context ctx;
    private final Handler h;
    private final SharedPreferences prefs;
    private final boolean debug;
    private volatile Listener listener;
    private volatile String status = "", latest = "", note = "";
    private volatile boolean manual;
    private int code;                                     // version of the checked file waiting to be installed (0 = none)

    private Updater(Context c) {
        ctx = c; prefs = c.getSharedPreferences("update", Context.MODE_PRIVATE);
        debug = (c.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0;
        HandlerThread t = new HandlerThread("updater"); t.start(); h = new Handler(t.getLooper());
        h.postDelayed(this::tick, debug ? 3000 : FIRST);
    }

    boolean allowed() { return ctx.getPackageManager().canRequestPackageInstalls(); }

    String state() {
        JSONObject o = new JSONObject();
        try { o.put("latest", latest).put("note", note).put("status", status).put("allowed", allowed()).put("ready", code > 0).put("at", prefs.getLong("at", 0)); } catch (Exception ignored) { }
        return o.toString();
    }

    /** The user asked: check now and install without waiting for an idle moment. */
    void now() { h.post(() -> { manual = true; try { check(); if (code > 0) install(); } finally { if (status.startsWith("업데이트 확인 실패") || status.startsWith("최신")) manual = false; } }); }

    private void say(String s) { status = s; Log.i(TAG, "update: " + s); mark(s); Listener l = listener; if (l != null) l.changed(state()); }

    private void mark(String s) {                          // read by the emulator test
        if (debug) try (java.io.FileWriter w = new java.io.FileWriter(new File(ctx.getFilesDir(), "update_trace.txt"), true)) { w.write(s + "\n"); } catch (IOException ignored) { }
    }

    private void tick() {
        h.removeCallbacks(tickLater); h.postDelayed(tickLater, EVERY);
        check();
        if (code > 0) waitIdle();
    }
    private final Runnable tickLater = this::tick;
    private final Runnable idleLater = this::waitIdle;

    /** Installs once the board has not been touched for a while. Another app in use, or a recent touch: wait. */
    private void waitIdle() {
        h.removeCallbacks(idleLater);
        if (code == 0) return;
        if (!allowed()) { say("설치 허용이 필요합니다"); h.postDelayed(idleLater, 10 * 60_000); return; }
        PowerManager pm = ctx.getSystemService(PowerManager.class);
        boolean off = pm != null && !pm.isInteractive();
        boolean idle = SystemClock.elapsedRealtime() - lastTouch > (debug ? 5000 : IDLE);
        if (off || (LockService.visible && idle && !BtKeyboard.pairing())) install();
        else h.postDelayed(idleLater, debug ? 1000 : WAIT);
    }

    private String base() {                               // debug builds: the test's own server
        if (debug) try { return new String(Files.readAllBytes(new File(ctx.getFilesDir(), "update_url.txt").toPath()), StandardCharsets.UTF_8).trim(); } catch (IOException ignored) { }
        return BASE;
    }

    private static HttpURLConnection open(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(15000); c.setReadTimeout(30000); c.setUseCaches(false);
        if (c.getResponseCode() != 200) { int r = c.getResponseCode(); c.disconnect(); throw new IOException("HTTP " + r); }
        return c;
    }

    private void check() {
        File apk = new File(ctx.getCacheDir(), "update.apk");
        try {
            PackageInfo me = ctx.getPackageManager().getPackageInfo(ctx.getPackageName(), 0);
            HttpURLConnection c = open(base() + "version.json?t=" + System.currentTimeMillis());
            JSONObject v;
            try (InputStream in = c.getInputStream()) {
                ByteArrayOutputStream b = new ByteArrayOutputStream(); byte[] buf = new byte[4096]; int n;
                while ((n = in.read(buf)) > 0 && b.size() < 65536) b.write(buf, 0, n);
                v = new JSONObject(b.toString("UTF-8"));
            } finally { c.disconnect(); }
            int vc = v.getInt("code");
            latest = v.getString("version"); note = v.optString("note");
            prefs.edit().putLong("at", System.currentTimeMillis()).apply();
            if (vc <= me.versionCode) { code = 0; apk.delete(); say("최신 버전입니다"); return; }
            if (!manual && prefs.getInt("failCode", 0) == vc && System.currentTimeMillis() - prefs.getLong("failAt", 0) < RETRY) { code = 0; say(latest + " 자동 설치가 안 됐습니다 — [지금 업데이트] 를 눌러 주세요"); return; }
            if (code == vc && apk.exists()) return;               // already downloaded and checked
            code = 0;
            say(latest + " 받는 중");
            download(base() + v.optString("file", "tossfront-calendar.apk") + "?v=" + vc, apk, v.getString("sha256"));
            verify(apk, vc);
            code = vc;
            say(latest + " 받음 — 일정판을 안 쓸 때 설치합니다");
        } catch (Exception e) { code = 0; apk.delete(); say("업데이트 확인 실패: " + reason(e)); }
    }

    private static void download(String url, File to, String sha) throws Exception {
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        HttpURLConnection c = open(url);
        try (InputStream in = c.getInputStream(); OutputStream out = new FileOutputStream(to)) {
            byte[] buf = new byte[65536]; int n; long all = 0;
            while ((n = in.read(buf)) > 0) { all += n; if (all > MAX) throw new IOException("파일이 너무 큽니다"); md.update(buf, 0, n); out.write(buf, 0, n); }
        } finally { c.disconnect(); }
        StringBuilder x = new StringBuilder();
        for (byte b : md.digest()) x.append(String.format(Locale.ROOT, "%02x", b));
        if (!x.toString().equalsIgnoreCase(sha)) throw new IOException("받은 파일이 원본과 다릅니다");
    }

    /** Same app, the announced version, and signed with the key this app is signed with. */
    @SuppressWarnings("deprecation")
    private void verify(File apk, int vc) throws Exception {
        PackageManager pm = ctx.getPackageManager();
        int f = Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
        PackageInfo n = pm.getPackageArchiveInfo(apk.getPath(), f), me = pm.getPackageInfo(ctx.getPackageName(), f);
        if (n == null || !ctx.getPackageName().equals(n.packageName) || n.versionCode != vc) throw new IOException("받은 파일이 이 앱이 아닙니다");
        Set<Signature> a = signers(n);
        if (a.isEmpty() || !a.equals(signers(me))) throw new IOException("서명이 다릅니다");
    }

    @SuppressWarnings("deprecation")
    private static Set<Signature> signers(PackageInfo p) {
        Signature[] s = Build.VERSION.SDK_INT >= 28 ? (p.signingInfo == null ? null : p.signingInfo.getApkContentsSigners()) : p.signatures;
        return s == null ? new HashSet<>() : new HashSet<>(Arrays.asList(s));
    }

    private void install() {
        File apk = new File(ctx.getCacheDir(), "update.apk");
        PackageInstaller pi = ctx.getPackageManager().getPackageInstaller();
        int id = -1;
        try {
            for (PackageInstaller.SessionInfo old : pi.getMySessions()) try { pi.abandonSession(old.getSessionId()); } catch (RuntimeException ignored) { }
            PackageInstaller.SessionParams p = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
            p.setAppPackageName(ctx.getPackageName()); p.setSize(apk.length());
            if (Build.VERSION.SDK_INT >= 31) p.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED);
            id = pi.createSession(p);
            try (PackageInstaller.Session s = pi.openSession(id)) {
                try (InputStream in = new FileInputStream(apk); OutputStream out = s.openWrite("app", 0, apk.length())) {
                    byte[] buf = new byte[65536]; int n; while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
                    s.fsync(out);
                }
                Intent i = new Intent(ctx, Result.class).setPackage(ctx.getPackageName());
                PendingIntent r = PendingIntent.getBroadcast(ctx, id, i, PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0));
                say(latest + " 설치 중");
                // if the install fails without an answer, do not try again in a loop
                prefs.edit().putInt("failCode", code).putLong("failAt", System.currentTimeMillis()).commit();
                s.commit(r.getIntentSender());
            }
        } catch (Exception e) {
            if (id >= 0) try { pi.abandonSession(id); } catch (RuntimeException ignored) { }
            say("설치 실패: " + reason(e));
        }
        code = 0;
    }

    /** The answer of Android's installer. (On success this process is replaced and BootReceiver starts the board.) */
    public static final class Result extends BroadcastReceiver {
        @Override public void onReceive(Context c, Intent i) {
            int s = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
            if (s == PackageInstaller.STATUS_SUCCESS) return;
            Updater u = get(c, null);
            if (s == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                Intent ask = i.getParcelableExtra(Intent.EXTRA_INTENT);
                boolean m = u.manual; u.manual = false;
                u.say(m ? "안드로이드 창에서 [업데이트] 를 눌러 주세요" : u.latest + " 은 직접 눌러야 설치됩니다 — [지금 업데이트]");
                if (m && ask != null && u.listener != null) u.listener.confirm(ask);
                return;
            }
            u.manual = false;
            u.say("설치 실패 (" + s + "): " + i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE));
        }
    }

    private static String reason(Throwable e) { return e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage(); }
}
