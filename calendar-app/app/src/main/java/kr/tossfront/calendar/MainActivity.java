package kr.tossfront.calendar;

import android.app.Activity;
import android.app.role.RoleManager;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.util.Log;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.content.pm.ApplicationInfo;
import android.webkit.ConsoleMessage;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.media.AudioManager;
import android.media.ToneGenerator;
import android.nfc.NfcAdapter;
import android.nfc.Tag;
import java.util.List;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;

/**
 * 토스 프론트 일정판 — 앱에 넣은 calendar/ 화면을 전체 화면 WebView 로 띄운다.
 *  · 화면은 https://appassets.androidplatform.net/assets/calendar/ 주소로 연다 (https 라 Firebase 받기·localStorage 가 웹과 같다)
 *  · 앱이 떠 있는 동안 화면이 꺼지지 않는다 (FLAG_KEEP_SCREEN_ON)
 *  · 홈 앱으로 지정할 수 있다 → 전원을 켜면 바로 뜬다. 뒤로 가기로는 나가지 않는다.
 *  · 화면 쪽(app.js)에서 TFApp.setBrightness 로 밤 밝기를 낮춘다
 */
public class MainActivity extends Activity {
    private static final String TAG = "TFCal";
    private static final String HOST = "appassets.androidplatform.net";
    private static final String START = "https://" + HOST + "/assets/calendar/index.html";
    private WebView web;
    private LanServer lan;

    // ── 카드 잠금 ── 화면(app.js)이 cardWait(true) 하면 그동안만 카드를 읽어 TFCal.onCard('<카드 번호 16진수>') 로 넘긴다
    private NfcAdapter nfc;
    private volatile boolean cardWanted;
    private boolean lockedState;

    // ── 받침 카드 리더 (Sunmi 보안 칩, /dev/ttyS3) ── 카드를 기다리는 동안 계속 대기하다가 사원증을 대면 번호를 넘긴다
    static final String SP_PATH = "/dev/ttyS3";
    private SpReader sp;
    private volatile boolean probing;

    private void spMode() {
        boolean want = cardWanted && !probing && !isFinishing() && SpReader.available(SP_PATH);
        if (want) {
            if (sp != null && sp.isRunning()) return;
            sp = new SpReader(SP_PATH, new SpReader.Callback() {
                @Override public void card(String hex) { deliverCard(hex); }
                @Override public void trace(String line) {
                    runOnUiThread(() -> { if (web != null) web.evaluateJavascript("window.TFCal && TFCal.onCardTrace && TFCal.onCardTrace(" + JSONObject.quote(line) + ")", null); });
                }
                @Override public void noId(String detail) {
                    runOnUiThread(() -> { if (web != null) web.evaluateJavascript("window.TFCal && TFCal.onCardNoId && TFCal.onCardNoId(" + JSONObject.quote(detail) + ")", null); });
                }
            });
            sp.start();
        } else if (sp != null) {
            sp.stop();
            sp = null;
        }
    }

    private void deliverCard(String hex) {
        try { new ToneGenerator(AudioManager.STREAM_NOTIFICATION, 70).startTone(ToneGenerator.TONE_PROP_BEEP, 120); } catch (Exception ignored) { }
        final String h = hex.replaceAll("[^0-9a-fA-F]", "").toLowerCase(java.util.Locale.ROOT);
        runOnUiThread(() -> { if (web != null) web.evaluateJavascript("window.TFCal && TFCal.onCard && TFCal.onCard('" + h + "')", null); });
    }

    private void readerMode() {
        spMode();
        if (nfc == null) return;
        try {
            if (cardWanted && nfc.isEnabled()) {
                nfc.enableReaderMode(this, this::onTag, NfcAdapter.FLAG_READER_NFC_A | NfcAdapter.FLAG_READER_NFC_B | NfcAdapter.FLAG_READER_NFC_F
                        | NfcAdapter.FLAG_READER_NFC_V | NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK | NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS, null);
            } else {
                nfc.disableReaderMode(this);
            }
        } catch (Exception e) { Log.w(TAG, "카드 읽기 모드를 바꾸지 못했습니다", e); }
    }

