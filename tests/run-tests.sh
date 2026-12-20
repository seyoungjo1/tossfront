#!/bin/bash
# 설치 프로그램(tossfront.sh, tossfront.ps1)을 가짜 tf 로 끝까지 돌려 본다. 실제 기기·인터넷은 쓰지 않는다.
#   bash tests/run-tests.sh            # bash 판만
#   PWSH=/path/to/pwsh bash tests/run-tests.sh   # PowerShell 판도
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pass=0; failed=0

fake_sha() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }

# 1세대 통과 경로를 시험하려면 "ab673 U-Boot" 값이 가짜 uboot 의 해시와 같아야 한다.
# 원본 스크립트는 건드리지 않고 시험용 사본에서만 상수를 바꾼다.
make_copies() {
    local s673 s326
    s673="$(fake_sha fake-uboot-673)"; s326="$(fake_sha fake-uboot-326)"
    sed -e "s/^UBOOT_673='[0-9a-f]*'/UBOOT_673='$s673'/" -e "s/^UBOOT_326='[0-9a-f]*'/UBOOT_326='$s326'/" \
        "$root/installer/tossfront.sh" > "$tmp/tossfront.sh"
    sed -e "s/^\\\$Uboot673 = '[0-9a-f]*'/\$Uboot673 = '$s673'/" -e "s/^\\\$Uboot326 = '[0-9a-f]*'/\$Uboot326 = '$s326'/" \
        "$root/installer/tossfront.ps1" > "$tmp/tossfront.ps1"
    grep -q "$s673" "$tmp/tossfront.sh" && grep -q "$s673" "$tmp/tossfront.ps1" || { echo "시험용 사본 만들기 실패"; exit 1; }
    chmod +x "$root/tests/fake-tf.sh"
}

# 소스 빌드 시험: 고정 커밋 이름의 zip(안에 builder/native/Tf/Tf.csproj)을 file:// 로 내준다.
make_fake_source() {
    local commit
    commit="$(sed -n "s/^TF_SOURCE_COMMIT='\([0-9a-f]*\)'/\1/p" "$root/installer/tossfront.sh")"
    mkdir -p "$tmp/src/toss-front-stream-deck-$commit/builder/native/Tf" "$tmp/zips"
    echo '<Project/>' > "$tmp/src/toss-front-stream-deck-$commit/builder/native/Tf/Tf.csproj"
    (cd "$tmp/src" && python3 -c "import shutil; shutil.make_archive('$tmp/zips/$commit', 'zip', '.')")
    mv "$tmp/zips/$commit.zip" "$tmp/zips/$commit"
    SOURCE_COMMIT="$commit"
    # PC 에 SDK 가 없는 상황을 만든다: PATH 앞에 SDK 가 하나도 없는 dotnet 을 둔다.
    mkdir -p "$tmp/no-sdk"
    printf '#!/bin/sh\nexit 0\n' > "$tmp/no-sdk/dotnet"
    chmod +x "$tmp/no-sdk/dotnet"
}

# run <이름> <bash|pwsh> <기대 종료코드> <출력에 있어야 할 글> <입력 줄들> [환경변수...]
run() {
    local name="$1" kind="$2" want_code="$3" want_text="$4" input="$5"; shift 5
    local work="$tmp/work-$kind-$((pass + failed))" out code
    mkdir -p "$work"
    if [ -n "${SEED_BACKUP:-}" ]; then   # 되돌리기 시험: 앞서 받은 백업이 있는 것처럼 둔다
        mkdir -p "$work/backups/20261212-110000"
        printf 'uboot 0 8192 x\n' > "$work/backups/20261212-110000/table.txt"
    fi
    if [ -n "${SOURCE_BUILD:-}" ] && [ "$kind" = bash ]; then
        out="$(printf '%b' "$input" | env PATH="$tmp/no-sdk:$PATH" TFDECK_DIR="$work" POLL_SECONDS=0 SKIP_RELEASE_CHECK=1 FAKE_TF="$root/tests/fake-tf.sh" \
               DOTNET_INSTALL_URL="file://$root/tests/fake-dotnet-install.sh" SOURCE_ZIP_BASE="file://$tmp/zips" "$@" \
               bash "$tmp/tossfront.sh" 2>&1)"
    elif [ -n "${SOURCE_BUILD:-}" ]; then
        out="$(printf '%b' "$input" | env PATH="$tmp/no-sdk:$PATH" FAKE_TF="$root/tests/fake-tf.sh" FAKE_DOTNET_SH="$root/tests/fake-dotnet-install.sh" "$@" python3 "$root/tests/pty-drive.py" "$PWSH" -NoProfile \
               -File "$tmp/tossfront.ps1" -WorkDir "$work" -PollSeconds 0 -SkipReleaseCheck \
               -DotnetInstallUrl "file://$root/tests/fake-dotnet-install.ps1" -SourceZipBase "file://$tmp/zips" 2>&1)"
    elif [ "$kind" = bash ]; then
        out="$(printf '%b' "$input" | env TFDECK_DIR="$work" TF_STUB="$root/tests/fake-tf.sh" POLL_SECONDS=0 "$@" \
               bash "$tmp/tossfront.sh" 2>&1)"
    else
        # pwsh 는 파이프로 받은 입력을 먼저 읽어 버려 tf 가 받지 못하므로, 가짜 터미널로 한 줄씩 넣는다.
        out="$(printf '%b' "$input" | env "$@" python3 "$root/tests/pty-drive.py" "$PWSH" -NoProfile -File "$tmp/tossfront.ps1" \
               -WorkDir "$work" -TfStub "$root/tests/fake-tf.sh" -PollSeconds 0 2>&1)"
    fi
    code=$?
    if [ "$code" = "$want_code" ] && printf '%s' "$out" | grep -q -- "$want_text"; then
        echo "통과  [$kind] $name"; pass=$((pass + 1))
    else
        echo "실패  [$kind] $name (종료 코드 $code, 기대 $want_code, 찾는 글: $want_text)"
        printf '%s\n' "$out" | tail -n 25 | sed 's/^/      /'
        failed=$((failed + 1))
    fi
    LAST_WORK="$work"
}

