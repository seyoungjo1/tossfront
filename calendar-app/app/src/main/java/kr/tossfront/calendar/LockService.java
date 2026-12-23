package kr.tossfront.calendar;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;

/**
 * Makes the calendar behave like a lock screen: it is NOT the home app, but it comes to the front, locked,
 * when the screen turns off/on and when the unlocked time runs out after the user swiped it away.
 * While it is locked, leaving it (home / recents) brings it straight back.
 * Starting an activity from the background needs "display over other apps" (SYSTEM_ALERT_WINDOW).
 */
public class LockService extends Service {
    static final String EXTRA_RELOCK = "relock";
    private static final String ACTION_SHOW = "kr.tossfront.calendar.SHOW";
    private static final String ACTION_LATER = "kr.tossfront.calendar.LATER";
    private static final String ACTION_CANCEL = "kr.tossfront.calendar.CANCEL";
    private static final String CHANNEL = "lock";

    /** Set by MainActivity (onStart/onStop). */
    static volatile boolean visible;

    /** Remembers, across a killed process, whether the board belongs on screen (not when the user left it on purpose). */
    static void setFront(Context c, boolean on) { c.getSharedPreferences("lock", MODE_PRIVATE).edit().putBoolean("front", on).apply(); }
    private static boolean wasFront(Context c) { return c.getSharedPreferences("lock", MODE_PRIVATE).getBoolean("front", false); }

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable back = () -> show(true);
    private BroadcastReceiver screen;

    // ── called from the activity / boot receiver ──

    /** The running service (same process), so later calls need no new start while the app is in the background. */
    private static volatile LockService inst;

    /** Only from the foreground (activity) or boot: Android 15 refuses to start it from the background. */
    static void start(Context c) { if (inst == null) send(c, null, 0); }

    /** Bring the calendar back, locked, after ms (the user swiped it away). */
    static void later(Context c, long ms) { call(c, ACTION_LATER, ms); }

    static void cancel(Context c) { call(c, ACTION_CANCEL, 0); }

    /** At the start of the board's sleep hours, bring it back locked (from == to: off). */
    static void sleepAt(Context c, int from, int to) {
        sleepFrom = from; sleepTo = to;
        final LockService s = inst;
        if (s != null) s.handler.post(s::armSleep);
    }

    private static volatile int sleepFrom = -1, sleepTo = -1;
    private final Runnable sleepStart = () -> { if (!visible) show(true); armSleep(); };

    private void armSleep() {
        handler.removeCallbacks(sleepStart);
        if (sleepFrom < 0 || sleepFrom == sleepTo) return;
        java.util.Calendar n = java.util.Calendar.getInstance(), at = (java.util.Calendar) n.clone();
        at.set(java.util.Calendar.HOUR_OF_DAY, sleepFrom); at.set(java.util.Calendar.MINUTE, 0);
        at.set(java.util.Calendar.SECOND, 5); at.set(java.util.Calendar.MILLISECOND, 0);
        if (!at.after(n)) at.add(java.util.Calendar.DAY_OF_MONTH, 1);
        handler.postDelayed(sleepStart, at.getTimeInMillis() - n.getTimeInMillis());
    }

    /** Bring it back now (it was left while locked). */
    static void showSoon(Context c) { call(c, ACTION_SHOW, 0); }

    private static void call(Context c, String action, long ms) {
        final LockService s = inst;
        if (s != null) s.handler.post(() -> s.handle(action, ms));      // not running = lock screen is off: nothing to do
    }

    private static void send(Context c, String action, long ms) {
        if (!Settings.canDrawOverlays(c)) return;                 // cannot come to the front anyway
        Intent i = new Intent(c, LockService.class).setAction(action).putExtra("ms", ms);
        try {
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i); else c.startService(i);
        } catch (Exception e) {
            Log.w("TFCal", "잠금 화면 서비스를 시작하지 못했습니다", e);
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        inst = this;
        NotificationManager nm = getSystemService(NotificationManager.class);
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(new NotificationChannel(CHANNEL, "잠금 화면", NotificationManager.IMPORTANCE_MIN));
            b = new Notification.Builder(this, CHANNEL);
        } else {
            b = new Notification.Builder(this);
        }
        Notification n = b.setSmallIcon(android.R.drawable.ic_lock_idle_lock).setContentTitle("일정판 잠금 화면")
                .setContentText("화면이 켜지면 일정판이 먼저 뜹니다").setOngoing(true).build();
        if (Build.VERSION.SDK_INT >= 34) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
        else startForeground(1, n);

        screen = new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent i) {
                String a = i.getAction();
                if (Intent.ACTION_SCREEN_OFF.equals(a)) { handler.removeCallbacks(back); show(true); }   // ready, locked, before the screen comes back
                else if (Intent.ACTION_SCREEN_ON.equals(a) && !visible) show(true);
            }
        };
        IntentFilter f = new IntentFilter();
        f.addAction(Intent.ACTION_SCREEN_OFF);
        f.addAction(Intent.ACTION_SCREEN_ON);
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(screen, f, Context.RECEIVER_NOT_EXPORTED);
        else registerReceiver(screen, f);
        armSleep();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null) handle(intent.getAction(), intent.getLongExtra("ms", 300_000));
        else if (wasFront(this)) {
            // Android restarted us after killing the process (e.g. together with Google Play services, whose font provider
            // the WebView uses). The board was on screen then, so put it back
            Log.i("TFCal", "process was killed while the board was on screen: bringing it back");
            handler.postDelayed(() -> { if (!visible) show(true); }, 300);
        }
        return START_STICKY;
    }

    private void handle(String a, long ms) {
        if (ACTION_LATER.equals(a)) {
            handler.removeCallbacks(back);
            handler.postDelayed(back, Math.max(10_000, ms));
        } else if (ACTION_CANCEL.equals(a)) {
            handler.removeCallbacks(back);
        } else if (ACTION_SHOW.equals(a)) {
            handler.removeCallbacks(back);
            handler.postDelayed(() -> { if (!visible) show(false); }, 150);
        }
    }

    private void show(boolean relock) {
        if (!Settings.canDrawOverlays(this)) return;
        try {
            startActivity(new Intent(this, MainActivity.class).putExtra(EXTRA_RELOCK, relock)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT));
        } catch (Exception e) {
            Log.w("TFCal", "일정판을 앞으로 가져오지 못했습니다", e);
        }
    }

    @Override
    public void onDestroy() {
        inst = null;
        handler.removeCallbacks(back);
        handler.removeCallbacks(sleepStart);
        if (screen != null) try { unregisterReceiver(screen); } catch (Exception ignored) { }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }
}