    private void onTag(Tag tag) {
        byte[] id = tag.getId();
        if (id == null || id.length == 0) return;
        StringBuilder hex = new StringBuilder();
        for (byte b : id) hex.append(String.format(java.util.Locale.ROOT, "%02x", b));
        deliverCard(hex.toString());
    }

    private boolean isOwner() {
        DevicePolicyManager dpm = getSystemService(DevicePolicyManager.class);
        return dpm != null && dpm.isDeviceOwnerApp(getPackageName());
    }

    /** 완전 잠금(기기 관리자로 등록된 경우만): 잠기면 앱을 못 빠져나가게, 풀리면 놓아준다 */
    private void applyLockTask() {
        if (!isOwner()) return;
        try {
            DevicePolicyManager dpm = getSystemService(DevicePolicyManager.class);
            dpm.setLockTaskPackages(new ComponentName(this, AdminReceiver.class), new String[]{getPackageName()});
            if (lockedState && !BtKeyboard.asking()) startLockTask(); else stopLockTask();      // Android's "pair?" window cannot open inside a locked task
        } catch (Exception e) { Log.w(TAG, "완전 잠금을 바꾸지 못했습니다", e); }
    }

    /** PC 직접 연결 코드(6자리) — 처음 한 번 만들어 둔다 */
    private String lanCode() {
        android.content.SharedPreferences p = getSharedPreferences("tfcal", MODE_PRIVATE);
        String c = p.getString("lan_code", "");
        if (c.length() != 6) {
            c = String.format(java.util.Locale.ROOT, "%06d", new java.security.SecureRandom().nextInt(1_000_000));
            p.edit().putString("lan_code", c).apply();
        }
        return c;
    }

