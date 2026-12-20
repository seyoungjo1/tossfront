# 오늘의 일정 — 토스 프론트용 회사 일정판

토스 프론트를 세로로 세워 두고 회사 일정을 보여 주는 앱입니다. **APK**(`calendar-app/`)로 설치하는 것이 기본이고, 같은 화면을 웹으로도 열 수 있습니다.

- 머리: 날짜 · 다음 공휴일까지 며칠 · 날씨(Open-Meteo, 기본 오산시) · 시계
- **지금 / 다음 일정** 크게 (남은 시간, 진행 막대)
- **오늘 자리 비움**: 오늘 휴가·출장·교육인 사람
- 오늘 일정 (끝난 일정은 흐리게)
- 달력: 기본은 **이번 주부터 4주**(가로 화면은 5주), ‹ › 로 달 단위. 칸 안에 일정 제목 막대(여러 날 일정은 이어진 막대, 분류 색), 넘치면 +N, 날짜를 누르면 그날 일정. 3분 동안 손대지 않으면 오늘로 돌아옵니다
- 일정을 누르면 **QR** — 휴대폰 카메라로 찍으면 내 캘린더에 저장 (휴대폰 캘린더용 / 구글 캘린더 링크용)
- 글꼴 Pretendard(OFL)를 앱 안에 넣어 기기 글꼴과 상관없이 같은 모양. 밝은 화면 기본, 어두운 화면 선택
- 밤 22~6시에는 화면 밝기를 낮춥니다 (설정에서 시간 변경)

## 늘 켜 두기 (APK)

1. `tossfront-calendar-<버전>.apk` 를 토스 프론트에 설치합니다 (USB 로 옮기거나 `adb install`).
2. 앱을 열고 **[설정] → 홈 앱으로 지정**. 이제 전원을 켜면 바로 이 화면이 뜨고, 홈 단추를 눌러도 이 화면으로 돌아옵니다.
   - 홈 앱으로 두기 싫으면 **[다른 앱 위 표시]** 를 허용해도 켤 때 자동으로 뜹니다.
   - 안드로이드 설정이 필요하면 [설정] → **안드로이드 설정** 단추로 들어갑니다.
3. 앱이 떠 있는 동안 화면은 꺼지지 않습니다(앱이 직접 막음). 기기의 화면 자동 꺼짐 설정과 상관없습니다.
4. 뒤로 가기는 열린 창을 닫거나 오늘로 돌아갈 뿐, 앱을 나가지 않습니다.
5. 새벽 4시에 한 번 화면을 새로 불러와 오래 켜 둔 화면이 무거워지지 않게 합니다. 화면이 죽으면 앱이 다시 띄웁니다.

설정 단추를 못 찾으면 시계를 3초 누르고 있어도 설정이 열립니다.

## 갱신 주기

```
회사 그룹웨어 ──(dswcal auto.bat, 작업 스케줄러)──▶ C:\schedule\CustomEventList.json
                └─ 받은 뒤 실행: upload-calendar.bat ──▶ Firebase  <경로>.json      (바뀌었을 때만, 약 200KB)
                                                 └──▶ Firebase  <경로>Meta.json  (매번, 수십 바이트)
                                                 └──▶ tv_upload.bat (있으면 이어서 — TV 올리기 유지)
토스 프론트 ── 1분마다 Meta 만 확인 → hash 가 바뀌면 그때만 전체를 받음 (+ 1시간마다 한 번은 전체)
```

- **화면에 반영되는 시간 = dswcal 실행 간격 + 최대 1분.** 화면 쪽은 1분마다 보므로, 실제 빠르기는 PC 의 작업 스케줄러가 dswcal 을 얼마나 자주 돌리느냐로 정해집니다.
  dswcal 은 매번 SSO 로그인을 하므로 **근무 시간에 15~30분 간격**을 권합니다 (예: 평일 7시~19시, 30분마다).
- 전송량: Meta 확인은 한 달 약 10MB. 전체 데이터는 바뀔 때만 받으므로 하루 수십 번 바뀌어도 한 달 수백 MB 안쪽입니다 (Firebase 무료 한도 한 달 10GB).
- Meta 가 없는 주소(올리기 프로그램 없이 직접 올린 JSON)면 설정의 간격(기본 5분)마다 전체를 받습니다. 그 경우 일정이 많으면 한 달 수 GB 가 될 수 있습니다.
- 받기에 실패하면 마지막으로 받은 일정을 계속 보여 주고, 바닥 줄에 실패를 표시합니다. PC 쪽 확인이 하루 넘게 없으면 "PC 올리기가 멈췄을 수 있습니다" 를 띄웁니다.

## 올리기 프로그램 (PC)

