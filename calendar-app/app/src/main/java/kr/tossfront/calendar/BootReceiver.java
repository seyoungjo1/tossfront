package kr.tossfront.calendar;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.provider.Settings;
import android.util.Log;

/**
 * 전원을 켠 뒤 · 앱을 업데이트한 뒤 화면을 다시 띄운다.
 * Android 10 부터는 뒤에서 화면을 띄우는 것이 막혀 있어서 '다른 앱 위에 표시' 가 허용됐을 때만 된다.
 * 가장 확실한 방법은 이 앱을 홈 앱으로 지정하는 것 (그러면 이 수신기 없이도 켜자마자 뜬다).
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context ctx, Intent intent) {
        String a = intent.getAction();
        if (!Intent.ACTION_BOOT_COMPLETED.equals(a) && !Intent.ACTION_MY_PACKAGE_REPLACED.equals(a)) return;
        if (!Settings.canDrawOverlays(ctx)) { Log.i("TFCal", "다른 앱 위에 표시 권한이 없어 자동으로 띄우지 않습니다"); return; }
        try {
            ctx.startActivity(new Intent(ctx, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        } catch (Exception e) {
            Log.w("TFCal", "자동 시작이 막혔습니다", e);
        }
    }
}
