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
                ? "구글 계정을 한 번 추가하거나 Play 스토어를 한 번 연 뒤 이 앱을 다시 여세요."
                : "1. 휴대폰이나 PC 브라우저에서 이 기기에 쓴 구글 계정으로 로그인\n"
                + "2. google.com/android/uncertified 에 들어가 위 숫자를 넣고 [등록]\n"
                + "3. 몇 분~몇 시간 뒤 토스 프론트를 다시 켜기\n"
                + "   (그래도 안 되면 설정 → 앱 → Google Play 스토어 · Google Play 서비스 → 저장공간 지우기 → 다시 켜기)",
                20, false, 0xFF4E5968);
        box.addView(title);
        box.addView(num);
        box.addView(help);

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
        setContentView(box);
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

    private String gsfId() {
        try (Cursor c = getContentResolver().query(Uri.parse("content://com.google.android.gsf.gservices"),
                null, null, new String[]{"android_id"}, null)) {
            if (c != null && c.moveToFirst() && c.getColumnCount() >= 2 && c.getString(1) != null) return c.getString(1);
        } catch (Exception ignored) { }
        return "";
    }
}
