package kr.tossfront.calendar;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.util.Log;
import android.util.TypedValue;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Opened from Android's share sheet with a bug report: shows on one screen why the Bluetooth process died.
 * The report is read on the device only; nothing of it is stored or sent anywhere.
 */
public class ReportActivity extends Activity {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        TextView t = new TextView(this);
        int p = (int) (16 * getResources().getDisplayMetrics().density);
        t.setPadding(p, p * 2, p, p); t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f); t.setTextColor(Color.BLACK); t.setTextIsSelectable(true);
        t.setText("버그 신고를 읽는 중입니다… (1분쯤 걸릴 수 있습니다)");
        ScrollView s = new ScrollView(this); s.setBackgroundColor(Color.WHITE); s.setFitsSystemWindows(true); s.addView(t); setContentView(s);
        List<Uri> files = shared(getIntent());
        new Thread(() -> {
            String out = null, err = "";
            for (Uri u : files) {
                try (InputStream in = open(u)) { String r = BugReport.read(in); if (r != null) { out = r; break; } }
                catch (Exception e) { err = e.toString(); Log.w("TFCal", "report " + u, e); }
            }
            String text = out != null ? "이 화면을 사진으로 찍어 보내 주세요\n\n" + out : "이 파일에서 버그 신고를 읽지 못했습니다. " + err;
            if ((getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0)        // for the emulator test
                try (FileOutputStream f = new FileOutputStream(new File(getFilesDir(), "report.txt"))) { f.write(text.getBytes(StandardCharsets.UTF_8)); } catch (Exception ignored) { }
            runOnUiThread(() -> t.setText(text));
        }).start();
    }

    private InputStream open(Uri u) throws Exception {
        if ("content".equals(u.getScheme())) return getContentResolver().openInputStream(u);
        if ((getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) return new FileInputStream(new File(getFilesDir(), "bugreport.zip"));
        throw new IllegalArgumentException("지원하지 않는 주소");
    }

    @SuppressWarnings("deprecation")
    private static List<Uri> shared(Intent i) {
        List<Uri> out = new ArrayList<>();
        if (Intent.ACTION_SEND_MULTIPLE.equals(i.getAction())) { List<Uri> l = i.getParcelableArrayListExtra(Intent.EXTRA_STREAM); if (l != null) out.addAll(l); }
        else if (i.getParcelableExtra(Intent.EXTRA_STREAM) instanceof Uri) out.add(i.getParcelableExtra(Intent.EXTRA_STREAM));
        if (out.isEmpty() && i.getData() != null) out.add(i.getData());
        return out;
    }
}
