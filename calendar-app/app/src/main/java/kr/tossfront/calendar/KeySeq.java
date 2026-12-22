package kr.tossfront.calendar;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Turns a button's key sequence into USB/Bluetooth HID keyboard reports (pure Java, testable off-device).
 *
 * A sequence is a list of steps:
 *   "WIN+R", "CTRL+SHIFT+ESC", "F5", "ENTER"   — a key chord (modifiers + one key), pressed then released
 *   "TYPE:notepad"                             — types ASCII text (US layout)
 *   "WAIT:400"                                 — waits (ms, max 5000)
 * A report is 8 bytes: modifiers, 0, key1..key6 (report id 1 is added by the sender).
 */
final class KeySeq {
    static final int CTRL = 0x01, SHIFT = 0x02, ALT = 0x04, GUI = 0x08;

    /** One thing to do: send a report, or wait. */
    static final class Step {
        final byte[] report;   // null = wait
        final int waitMs;
        Step(byte[] r, int w) { report = r; waitMs = w; }
    }

    private static final Map<String, Integer> NAMED = new HashMap<>();
    private static final Map<String, Integer> MODS = new HashMap<>();
    static {
        MODS.put("CTRL", CTRL); MODS.put("CONTROL", CTRL); MODS.put("SHIFT", SHIFT); MODS.put("ALT", ALT);
        MODS.put("WIN", GUI); MODS.put("GUI", GUI); MODS.put("CMD", GUI); MODS.put("META", GUI);
        String[][] k = {
            {"ENTER", "40"}, {"RETURN", "40"}, {"ESC", "41"}, {"ESCAPE", "41"}, {"BACKSPACE", "42"}, {"TAB", "43"}, {"SPACE", "44"},
            {"MINUS", "45"}, {"EQUAL", "46"}, {"CAPSLOCK", "57"}, {"PRINTSCREEN", "70"}, {"PRTSC", "70"}, {"SCROLLLOCK", "71"}, {"PAUSE", "72"},
            {"INSERT", "73"}, {"HOME", "74"}, {"PAGEUP", "75"}, {"PGUP", "75"}, {"DELETE", "76"}, {"DEL", "76"}, {"END", "77"},
            {"PAGEDOWN", "78"}, {"PGDN", "78"}, {"RIGHT", "79"}, {"LEFT", "80"}, {"DOWN", "81"}, {"UP", "82"},
            {"MENU", "101"}, {"HANGUL", "144"}, {"HANJA", "145"},
        };
        for (String[] e : k) NAMED.put(e[0], Integer.parseInt(e[1]));
        for (int i = 1; i <= 12; i++) NAMED.put("F" + i, 0x3A + i - 1);
    }

    /** usage id + shift for one ASCII character (US layout), or null. */
    static int[] ascii(char c) {
        if (c >= 'a' && c <= 'z') return new int[]{0x04 + c - 'a', 0};
        if (c >= 'A' && c <= 'Z') return new int[]{0x04 + c - 'A', SHIFT};
        if (c >= '1' && c <= '9') return new int[]{0x1E + c - '1', 0};
        if (c == '0') return new int[]{0x27, 0};
        String plain = " -=[]\\;'`,./\n\t";
        int[] pk = {0x2C, 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x28, 0x2B};
        int i = plain.indexOf(c);
        if (i >= 0) return new int[]{pk[i], 0};
        String shifted = "!@#$%^&*()_+{}|:\"~<>?";
        int[] sk = {0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38};
        i = shifted.indexOf(c);
        if (i >= 0) return new int[]{sk[i], SHIFT};
        return null;
    }

    static byte[] report(int mods, int key) {
        return new byte[]{(byte) mods, 0, (byte) key, 0, 0, 0, 0, 0};
    }

    static final byte[] RELEASE = new byte[8];

    /** Parses one chord like "CTRL+ALT+DEL", "WIN", "a", "F5". Returns {mods, key} or throws. */
    static int[] chord(String s) {
        int mods = 0, key = 0;
        for (String part : s.split("\\+")) {
            String p = part.trim();
            if (p.isEmpty()) { key = ascii('+')[0]; mods |= SHIFT; continue; }   // "CTRL++" = Ctrl and '+'
            String u = p.toUpperCase(Locale.ROOT);
            if (MODS.containsKey(u)) { mods |= MODS.get(u); continue; }
            if (key != 0) throw new IllegalArgumentException("키가 둘입니다: " + s);
            if (NAMED.containsKey(u)) { key = NAMED.get(u); continue; }
            if (p.length() == 1 && ascii(p.charAt(0)) != null) { int[] a = ascii(Character.toLowerCase(p.charAt(0))); key = a[0]; mods |= a[1]; continue; }
            throw new IllegalArgumentException("모르는 키: " + p);
        }
        return new int[]{mods, key};
    }

    /** Whole sequence → steps. Unknown characters in TYPE: are reported in the exception. */
    static List<Step> compile(List<String> seq) {
        List<Step> out = new ArrayList<>();
        for (String raw : seq) {
            String s = raw == null ? "" : raw.trim();
            if (s.isEmpty()) continue;
            String u = s.toUpperCase(Locale.ROOT);
            if (u.startsWith("WAIT:")) {
                out.add(new Step(null, Math.max(0, Math.min(5000, Integer.parseInt(s.substring(5).trim())))));
            } else if (u.startsWith("TYPE:")) {
                for (char c : s.substring(5).toCharArray()) {
                    int[] a = ascii(c);
                    if (a == null) throw new IllegalArgumentException("칠 수 없는 글자: '" + c + "' (영문 · 숫자 · 기호만)");
                    out.add(new Step(report(a[1], a[0]), 0));
                    out.add(new Step(RELEASE, 0));
                }
            } else {
                int[] c = chord(s);
                if (c[1] == 0) {                              // modifier alone, e.g. "WIN": press the modifier key itself
                    int key = c[0] == GUI ? 0xE3 : c[0] == CTRL ? 0xE0 : c[0] == SHIFT ? 0xE1 : c[0] == ALT ? 0xE2 : 0;
                    out.add(new Step(report(c[0], key), 0));
                } else {
                    if (c[0] != 0) out.add(new Step(report(c[0], 0), 0));   // modifiers first, as a real keyboard does
                    out.add(new Step(report(c[0], c[1]), 0));
                }
                out.add(new Step(RELEASE, 0));
            }
        }
        return out;
    }

    /** HID report descriptor: boot-style keyboard, report id 1 (8-byte input, 1-byte LED output). */
    static final byte[] DESCRIPTOR = bytes(
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, 0x01,
        0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
        0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
        0x95, 0x05, 0x75, 0x01, 0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x91, 0x02,
        0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
        0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x26, 0x91, 0x00, 0x05, 0x07, 0x19, 0x00, 0x29, 0x91, 0x81, 0x00,   // logical max 145 as 2 bytes (1 byte would be signed)
        0xC0);

    private static byte[] bytes(int... v) {
        byte[] b = new byte[v.length];
        for (int i = 0; i < v.length; i++) b[i] = (byte) v[i];
        return b;
    }
}
