package kr.tossfront.calendar;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.provider.Settings;
import android.util.Log;

/**
 * 전원을 켠 뒤 · 앱을 업데이트한 뒤 화면을 다시 띄운다.
 * Android 10 부터는 뒤에서 화면을 띄우는 것이 막혀 있어서 '다른 앱 위에 표시' 가 허용됐을 때만 된다.
 * 잠금 화면 서비스(LockService)도 여기서 시작한다 (부팅 직후는 Android 15 에서도 시작이 허용된다).
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context ctx, Intent intent) {
        String a = intent.getAction();
        if (!Intent.ACTION_BOOT_COMPLETED.equals(a) && !Intent.ACTION_MY_PACKAGE_REPLACED.equals(a)) return;
        if (!Settings.canDrawOverlays(ctx)) { Log.i("TFCal", "다른 앱 위에 표시 권한이 없어 자동으로 띄우지 않습니다"); return; }
        LockService.start(ctx);                              // 화면이 켜질 때마다 일정판을 앞으로 (잠금 화면)
        try {
            ctx.startActivity(new Intent(ctx, MainActivity.class).putExtra(LockService.EXTRA_RELOCK, true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        } catch (Exception e) {
            Log.w("TFCal", "자동 시작이 막혔습니다", e);
        }
    }
}