    private void startLan() {
        if (lan != null) return;
        String ver = "?";
        try { ver = getPackageManager().getPackageInfo(getPackageName(), 0).versionName; } catch (Exception ignored) { }
        lan = new LanServer(getFilesDir(), lanCode(), ver, Build.MODEL, name -> runOnUiThread(() -> {
            if (web != null) web.evaluateJavascript("window.TFCal && TFCal.lanPush && TFCal.lanPush('" + name + "')", null);
        }));
        try { lan.start(); } catch (Exception e) { Log.w(TAG, "PC 직접 연결 받기를 열지 못했습니다", e); lan = null; }
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        if (Build.VERSION.SDK_INT >= 27) { setShowWhenLocked(true); setTurnScreenOn(true); }
        else getWindow().addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON);
        startLan();
        nfc = NfcAdapter.getDefaultAdapter(this);
        buildWeb();
        updater = Updater.get(this, new Updater.Listener() {
            @Override public void changed(String json) { runOnUiThread(() -> { if (web != null) web.evaluateJavascript("window.TFCal && TFCal.onUpdate && TFCal.onUpdate(" + JSONObject.quote(json) + ")", null); }); }
            @Override public void confirm(Intent i) { runOnUiThread(() -> start(i)); }
        });
        if (BtKeyboard.used(this) && kbd().permitted()) kbd().register();      // the PC used before can come back without opening the pad
        if (state != null) web.restoreState(state); else web.loadUrl(START);
    }

    private void buildWeb() {
        if ((getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) WebView.setWebContentsDebuggingEnabled(true);
        web = new WebView(this);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setTextZoom(100);                                  // 기기 글자 크기 설정에 화면이 흐트러지지 않게
        s.setSupportZoom(false); s.setBuiltInZoomControls(false); s.setDisplayZoomControls(false);   // 확대 없음
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setCacheMode(WebSettings.LOAD_NO_CACHE);           // 앱 파일은 앱 안에서, 일정은 늘 새로
        web.setBackgroundColor(0xFFF2F4F6);
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        web.addJavascriptInterface(new Bridge(), "TFApp");
        web.setWebChromeClient(new WebChromeClient() {      // 화면 쪽 오류를 logcat 에 남긴다 (adb logcat -s TFCal)
            @Override
            public boolean onConsoleMessage(ConsoleMessage m) {
                Log.i(TAG, "console " + m.messageLevel() + " " + m.message() + " @" + m.sourceId() + ":" + m.lineNumber());
                String t = m.message();
                if (t != null && (t.startsWith("TFCAL_READY") || t.startsWith("TFCAL_KBD") || t.startsWith("TFCAL_ZOOM") || m.messageLevel() == ConsoleMessage.MessageLevel.ERROR)) {
                    // 시험이 기록 버퍼(에뮬레이터 소음으로 넘침)에 기대지 않고 확인할 수 있게 앱 안 파일에도 남긴다
                    try (java.io.FileWriter w = new java.io.FileWriter(new java.io.File(getFilesDir(), "tfcal_marks.txt"), true)) { w.write(t + "\n"); } catch (Exception ignored) { }
                }
                return true;
            }
        });
        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest req) {
                Uri u = req.getUrl();
                if (!HOST.equals(u.getHost())) return null;
                String path = u.getPath() == null ? "" : u.getPath();
                if (!path.startsWith("/assets/")) return notFound();
                String asset = path.substring("/assets/".length());
                try {
                    InputStream in = getAssets().open(asset);
                    String mime = mime(asset);
                    WebResourceResponse r = new WebResourceResponse(mime, mime.startsWith("text/") || mime.contains("javascript") || mime.contains("json") ? "utf-8" : null, in);
                    Map<String, String> h = new HashMap<>();
                    h.put("Cache-Control", "no-store");
                    h.put("Access-Control-Allow-Origin", "*");
                    r.setResponseHeaders(h);
                    return r;
                } catch (IOException e) {
                    return notFound();
                }
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest req) {
                return !HOST.equals(req.getUrl().getHost());     // 다른 곳으로는 이동하지 않는다 (키오스크)
            }

            @Override
            public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                Log.w(TAG, "WebView 렌더러가 죽어 다시 만듭니다");  // 오래 켜 둔 화면이 멈추지 않게
                ((android.view.ViewGroup) view.getParent()).removeView(view);
                view.destroy();
                buildWeb();
                web.loadUrl(START);
                return true;
            }
        });
        setContentView(web);
        hideBars();
        // ◀ ● ■ 버튼 줄이 (가장자리 밀기 · 창 · 키보드로) 나오면 다시 숨긴다 — 잠겨 있으면 0.3초, 풀려 있으면 3초 뒤
    }

    // ── ◀ ● ■ 버튼 줄 ── 잠겼거나 전용 화면(잠금 꺼짐)이면 0.25초마다 보고 나와 있으면 바로 숨긴다. 풀려 있으면 그대로
    private final android.os.Handler ui = new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable barWatch = new Runnable() {
        @Override public void run() {
            if ((lockedState || kiosk) && !BtKeyboard.pairing() && barsShowing()) hideBars();        // 잠김 · 전용 화면: 0.25초 간격으로 보므로 0.3초 안에 숨김. 풀려 있으면 그대로 둔다
            ui.postDelayed(this, 250);
        }
    };

    private boolean barsShowing() {
        if (Build.VERSION.SDK_INT < 30) return false;
        WindowInsets w = getWindow().getDecorView().getRootWindowInsets();
        return w != null && (w.isVisible(WindowInsets.Type.navigationBars()) || w.isVisible(WindowInsets.Type.statusBars()));
    }

    private static WebResourceResponse notFound() {
        WebResourceResponse r = new WebResourceResponse("text/plain", "utf-8", new ByteArrayInputStream(new byte[0]));
        r.setStatusCodeAndReasonPhrase(404, "Not Found");
        return r;
    }

    private static String mime(String p) {
        String l = p.toLowerCase();
        if (l.endsWith(".html")) return "text/html";
        if (l.endsWith(".css")) return "text/css";
        if (l.endsWith(".js")) return "application/javascript";
        if (l.endsWith(".json") || l.endsWith(".webmanifest")) return "application/json";
        if (l.endsWith(".png")) return "image/png";
        if (l.endsWith(".svg")) return "image/svg+xml";
        if (l.endsWith(".woff2")) return "font/woff2";
        return "application/octet-stream";
    }

    @SuppressWarnings("deprecation")
    private void hideBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController c = getWindow().getInsetsController();
            if (c != null) {
                c.hide(WindowInsets.Type.statusBars() | WindowInsets.Type.navigationBars());
                // 'transient' bars never tell the app they are showing, so they could not be hidden fast.
                // With the default behaviour a swipe really shows them (insets change) and we hide them again ourselves.
                c.setSystemBarsBehavior(Build.VERSION.SDK_INT >= 31 ? WindowInsetsController.BEHAVIOR_DEFAULT
                        : WindowInsetsController.BEHAVIOR_SHOW_BARS_BY_SWIPE);
            }
        } else {
            getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
        }
    }

    @Override public void onWindowFocusChanged(boolean f) { super.onWindowFocusChanged(f); if (f) hideBars(); else if (!topResumed) covered("lost focus"); }
    // ── 잠금 화면 ── 홈 앱이 아니다. 풀면 스스로 물러나고(dismiss), 화면이 꺼졌다 켜지거나 풀림 시간이 끝나면 LockService 가 다시 앞으로 띄운다
    private boolean dismissing;

    private Updater updater;
    @Override public boolean dispatchTouchEvent(android.view.MotionEvent e) { Updater.lastTouch = android.os.SystemClock.elapsedRealtime(); return super.dispatchTouchEvent(e); }

    private void openNotifications() {
        try { Object sb = getSystemService("statusbar"); sb.getClass().getMethod("expandNotificationsPanel").invoke(sb); Log.i(TAG, "kbd: notifications opened"); }
        catch (Throwable t) { Log.w(TAG, "kbd: could not open the notifications", t); }
    }

    private BtKeyboard kbd;
    private BtKeyboard kbd() {
        if (kbd == null) kbd = BtKeyboard.get(this, new BtKeyboard.Listener() {
            @Override public void state(String json) {
                runOnUiThread(() -> { if (web != null) web.evaluateJavascript("window.TFCal && TFCal.onKbd && TFCal.onKbd(" + JSONObject.quote(json) + ")", null); });
            }
            @Override public boolean focused() { return hasWindowFocus(); }
            @Override public void pairingDone() { runOnUiThread(() -> { applyLockTask(); if (!resumed || !topResumed) covered("pairing done"); }); }
            @Override public void pairingAsked() {
                runOnUiThread(() -> {
                    applyLockTask();
                    // Android asks in a notification unless its Bluetooth settings are in front: pull the notifications down so it is seen
                    ui.postDelayed(() -> { if (BtKeyboard.asking() && hasWindowFocus()) openNotifications(); }, 1200);
                });
            }
        });
        return kbd;
    }

    @Override public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
        super.onRequestPermissionsResult(code, perms, res);
        if (code == 7) kbd().register();
    }
    /** Lock is off: the board is a dedicated always-on screen — leaving with ◀ ● ■ brings it straight back. */
    private volatile boolean kiosk;

    @Override protected void onStart() { super.onStart(); LockService.visible = true; LockService.setFront(this, true); LockService.cancel(this); dismissing = false; }

    // 최근 앱(■) 화면에서는 일정판이 멈추지(onStop) 않고 미리보기로 남는다 → 가려지기만 해도 0.3초 뒤 아직 앞이 아니면 다시 앞으로
    private boolean resumed, topResumed = true;
    private int bringTries;
    private final Runnable bringBack = new Runnable() {
        @Override public void run() {
            if ((resumed && topResumed) || !(lockedState || kiosk) || dismissing || BtKeyboard.pairing() || isFinishing()) { bringTries = 0; return; }
            Log.i(TAG, "bringBack try=" + bringTries + " resumed=" + resumed + " top=" + topResumed);
            try { startActivity(new Intent(MainActivity.this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)); }
            catch (Exception e) { Log.w(TAG, "bringBack failed", e); LockService.showSoon(MainActivity.this); }
            if (++bringTries < 8) ui.postDelayed(this, 500);   // 최근 앱 화면 등에서 한 번에 안 되면 몇 번 더
            else bringTries = 0;
        }
    };

    private void covered(String why) {
        if (!(lockedState || kiosk) || dismissing || BtKeyboard.pairing()) return;
        Log.i(TAG, "covered: " + why);
        ui.removeCallbacks(bringBack); bringTries = 0; ui.postDelayed(bringBack, 300);
    }

    @Override public void onTopResumedActivityChanged(boolean isTop) {
        super.onTopResumedActivityChanged(isTop);
        topResumed = isTop;
        if (isTop) ui.removeCallbacks(bringBack); else covered("lost top");
    }

    @Override protected void onStop() {
        LockService.visible = false;
        // 잠긴 채로, 또는 전용 화면(잠금 꺼짐)에서 ◀ ● ■ 로 빠져나가면 바로 다시 앞으로. 일정판이 직접 연 설정 · 런처는 예외(dismissing)
        boolean stay = (lockedState || kiosk) && !dismissing && !isFinishing();
        LockService.setFront(this, stay);
        if (stay && !BtKeyboard.pairing()) LockService.showSoon(this);
        super.onStop();
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (intent != null && intent.getBooleanExtra(LockService.EXTRA_RELOCK, false) && web != null)
            web.evaluateJavascript("window.TFCal && TFCal.relock && TFCal.relock()", null);
    }

    @Override protected void onResume() {
        super.onResume(); web.onResume(); web.resumeTimers(); hideBars(); readerMode(); applyLockTask();
        ui.removeCallbacks(barWatch); ui.post(barWatch);
        resumed = true; topResumed = true; ui.removeCallbacks(bringBack); bringTries = 0;
        dismissing = false;          // 일정판이 직접 연 화면 · 권한 창이 끝나고 다시 앞에 왔다 (권한 창은 onStop 없이 가리기만 한다)
        web.evaluateJavascript("window.TFCal && TFCal.resumed && TFCal.resumed()", null);
        if (kbd != null && kbd.permitted()) kbd.register();   // 블루투스 설정에 다녀온 뒤: 풀렸으면 다시 등록하고 PC 에 연결
    }
    @Override protected void onPause() { resumed = false; ui.removeCallbacks(barWatch); covered("pause"); if (sp != null) { sp.stop(); sp = null; } if (nfc != null) try { nfc.disableReaderMode(this); } catch (Exception ignored) { } web.onPause(); super.onPause(); }
    @Override protected void onSaveInstanceState(Bundle out) { super.onSaveInstanceState(out); web.saveState(out); }
    @Override protected void onDestroy() { if (lan != null) lan.stop(); if (web != null) web.destroy(); super.onDestroy(); }

    /** 뒤로 가기: 열린 창을 닫거나 오늘로 돌아갈 뿐, 앱을 나가지는 않는다 */
    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        web.evaluateJavascript("window.TFCal && TFCal.back && TFCal.back()", null);
    }

    private boolean isDefaultHome() {
        Intent i = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
        ResolveInfo r = getPackageManager().resolveActivity(i, 0);
        return r != null && r.activityInfo != null && getPackageName().equals(r.activityInfo.packageName);
    }

    private void start(Intent i) {
        dismissing = true;                                   // 일정판이 직접 연 화면: 다시 끌어오지 않는다
        try { startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); }
        catch (ActivityNotFoundException | SecurityException e) {
            try { startActivity(new Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); } catch (Exception ignored) { }
        }
    }

    /** 화면(app.js)에서 부르는 것 — window.TFApp */
    private class Bridge {
        @JavascriptInterface
        public String info() {
            JSONObject o = new JSONObject();
            try {
                PackageInfo p = getPackageManager().getPackageInfo(getPackageName(), 0);
                o.put("version", p.versionName);
                o.put("isHome", isDefaultHome());
                o.put("overlay", Settings.canDrawOverlays(MainActivity.this));
                o.put("android", Build.VERSION.RELEASE);
            } catch (Exception ignored) { }
            return o.toString();
        }

        /** 0~1, 음수면 기기 설정 밝기로 */
        @JavascriptInterface
        public void setBrightness(final float v) {
            runOnUiThread(() -> {
                WindowManager.LayoutParams lp = getWindow().getAttributes();
                lp.screenBrightness = v < 0 ? WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE : Math.max(0.01f, Math.min(1f, v));
                getWindow().setAttributes(lp);
            });
        }

        /** PC 직접 연결로 받은 것 (calendar | memo) — 없으면 null */
        @JavascriptInterface
        public String lanGet(String name) { return lan == null ? null : lan.read(name); }

        @JavascriptInterface
        public String lanInfo() {
            JSONObject o = new JSONObject();
            try {
                o.put("on", lan != null);
                o.put("code", lanCode());
                o.put("port", LanServer.HTTP_PORT);
                o.put("lastAt", lan == null ? 0 : lan.lastAt());
                o.put("lastFrom", lan == null ? "" : lan.lastFrom());
                o.put("addresses", new JSONArray(LanServer.addresses()));
            } catch (Exception ignored) { }
            return o.toString();
        }

        @JavascriptInterface
        public void openHomeSettings() {
            runOnUiThread(() -> {
                if (Build.VERSION.SDK_INT >= 29) {
                    RoleManager rm = getSystemService(RoleManager.class);
                    if (rm != null && rm.isRoleAvailable(RoleManager.ROLE_HOME) && !rm.isRoleHeld(RoleManager.ROLE_HOME)) {
                        try { dismissing = true; startActivityForResult(rm.createRequestRoleIntent(RoleManager.ROLE_HOME), 1); return; } catch (Exception ignored) { }
                    }
                }
                start(new Intent(Settings.ACTION_HOME_SETTINGS));
            });
        }

        @JavascriptInterface
        public void openOverlaySettings() {
            runOnUiThread(() -> start(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:" + getPackageName()))));
        }

        /** NFC: none(없음) · off(꺼짐) · on */
        @JavascriptInterface
        public String nfcState() { return nfc == null ? "none" : nfc.isEnabled() ? "on" : "off"; }

        @JavascriptInterface
        public void cardWait(final boolean on) { cardWanted = on; runOnUiThread(MainActivity.this::readerMode); }

        /** Stand card reader (Sunmi SP over UART) probe; result goes to TFCal.onSpProbe(text). */
        @JavascriptInterface
        public void spProbe() {
            probing = true;
            runOnUiThread(() -> { if (sp != null) { sp.stop(); sp = null; } });   // the probe needs the port alone
            new Thread(() -> {
                try { Thread.sleep(700); } catch (InterruptedException ignored) { }
                final String r = SpProbe.run();
                probing = false;
                runOnUiThread(() -> {
                    if (web != null) web.evaluateJavascript("window.TFCal && TFCal.onSpProbe && TFCal.onSpProbe(" + JSONObject.quote(r) + ")", null);
                    readerMode();
                });
            }, "sp-probe").start();
        }

        /** Lock off → dedicated always-on board (leaving brings it back). */
        @JavascriptInterface
        public void setKiosk(final boolean on) { kiosk = on; }

        /** Lock screen on/off (lock enabled with a PIN). On: keep LockService running so the board comes back on screen-on. */
        @JavascriptInterface
        public void lockScreen(final boolean on) {
            runOnUiThread(() -> {
                if (on) LockService.start(MainActivity.this);
                else stopService(new Intent(MainActivity.this, LockService.class));
            });
        }

        /** The board's sleep hours: LockService brings the board back (locked) when the sleep hour starts. from == to: off. */
        @JavascriptInterface
        public void setSleepHours(final int from, final int to) { LockService.sleepAt(MainActivity.this, from, to); }

        /** Unlocked: step aside like a lock screen (what was behind it shows), and come back locked after `minutes`. */
        @JavascriptInterface
        public void dismiss(final int minutes) {
            runOnUiThread(() -> {
                dismissing = true;
                try { stopLockTask(); } catch (Exception ignored) { }
                if (minutes > 0) LockService.later(MainActivity.this, minutes * 60_000L);   // 0 = 시간 제한 없음 (화면이 꺼지거나 절전 시각에 다시 뜬다)
                moveTaskToBack(true);
            });
        }

        // ── 자동 업데이트 ──
        @JavascriptInterface
        public String updateState() { return updater.state(); }
        @JavascriptInterface
        public void updateNow() { updater.now(); }
        @JavascriptInterface
        public void allowUpdates() {
            runOnUiThread(() -> start(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + getPackageName()))));
        }

        // ── 블루투스 키보드 (PC 용) ──
        @JavascriptInterface
        public String kbdState() { return kbd().state(); }

        /** The page found itself zoomed in: back to 100 %. */
        @JavascriptInterface
        public void resetZoom() { runOnUiThread(() -> { if (web != null) for (int i = 0; i < 12 && web.zoomOut(); i++) { } }); }

        /** Asks for the Bluetooth permissions if needed, then registers the keyboard. */
        @JavascriptInterface
        public void kbdStart() {
            runOnUiThread(() -> {
                if (Build.VERSION.SDK_INT >= 31) {
                    String[] need = {android.Manifest.permission.BLUETOOTH_CONNECT, android.Manifest.permission.BLUETOOTH_ADVERTISE};
                    for (String n : need) {
                        if (checkSelfPermission(n) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            dismissing = true;                      // 권한 창이 떠도 다시 끌어오지 않게
                            Log.i(TAG, "kbd: asking Bluetooth permission (" + n + ")");
                            requestPermissions(need, 7);
                            return;
                        }
                    }
                }
                Log.i(TAG, "kbd: register");
                kbd().register();
            });
        }

        /** Lets the PC find this device for 2 minutes (pairing). */
        @JavascriptInterface
        public void kbdDiscoverable() {
            runOnUiThread(() -> {
                kbd().pairingWindow(125000);
                if (kbd().isBle()) { kbd().register(); kbd().awaitPc(); return; }     // BLE: advertising is enough, no "visible to others" question
                start(new Intent(android.bluetooth.BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
                        .putExtra(android.bluetooth.BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120));
            });
        }

        @JavascriptInterface
        public void kbdConnect(final String address) { runOnUiThread(() -> kbd().connect(address)); }

        /** Sends a key sequence (JSON array of steps). Returns "" or why it was not sent. */
        @JavascriptInterface
        public String kbdSend(final String json) {
            try { return kbd().send(BtKeyboard.list(new JSONArray(json))); } catch (Exception e) { return "버튼 설정을 읽지 못했습니다"; }
        }

        @JavascriptInterface
        public void openBluetoothSettings() { runOnUiThread(() -> start(new Intent(Settings.ACTION_BLUETOOTH_SETTINGS))); }

        /** Developer options: that is where Android makes a bug report. */
        @JavascriptInterface
        public void openDeveloperSettings() { runOnUiThread(() -> start(new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))); }

        /** Stand card reader: "ok" when this app can use it, "none" otherwise. */
        @JavascriptInterface
        public String spState() { return SpReader.available(SP_PATH) ? "ok" : "none"; }

        @JavascriptInterface
        public void openNfcSettings() { runOnUiThread(() -> start(new Intent(Settings.ACTION_NFC_SETTINGS))); }

        @JavascriptInterface
        public int cameraCount() {
            try { return ((android.hardware.camera2.CameraManager) getSystemService(CAMERA_SERVICE)).getCameraIdList().length; } catch (Exception e) { return -1; }
        }

        @JavascriptInterface
        public boolean isDeviceOwner() { return isOwner(); }

        @JavascriptInterface
        public void setLocked(final boolean locked) { lockedState = locked; runOnUiThread(MainActivity.this::applyLockTask); }

        /** 완전 잠금 해제: 기기 관리자에서 빠진다 (되돌리려면 PC 에서 adb 명령을 다시) */
        @JavascriptInterface
        public void clearDeviceOwner() {
            runOnUiThread(() -> {
                try {
                    lockedState = false; try { stopLockTask(); } catch (Exception ignored) { }
                    DevicePolicyManager dpm = getSystemService(DevicePolicyManager.class);
                    if (dpm != null && isOwner()) dpm.clearDeviceOwnerApp(getPackageName());
                } catch (Exception e) { Log.w(TAG, "기기 관리자 해제 실패", e); }
            });
        }

        /** 다른 앱 열기: 이 앱 말고 다른 홈(기본 런처)을 띄운다. 없으면 안드로이드 설정 */
        @JavascriptInterface
        public void openLauncher() {
            runOnUiThread(() -> {
                dismissing = true;
                try { stopLockTask(); } catch (Exception ignored) { }
                Intent home = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
                List<ResolveInfo> list = getPackageManager().queryIntentActivities(home, 0);
                for (ResolveInfo r : list) {
                    if (r.activityInfo == null || getPackageName().equals(r.activityInfo.packageName)) continue;
                    start(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                            .setComponent(new ComponentName(r.activityInfo.packageName, r.activityInfo.name)));
                    return;
                }
                start(new Intent(Settings.ACTION_SETTINGS));
            });
        }

        @JavascriptInterface
        public void openSettings() {
            runOnUiThread(() -> start(new Intent(Settings.ACTION_SETTINGS)));
        }
    }
}
