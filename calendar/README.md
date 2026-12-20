# 오늘의 일정 — 토스 프론트용 회사 일정판

토스 프론트 화면에 띄워 두는 웹 앱입니다. 세로·가로 어느 쪽으로 세워도 맞춰집니다.

- 세로(800×1280)·가로(1280×800) 두 가지 배치 — 기기 방향을 보고 고르고, 설정에서 고정할 수 있습니다
- 머리: 날짜 · 다음 공휴일까지 며칠 · 날씨(Open-Meteo, 기본 오산시) · 시계
- **지금 / 다음 일정** 크게 (남은 시간, 진행 막대)
- **오늘 자리 비움**: 오늘 휴가·출장·교육인 사람
- 오늘 일정 + 다가오는 일정 2주
- 월 달력: 칸 안에 일정 제목 막대(여러 날 일정은 이어진 막대, 분류 색), 넘치면 +N, 날짜를 누르면 그날 일정
- 글꼴 Pretendard(OFL)를 앱 안에 넣어 기기 글꼴과 상관없이 같은 모양, 밝은 화면 기본 · 어두운 화면 선택
- 일정을 누르면 **QR** — 휴대폰 카메라로 찍으면 내 캘린더에 저장 (휴대폰 캘린더용 / 구글 캘린더 링크용 두 가지)
- 5분마다 새로 받기, 받기 실패 시 마지막으로 받은 것을 계속 표시, 화면 꺼짐 방지, 밤 22~6시 어둡게

## 데이터

cost-analyzer 의 **dswcal** 이 저장하는 `CustomEventList.json`(노츠 캘린더 뷰 JSON)을 그대로 읽습니다.
칸 규칙은 tv-dashboard 의 일정 화면(`sample/자료/03_일정/index.html`)과 같습니다.

| 칸 | 뜻 |
|---|---|
| `$144` / `$146` | 시작 / 끝 일시 |
| `$147` | 제목 (휴가·출장·교육·기타 분류도 제목으로) |
| `$153` | 사람 |
| `$Custom` | 장소 (`|` 로 나뉨) |
| `$StartDate` / `$EndDate` | 날짜 (끝 날 포함) |
| `_AllDay` | `1` 이면 종일 |

다른 모양의 JSON 이 와도 날짜·글자 칸을 보고 스스로 고르며, [설정]에서 칸을 직접 지정할 수 있습니다.
Firebase Realtime Database 에 `{"_pw":…, "data":"<JSON 글자>"}` 처럼 감싸서 올려도 안쪽을 찾아 읽습니다.

### 주소 넣기

[설정] → 일정 데이터 주소에 JSON 주소를 넣습니다. Firebase Realtime Database 라면 경로 끝에 `.json`:

```
https://<프로젝트>.firebasedatabase.app/dswcal/CustomEventList.json
```

또는 앱 주소 뒤에 `?data=<JSON 주소>` 를 붙여 열어도 됩니다. 주소가 비어 있으면 `sample/CustomEventList.json`(이름이 가짜인 예시)을 보여 줍니다.

> 주의: 읽기가 공개된 Firebase 경로에 올리면 주소를 아는 누구나 회사 일정을 볼 수 있습니다.
> 경로 이름을 길고 짐작하기 어렵게 하거나, 읽기 규칙을 따로 거는 것을 권합니다.

> TV relay(tvrelay) 의 Firebase 중계는 AES-256-GCM 으로 암호화되고 TV 가 가져가면 지워지므로, 이 앱이 거기서 읽을 수는 없습니다.

## 토스 프론트에 띄우기

1. 이 폴더를 아무 정적 호스팅(GitHub Pages · Firebase Hosting · Cloudflare Pages 등)에 올립니다.
2. 토스 프론트(Android 15)의 Chrome 으로 주소를 열고 메뉴 → **홈 화면에 추가** → 전체 화면 앱으로 뜹니다.
3. 화면 꺼짐 방지는 앱이 요청하지만, 기기 설정 → 디스플레이 → 화면 자동 꺼짐도 길게 두는 것이 안전합니다.

설정 단추를 못 찾으면 시계를 3초 누르고 있으면 설정이 열립니다.

## 파일

- `index.html` · `style.css` · `app.js` — 화면
- `domino.js` — JSON → 일정 목록
- `holidays.js` — 2026~2027 공휴일 (2028 은 월력요항이 나오면 추가)
- `vendor/qrcode.js` — qrcode-generator 1.4.4 (MIT, Kazuhiko Arase)
- `fonts/` — Pretendard Variable 1.3.9 (SIL OFL 1.1, 라이선스 파일 함께)
- `manifest.webmanifest` · `sw.js` · `icons/` — 홈 화면 앱 · 오프라인