suite() {
    local k="$1" end=''
    # PowerShell 판은 끝에 "창을 닫으려면 Enter" 를 한 번 더 묻는다.
    [ "$k" = pwsh ] && end='\n'

    # 작업 1(설치), 모델 1(PLF00WH), 백업 중 Enter, "계속", 설치 y, tf 의 yes
    run "1세대 ab673: 백업→검사→빌드→설치" "$k" 0 "LineageOS 첫 부팅" "1\n1\n\n계속\ny\nyes\n$end"
    grep -q 'gen1 install .*backups/20261212-120000' "$LAST_WORK/fake-tf.calls" &&
        { echo "통과  [$k] 설치에 백업 폴더를 넘김"; pass=$((pass + 1)); } ||
        { echo "실패  [$k] 설치에 백업 폴더를 넘기지 않음"; failed=$((failed + 1)); }

    run "1세대 ab326: 검사에서 멈춤" "$k" 1 "ab326" "1\n1\n\n$end" STUB_UBOOT_TEXT=fake-uboot-326 STUB_KERNEL=4.19.193-ab326
    if grep -q 'gen1 build\|gen1 install' "$LAST_WORK/fake-tf.calls"; then
        echo "실패  [$k] ab326 인데 build/install 을 불렀음"; failed=$((failed + 1))
    else echo "통과  [$k] ab326 에서 build/install 을 부르지 않음"; pass=$((pass + 1)); fi

    run "1세대 모르는 U-Boot: 멈춤" "$k" 1 "알려지지 않은 PLF00WH" "1\n1\n\n$end" STUB_UBOOT_TEXT=something-else STUB_KERNEL=4.19.193-ab999
    run "1세대 \"계속\" 대신 다른 답: 멈춤" "$k" 1 "사용자가 취소" "1\n1\n\nok\n$end"
    run "1세대 설치 직전 n: 멈춤" "$k" 1 "설치 전에 멈췄습니다" "1\n1\n\n계속\nn\n$end"
    run "1세대 백업 실패: ab326 안내" "$k" 1 "공용 로더가 멈추는" "1\n1\n\n$end" STUB_FAIL="gen1 backup"
    run "1세대 build 실패: 멈춤" "$k" 1 "아무것도 쓰지 않았습니다" "1\n1\n\n계속\n$end" STUB_FAIL="gen1 build"
    run "1세대 install 실패: 되돌리기 안내" "$k" 1 "순정으로 되돌리기" "1\n1\n\n계속\ny\nyes\n$end" STUB_FAIL="gen1 install"
    run "1.5세대: 펌웨어 검사 없이 tf 에 맡김" "$k" 0 "LineageOS 첫 부팅" "1\n2\n\ny\nyes\n$end" STUB_UBOOT_TEXT=stock-799
    SEED_BACKUP=1 run "되돌리기(1세대, userdata 유지)" "$k" 0 "순정 영역을 다시 썼습니다" "2\n1\nn\nyes\n$end"
    grep -q 'gen1 restore .*backups/20261212-110000$' "$LAST_WORK/fake-tf.calls" &&
        { echo "통과  [$k] 되돌리기에 백업 폴더를 넘기고 userdata 는 지우지 않음"; pass=$((pass + 1)); } ||
        { echo "실패  [$k] 되돌리기 인자가 예상과 다름"; failed=$((failed + 1)); }
    run "되돌리기: 백업이 없으면 멈춤" "$k" 1 "완료된 백업이 없습니다" "2\n1\n$end"
    run "2세대: 설치 첫 시도 실패 후 재시도" "$k" 0 "설정 화면이 뜹니다" "1\n3\ny\nyes\ny\nyes\n$end" STUB_MODE=edl STUB_FAIL="gen2 install:1"
    run "잘못된 메뉴 번호" "$k" 1 "잘못된 선택" "9\n$end"

    # Release 에 tf 가 없을 때: 가짜 .NET SDK 설치 → 가짜 소스 받기 → 빌드 → 그대로 설치까지 이어지는지
    SOURCE_BUILD=1 run "Release 없음: 소스에서 tf 빌드 후 설치" "$k" 0 "LineageOS 첫 부팅" "1\n1\ny\n\n계속\ny\nyes\n$end"
    if grep -q "source-${SOURCE_COMMIT:0:7}" "$LAST_WORK/tf.release" 2> /dev/null && grep -q "publish .*-c Release -r" "$LAST_WORK/tf-build/publish-args"; then
        echo "통과  [$k] 고정 커밋 소스로 publish 하고 버전을 적음"; pass=$((pass + 1))
    else echo "실패  [$k] 소스 빌드 기록이 예상과 다름"; failed=$((failed + 1)); fi
    SOURCE_BUILD=1 run "Release 없음: 빌드를 거절하면 멈춤" "$k" 1 "사용자가 취소" "1\n1\nn\n$end"
}

make_copies
make_fake_source
suite bash
if [ -n "${PWSH:-}" ]; then suite pwsh; else echo "(PWSH 가 없어 PowerShell 판은 건너뜀)"; fi
echo
echo "통과 $pass, 실패 $failed"
[ "$failed" -eq 0 ]