`calendar/uploader/upload-calendar.bat` · `upload-calendar.ps1` 두 파일을 dswcal 의 저장 폴더(예: `C:\schedule`, `CustomEventList.json` 이 있는 곳)에 둡니다.

1. `upload-calendar.bat` 을 더블클릭 → Firebase 주소 · 올릴 경로(기본 `dswcal/calendar`) · 쓰기 인증을 넣습니다.
   비밀번호는 `upload-calendar.key` 에 Windows DPAPI 로 암호화돼 이 PC 의 이 계정에서만 풀립니다.
2. dswcal `cert.bat` 화면 → **받은 뒤 실행** 칸에 `C:\schedule\upload-calendar.bat` → [저장].
   원래 그 칸에 `tv_upload.bat` 이 있었다면 같은 폴더에 그대로 두세요. 올리기 프로그램이 끝에 이어서 부릅니다.
3. 일정판 [설정] → 일정 데이터 주소: `https://<프로젝트>-default-rtdb.<지역>.firebasedatabase.app/dswcal/calendar.json`

내용이 그대로면 큰 데이터는 다시 올리지 않습니다. 로그인 화면 같은 것이 저장됐으면(JSON 이 아니면) 올리지 않고 멈춥니다. 기록은 `upload-calendar.log`.

### Firebase 보안 규칙

쓰기 인증은 두 가지 중 고릅니다.

- **`_pw` 방식**(cost-analyzer 와 같은 규칙): 본문의 `_pw` 를 규칙에서 검사합니다. 단 `_pw` 가 데이터에 같이 저장되므로 읽기가 공개면 비밀번호도 보입니다.
  ```json
  "dswcal": { ".read": true, "$k": { ".write": "newData.child('_pw').val() === '<비밀번호>'" } }
  ```
- **데이터베이스 비밀(auth) 방식**: Firebase 콘솔 → 프로젝트 설정 → 서비스 계정 → 데이터베이스 비밀. 주소에 `?auth=` 로만 쓰고 데이터에 남지 않습니다(규칙과 상관없이 쓰기 가능). 더 안전합니다.

> 읽기가 공개된 경로에 올리면 주소를 아는 누구나 회사 일정을 볼 수 있습니다. 경로 이름을 짐작하기 어렵게 하세요.
> TV relay(tvrelay) 의 Firebase 중계는 AES-256-GCM 으로 암호화되고 TV 가 가져가면 지워지므로, 이 앱이 거기서 읽을 수는 없습니다.

## 데이터 형식

dswcal 이 저장하는 `CustomEventList.json`(노츠 캘린더 뷰 JSON)을 그대로 읽습니다. 칸 규칙은 tv-dashboard 의 일정 화면(`sample/자료/03_일정/index.html`)과 같습니다.

| 칸 | 뜻 |
|---|---|
| `$144` / `$146` | 시작 / 끝 일시 |
| `$147` | 제목 (휴가·출장·교육·기타 분류도 제목으로) |
| `$153` | 사람 |
| `$Custom` | 장소 (`|` 로 나뉨) |
| `$StartDate` / `$EndDate` | 날짜 (끝 날 포함) |
| `_AllDay` | `1` 이면 종일 |

다른 모양의 JSON 이 와도 날짜·글자 칸을 보고 스스로 고르며, [설정]에서 칸을 직접 지정할 수 있습니다.
주소가 비어 있으면 `sample/CustomEventList.json`(이름이 가짜인 예시)을 보여 줍니다.

## 웹으로 열기

이 폴더를 정적 호스팅(GitHub Pages · Firebase Hosting 등)에 올리고 Chrome 으로 열어도 같은 화면입니다.
다만 브라우저는 화면 꺼짐을 "요청"만 할 수 있고 켤 때 자동 시작이 안 되므로, 늘 켜 둘 화면은 APK 를 쓰세요.

## 파일

- `index.html` · `style.css` · `app.js` — 화면 (APK 도 이 파일들을 그대로 넣어 씁니다)
- `domino.js` — JSON → 일정 목록
- `holidays.js` — 2026~2027 공휴일 (2028 은 월력요항이 나오면 추가)
- `vendor/qrcode.js` — qrcode-generator 1.4.4 (MIT, Kazuhiko Arase)
- `fonts/` — Pretendard Variable 1.3.9 (SIL OFL 1.1, 라이선스 파일 함께)
- `uploader/` — PC 올리기 프로그램
- `manifest.webmanifest` · `sw.js` · `icons/` — 웹으로 열 때의 홈 화면 앱 · 오프라인
- `../calendar-app/` — APK (Java, WebView). 빌드: `gradle assembleRelease -PappVersion=1.0.0` (서명 키는 환경 변수 `TFCAL_KEYSTORE` 등, 저장소에 넣지 않음)
