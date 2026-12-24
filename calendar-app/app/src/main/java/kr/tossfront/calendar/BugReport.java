package kr.tossfront.calendar;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/** Picks out of an Android bug report (zip) what tells why the Bluetooth process died. */
final class BugReport {
    // The text is some 100 MB: plain searches on every line, a pattern only on the few that remain
    private static final Pattern TAG = Pattern.compile("^\\d\\d-\\d\\d [0-9:.]+ +(?:\\S+ +)?\\d+ +\\d+ ([VDIWEF]) ([^:]{1,60}):");
    private static final String[] FATAL = {"Timed out waiting for", "Done waiting for debug", "UNEXPECTED command", "Root Inflammation"},
            CHIP = {"lmp_version", "hci_version", "max_advt_instances", "manufacturer_name", "version_supported", "total_num_of_advt"};
    private static boolean has(String l, String[] any) { for (String a : any) if (l.contains(a)) return true; return false; }

    private BugReport() { }

    /** null = this is not a bug report. */
    static String read(InputStream in) throws IOException {
        Map<String, List<String>> dead = new LinkedHashMap<>();                // reason → times
        Map<String, String> detail = new LinkedHashMap<>();
        List<String> before = new ArrayList<>();
        Set<String> chip = new LinkedHashSet<>();
        String build = "";
        boolean any = false;
        ZipInputStream z = new ZipInputStream(in);
        for (ZipEntry e; (e = z.getNextEntry()) != null; ) {
            String n = e.getName();
            boolean tomb = n.contains("tombstones/") && !n.endsWith(".pb"), main = n.startsWith("bugreport") && n.endsWith(".txt");
            if (tomb) { any = true; tombstone(lines(z), dead, detail); }
            else if (main) {
                any = true;
                ArrayDeque<String> ring = new ArrayDeque<>();
                BufferedReader r = lines(z);
                for (String l; (l = r.readLine()) != null; ) {
                    if (l.length() > 1500 || l.length() < 8) continue;
                    if (build.isEmpty() && l.startsWith("Build: ")) build = l;
                    if (chip.size() < 26 && (l.charAt(0) == '[' && l.contains("]: [") && (l.contains("bluetooth") || l.contains(".bt.")) || has(l, CHIP))) chip.add(cut(l.trim(), 110));
                    if (l.charAt(2) != '-' || !l.contains("luetooth") && !l.contains(" bt_") && !l.contains("BtGatt") && !l.contains(" libc") && !has(l, FATAL)) continue;
                    Matcher m = TAG.matcher(l);
                    if (!m.find()) continue;
                    String tag = m.group(2).trim();
                    boolean fatal = m.group(1).equals("F") && !tag.equals("DEBUG");
                    if (!fatal && !tag.toLowerCase(java.util.Locale.ROOT).contains("bluetooth") && !tag.startsWith("bt_") && !tag.startsWith("BtGatt")) continue;
                    boolean end = fatal || has(l, FATAL);
                    ring.add(cut(l, 210)); while (ring.size() > 14) ring.poll();
                    if (end) { before.clear(); before.addAll(ring); }
                }
            }
        }
        if (!any) return null;
        StringBuilder o = new StringBuilder("■ 블루투스가 죽은 이유\n");
        if (dead.isEmpty()) o.append("충돌 기록이 없습니다. 블루투스가 죽은 직후에 버그 신고를 다시 만들어 주세요.\n");
        for (Map.Entry<String, List<String>> d : dead.entrySet())
            o.append("▶ ").append(d.getKey()).append("\n   ").append(d.getValue().size()).append("번 · 마지막 ").append(last(d.getValue())).append('\n').append(detail.get(d.getKey()));
        o.append("\n■ 죽기 직전 블루투스 기록\n");
        for (String l : before) o.append(l).append('\n');
        o.append("\n■ 칩 · 설정\n").append(build).append('\n');
        for (String l : chip) o.append(l).append('\n');
        return o.toString();
    }

    private static void tombstone(BufferedReader r, Map<String, List<String>> dead, Map<String, String> detail) throws IOException {
        String time = "", signal = "", abort = "", thread = ""; boolean bt = false; StringBuilder frames = new StringBuilder(); int n = 0;
        for (String l; (l = r.readLine()) != null; ) {
            if (l.startsWith("Timestamp: ")) time = l.substring(11);
            else if (l.contains(">>> ") && thread.isEmpty()) { thread = l; bt = l.contains("bluetooth"); }
            else if (l.startsWith("signal ") && signal.isEmpty()) signal = l;
            else if (l.startsWith("Abort message: ")) abort = l.substring(15);
            else if (n < 9 && l.trim().matches("#\\d\\d pc .*")) { n++; frames.append("   ").append(cut(l.trim().replaceFirst(" pc [0-9a-f]+", "").replaceFirst("/\\S*/", ""), 150)).append('\n'); }
            else if (l.startsWith("--- --- ---")) break;                           // the other threads
        }
        if (!bt) return;
        String why = cut(abort.isEmpty() ? signal : abort, 400);
        dead.computeIfAbsent(why, k -> new ArrayList<>()).add(time);
        detail.put(why, "   " + cut(thread.trim(), 150) + "\n" + frames);
    }

    private static String last(List<String> times) { String m = ""; for (String t : times) if (t.compareTo(m) > 0) m = t; return cut(m, 19); }
    private static String cut(String s, int n) { return s.length() > n ? s.substring(0, n) + "…" : s; }
    private static BufferedReader lines(InputStream in) { return new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8), 1 << 16); }
}
