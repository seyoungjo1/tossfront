package kr.tossfront.gsfid;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.database.Cursor;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

/** Shows the Google Services Framework Android ID, to register this device at google.com/android/uncertified. */
public class MainActivity extends Activity {
    private static final String PAGE = "https://www.google.com/android/uncertified/";

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        final String id = gsfId();
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER);
        box.setPadding(64, 64, 64, 64);
        box.setBackgroundColor(Color.WHITE);

        TextView title = text("Play 프로텍트 인증용 GSF ID", 30, true, 0xFF191F28);
        TextView num = text(id.isEmpty() ? "읽지 못했습니다" : id, id.isEmpty() ? 34 : 56, true, 0xFF3182F6);
        num.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        num.setTextIsSelectable(true);
        num.setPadding(0, 40, 0, 40);
        TextView help = text(id.isEmpty()
                ? "이유: " + why + "\n\n구글 계정을 한 번 추가하거나 Play 스토어를 한 번 연 뒤 이 앱을 다시 여세요."
                : "1. 휴대폰이나 PC 브라우저에서 이 기기에 쓴 구글 계정으로 로그인\n"
                + "2. google.com/android/uncertified 에 들어가 위 숫자를 넣고 [등록]\n"
                + "3. 몇 분~몇 시간 뒤 토스 프론트를 다시 켜기\n"
                + "   (그래도 안 되면 설정 → 앱 → Google Play 스토어 · Google Play 서비스 → 저장공간 지우기 → 다시 켜기)",
                20, false, 0xFF4E5968);
        box.addView(title);
        box.addView(num);
        box.addView(help);
        final TextView diag = text(appsState() + "\n구글 등록 서버 연결 확인 중…", 17, false, 0xFF8B95A1);
        diag.setPadding(0, 36, 0, 0);
        diag.setTextIsSelectable(true);
        box.addView(diag);
        new Thread(() -> {
            final String net = netCheck();
            runOnUiThread(() -> diag.setText(appsState() + "\n" + net));
        }).start();

        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER);
        row.setPadding(0, 48, 0, 0);
        Button copy = new Button(this);
        copy.setText("숫자 복사");
        copy.setTextSize(20);
        copy.setEnabled(!id.isEmpty());
        copy.setOnClickListener(v -> {
            ((ClipboardManager) getSystemService(CLIPBOARD_SERVICE)).setPrimaryClip(ClipData.newPlainText("GSF ID", id));
            Toast.makeText(this, "복사했습니다", Toast.LENGTH_SHORT).show();
        });
        Button open = new Button(this);
        open.setText("등록 페이지 열기");
        open.setTextSize(20);
        open.setOnClickListener(v -> {
            try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(PAGE))); }
            catch (Exception e) { Toast.makeText(this, "브라우저를 열지 못했습니다", Toast.LENGTH_SHORT).show(); }
        });
        row.addView(copy);
        row.addView(open);
        box.addView(row);
        android.widget.ScrollView sv = new android.widget.ScrollView(this);
        sv.setFillViewport(true);
        sv.setBackgroundColor(Color.WHITE);
        sv.addView(box);
        setContentView(sv);
    }

    private TextView text(String s, int sp, boolean bold, int color) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        t.setGravity(Gravity.CENTER);
        if (bold) t.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        return t;
    }

    private String why = "";

    private String appsState() {
        StringBuilder b = new StringBuilder("진단\n");
        String[][] apps = {{"com.google.android.gsf", "구글 서비스 프레임워크"}, {"com.google.android.gms", "Google Play 서비스"},
                {"com.android.vending", "Play 스토어"}};
        for (String[] a : apps) {
            try {
                android.content.pm.PackageInfo pi = getPackageManager().getPackageInfo(a[0], 0);
                boolean on = pi.applicationInfo == null || pi.applicationInfo.enabled;
                b.append(a[1]).append(": ").append(on ? "켜짐" : "사용 중지됨").append(" · ").append(pi.versionName).append('\n');
            } catch (Exception e) {
                b.append(a[1]).append(": 없음\n");
            }
        }
        return b.toString().trim();
    }

    /** Can this device reach Google's check-in server, and is the clock right? */
    private String netCheck() {
        StringBuilder b = new StringBuilder();
        String[] hosts = {"https://android.clients.google.com/checkin", "https://www.google.com/generate_204"};
        long skew = Long.MIN_VALUE;
        for (String h : hosts) {
            try {
                java.net.HttpURLConnection c = (java.net.HttpURLConnection) new java.net.URL(h).openConnection();
                c.setConnectTimeout(8000);
                c.setReadTimeout(8000);
                c.setInstanceFollowRedirects(false);
                int code = c.getResponseCode();
                long d = c.getHeaderFieldDate("Date", 0);
                if (d > 0 && skew == Long.MIN_VALUE) skew = (System.currentTimeMillis() - d) / 1000;
                c.disconnect();
                b.append(java.net.URI.create(h).getHost()).append(": 연결됨 (HTTP ").append(code).append(")\n");
            } catch (javax.net.ssl.SSLException e) {
                b.append(java.net.URI.create(h).getHost()).append(": 보안 연결 실패 — 회사망이 가로채거나 기기 시간이 틀림 (").append(e.getMessage()).append(")\n");
            } catch (Exception e) {
                b.append(java.net.URI.create(h).getHost()).append(": 연결 안 됨 — ").append(e.getClass().getSimpleName()).append(" (회사 와이파이 차단 가능성)\n");
            }
        }
        if (skew != Long.MIN_VALUE)
            b.append("기기 시간: ").append(Math.abs(skew) < 300 ? "맞음" : "틀림 — " + (skew > 0 ? skew + "초 빠름" : (-skew) + "초 느림")).append('\n');
        return b.toString().trim();
    }

    private String gsfId() {
        try {
            getPackageManager().getPackageInfo("com.google.android.gsf", 0);
        } catch (Exception e) {
            why = "구글 서비스 프레임워크(com.google.android.gsf)가 이 기기에 없습니다";
            return "";
        }
        try (Cursor c = getContentResolver().query(Uri.parse("content://com.google.android.gsf.gservices"),
                null, null, new String[]{"android_id"}, null)) {
            if (c == null) { why = "구글 서비스 프레임워크가 대답하지 않았습니다 (조회 결과 없음)"; return ""; }
            if (!c.moveToFirst() || c.getColumnCount() < 2) { why = "구글 서비스 프레임워크에 기기 번호가 아직 없습니다"; return ""; }
            String v = c.getString(1);
            if (v == null || v.isEmpty() || "0".equals(v)) { why = "기기 번호가 아직 발급되지 않았습니다 — 와이파이를 켜 두고 Play 스토어를 한 번 연 뒤 몇 분 기다렸다가 다시 여세요"; return ""; }
            return v;
        } catch (SecurityException e) {
            why = "읽기 권한이 막혔습니다: " + e.getMessage();
        } catch (Exception e) {
            why = e.getClass().getSimpleName() + ": " + e.getMessage();
        }
        return "";
    }
}
