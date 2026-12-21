package kr.tossfront.calendar;

import android.app.admin.DeviceAdminReceiver;

/**
 * 완전 잠금(선택)용 — PC 에서 한 번:
 *   adb shell dpm set-device-owner kr.tossfront.calendar/.AdminReceiver
 * 그러면 잠긴 동안 앱을 빠져나갈 수 없게(lock task) 한다. 풀면(카드 · PIN) 잠깐 다른 앱을 쓸 수 있다.
 * 되돌리기: 일정판 [설정] → 잠금 → '완전 잠금 해제(기기 관리자 해제)'.
 */
public class AdminReceiver extends DeviceAdminReceiver { }
