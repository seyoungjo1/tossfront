# 토스 프론트 올인원 OS 설치 프로그램

토스 프론트(1세대 PLF00WH · 1.5세대 PLF02WH · 2세대 PLF20WH)에 LineageOS를 까는 과정을 **더블클릭 한 번으로 처음부터 끝까지** 안내하는 프로그램입니다.

```
도구 받기 → 드라이버 준비 → 기기 연결 안내 → 전체 백업 → 안전 검사 → 이미지 만들기 → 설치
```

기기에 실제로 읽고 쓰는 일은 공개 설치 도구 [`tf`](https://github.com/BeomyoonHeo/toss-front-stream-deck)가 합니다. 이 프로그램은 다음을 맡습니다.

- `tf`를 GitHub Release에서 받아 SHA-256을 확인합니다. **Release에 `tf`가 없으면**(2026년 12월 현재 그렇습니다) 공개 소스를 고정된 커밋으로 받아 **그 PC에서 직접 빌드합니다.** .NET SDK는 작업 폴더 안에만 설치되며 관리자 권한이 필요 없습니다(처음 한 번, 5~10분).
- 단계 순서를 지키고, 기기 연결을 자동으로 기다립니다.
- 1세대 펌웨어를 검사해서, 확인되지 않은 조합이면 설치 전에 멈춥니다.

> [!WARNING]
> - 설치하면 **결제 기능과 기기의 앱·데이터가 지워집니다.** 본인 소유 기기에만 쓰세요. 약정이나 대여로 받은 단말기라면 계약 조건부터 확인하세요.
> - 덮개 안의 **초기화 버튼은 누르지 마세요.** 누른 채 전원을 넣으면 묻지 않고 공장 초기화가 실행됩니다.
> - 작업 중 생기는 고장은 직접 책임져야 합니다. 이 프로그램은 쓰기 전에 항상 전체 백업을 받고, 되돌리기 메뉴를 제공합니다.

## 지원 범위

| 모델 | 설치되는 OS | 이 프로그램의 동작 | 실기 확인 |
|---|---|---|---|
| **PLF00WH (1세대), 펌웨어 ab673** | LineageOS 18.1 (Android 11) | 백업에서 펌웨어를 확인한 뒤 진행합니다 | ⚠️ **확인 전.** tf를 1세대에서 쓴 공개 사례가 아직 없습니다 |
| PLF00WH (1세대), 펌웨어 ab326 | — | **백업 뒤 검사 단계에서 멈춥니다** | 다른 경로(Linux, Android 15)로 설치된 사례가 있습니다 ([공개 가이드](https://gist.github.com/luftaquila/f15c2db7a4a81bde3f6d7ba9b983d71c)) |
| PLF00WH (1세대), 그 밖의 펌웨어 | — | **검사 단계에서 멈춥니다** | — |
| PLF02WH (1.5세대), 펌웨어 799 | LineageOS 18.1 (Android 11) | tf에 그대로 맡깁니다 | ✅ tf 제작자가 확인 |
| PLF20WH (2세대) | LineageOS 23.2 (Android 16, Google Play 포함) | tf에 그대로 맡깁니다 | ✅ 설치와 첫 부팅 확인 |

### 1세대에서 펌웨어를 검사하는 이유

1세대는 같은 모델이라도 순정 펌웨어 빌드(커널 `4.19.193-abNNN`)가 여러 가지이고, 빌드마다 설치 방법이 다릅니다. tf는 1.5세대(빌드 799)용으로 만들어졌고 설치할 때 **빌드 673의 서명된 U-Boot**를 씁니다.

- **ab673**: 순정 U-Boot가 tf가 쓰는 U-Boot와 같은 파일입니다(SHA-256 `73002a88…`). 그래서 U-Boot는 사실상 바뀌지 않고, 나머지는 tf의 서명, vendor, fstab 검사를 거칩니다. 이 경우에만 진행합니다.
- **ab326**: 공개 가이드에 "이 U-Boot 적용 금지"라고 적혀 있습니다. 또 공용 RAM 로더가 멈추는 것으로 알려져 있어, tf 백업 단계부터 실패할 가능성이 큽니다. 백업이 되더라도 검사 단계에서 멈춥니다.
- **그 밖의 빌드**: 확인된 조합이 아니므로 멈춥니다. 백업 폴더는 그대로 남습니다.

펌웨어 빌드는 기기를 열지 않고는 알기 어렵습니다. 그래서 먼저 **읽기만 하는 백업**을 받고, 백업 안의 `uboot.img` 해시와 `boot.img`의 커널 문자열로 판단합니다.

## 사용법

### 준비물
- 데이터 전송이 되는 micro-USB(5핀) 케이블과 기기의 전원 어댑터
- 핀셋(1·1.5세대에서 패드를 쇼트할 때 씀)
- PC 디스크 여유 공간: 1·1.5세대 약 15 GB, 2세대 약 60 GB
- 인터넷 연결(tf, 로더, LineageOS 이미지를 내려받습니다)

### Windows
1. 이 저장소를 내려받아 압축을 풉니다(**Code → Download ZIP**).
2. `Install-Windows.bat`을 더블클릭합니다.
3. 화면 안내를 따릅니다. 작업 폴더는 `C:\tfdeck`이고 백업과 이미지도 여기에 저장됩니다.

USB 드라이버(libusb-win32)는 tf가 설치합니다. 사용자 계정 컨트롤 창이 뜨면 **예**를 누르세요.

### Mac
1. 저장소를 내려받아 압축을 풉니다.
2. `Install-Mac.command`를 더블클릭합니다. 열리지 않으면 터미널에서 다음을 실행합니다.

```bash
bash Install-Mac.command
```

작업 폴더는 `~/tfdeck`입니다. tf는 Linux용이 없어서 Linux는 지원하지 않습니다.

### 메뉴
1. **LineageOS 설치**: 백업 → 검사 → 이미지 만들기 → 설치
2. **순정으로 되돌리기**: 가장 최근 백업의 순정 영역을 다시 씁니다.
3. **연결 상태만 확인**

## 진행 순서 (1·1.5세대)

1. **tf 준비**: 최신 `builder-v*` Release를 받아 SHA-256을 확인합니다. Release가 없으면 .NET 9 SDK를 작업 폴더에 설치하고 `tf`를 소스에서 빌드합니다.
2. **`tf setup gen1`**: Rockchip 로더와 Windows USB 드라이버를 준비합니다.
3. **MaskROM 연결**: 아래쪽 덮개만 열고 `BOOT`와 `VCC_1V8` 패드를 쇼트합니다. ([위치 사진](https://gall.dcinside.com/mgallery/board/view/?id=sunmitechnology&no=26))
   - 1세대는 쇼트를 유지한 채 **전원 버튼**을 누르고, 1.5세대는 전원선만 꽂습니다.
   - 프로그램이 2초마다 `tf check`로 확인하고, 잡히면 쇼트를 떼라고 알려 줍니다.
4. **`tf gen1 backup`**: eMMC를 두 번 읽어 대조하며 백업합니다. 기기에는 쓰지 않습니다.
5. **안전 검사**(1세대): 위의 펌웨어 검사입니다. 통과하면 `계속`을 직접 입력해야 넘어갑니다.
6. **`tf gen1 build`**: 설치 이미지를 만듭니다. 서명, vendor, fstab이 맞지 않으면 tf가 여기서 멈춥니다.
7. **`tf gen1 install`**: 한 번 더 확인을 받습니다(tf가 `yes` 입력을 받음). 쓴 뒤에는 다시 읽어서 검증합니다.

2세대는 EDL 모드(덮개 안 버튼)로 같은 순서를 밟습니다. 명령이 하나 끝날 때마다 EDL로 다시 넣어야 합니다.

## 문제가 생겼을 때
- **기기가 안 잡힐 때**: 전원선과 USB를 모두 뽑고 5초 기다린 뒤 다시 하세요. 허브 없이 PC에 바로 꽂으세요.
- **백업 중 로더 전송이 실패할 때**: 일부 PC(AMD B650 등)에서 실패한 사례가 있습니다. 다른 PC나 Mac에서 해 보세요. 1세대라면 ab326 펌웨어일 수 있습니다.
- **설치 뒤 부팅하지 않을 때**: MaskROM으로 다시 연결하고 **2) 순정으로 되돌리기**를 실행하세요.
- **기록 파일**: 작업 폴더의 `installer.log`에 남습니다.
- 자세한 오류 대응은 tf의 [문제 해결 문서](https://github.com/BeomyoonHeo/toss-front-stream-deck/blob/main/docs/troubleshooting.md)를 보세요.

> 백업 폴더에는 기기 시리얼과 MAC 주소가 들어 있습니다. 다른 디스크에 따로 보관하고, 다른 사람에게 보내거나 인터넷에 올리지 마세요.

## 개발

가짜 `tf`(`tests/fake-tf.sh`)로 두 스크립트의 전체 흐름을 시험합니다. 실제 기기와 인터넷은 쓰지 않습니다.

```bash
bash tests/run-tests.sh
```

PowerShell 판까지 시험하려면 pwsh 경로를 함께 줍니다.

```bash
PWSH=/path/to/pwsh bash tests/run-tests.sh
```

| 파일 | 역할 |
|---|---|
| `Install-Windows.bat` | Windows 실행 파일. `installer/tossfront.ps1`을 실행합니다 |
| `Install-Mac.command` | Mac 실행 파일. `installer/tossfront.sh`를 실행합니다 |
| `installer/tossfront.ps1` | Windows PowerShell 5.1 이상 |
| `installer/tossfront.sh` | macOS 기본 bash 3.2 이상 |
| `Install-ab326-Windows.bat` · `Restore-ab326-Windows.bat` | 1세대 ab326 → Android 15 설치 · 순정 복원 (`ab326/windows.ps1` → WSL 안의 `ab326/linux.sh`) |
| `Register-Play-ab326-Windows.bat` | 설치 뒤 Play 프로텍트 예외 등록(9단계). USB 진단 채널로 기기의 GSF ID 를 읽어 보여 주고 클립보드에 복사, `google.com/android/uncertified` 를 열고, 등록 뒤 Play 스토어 데이터를 지워 다시 시작합니다. 못 읽으면 PC 연결 없이 Find Hub 페이지에서 찾는 방법을 안내합니다. 설치(`Install-ab326-Windows.bat`) 마지막에도 이어서 묻습니다 |
| `tests/` | 가짜 tf, 시험 스크립트, 가짜 터미널 입력 도구 |

## 참고 자료와 감사
- [BeomyoonHeo/toss-front-stream-deck](https://github.com/BeomyoonHeo/toss-front-stream-deck): 실제 설치 도구 `tf`
- [luftaquila 토스 기기 OS 설치 가이드](https://gist.github.com/luftaquila/f15c2db7a4a81bde3f6d7ba9b983d71c): 1세대 펌웨어별 경로, 서명 U-Boot, 해시 값
- [kei9327/toss-front-lineageos-builder](https://github.com/kei9327/toss-front-lineageos-builder): 799 빌더
- [dokdo2005/PLF00WH_LineageOS](https://github.com/dokdo2005/PLF00WH_LineageOS): 1세대 조사

이 프로그램은 위 프로젝트들과 관계가 없는 개인 도구이며, 토스플레이스와도 관계가 없습니다.
