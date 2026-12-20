#!/bin/bash
# 토스 프론트 올인원 OS 설치 프로그램 (macOS)
#
# 공개 설치 도구 tf(BeomyoonHeo/toss-front-stream-deck)를 받아
# 도구 준비 → 기기 연결 안내 → 백업 → 안전 검사 → 이미지 만들기 → 설치를 한 번에 진행합니다.
# 기기에 직접 쓰는 일은 모두 tf 가 하고, 이 스크립트는 순서와 안전 검사를 맡습니다.
#
# macOS 기본 bash 3.2 에서 돌도록 bash 4 전용 문법(연관 배열, ${x,,}, mapfile 등)은 쓰지 않습니다.

set -u

WORK_DIR="${TFDECK_DIR:-$HOME/tfdeck}"
TF="$WORK_DIR/tf"
LOG="$WORK_DIR/installer.log"

TF_REPO='BeomyoonHeo/toss-front-stream-deck'
TF_TAG_PREFIX='builder-v'
# Release 에 tf 가 없을 때 이 Mac 에서 직접 빌드할 소스. 바뀌지 않게 커밋으로 고정한다.
TF_SOURCE_COMMIT='78719cb04a957ae7bcc5b4aec056b45d5866b58a'
DOTNET_CHANNEL='9.0'
DOTNET_INSTALL_URL="${DOTNET_INSTALL_URL:-https://dot.net/v1/dotnet-install.sh}"
SOURCE_ZIP_BASE="${SOURCE_ZIP_BASE:-https://codeload.github.com/$TF_REPO/zip}"
GUIDE_URL='https://gist.github.com/luftaquila/f15c2db7a4a81bde3f6d7ba9b983d71c'
PAD_PHOTO_URL='https://gall.dcinside.com/mgallery/board/view/?id=sunmitechnology&no=26'
GEN2_PAD_URL='https://gall.dcinside.com/mgallery/board/view/?id=sff&no=1750496'

# PLF00WH 순정 U-Boot SHA-256 (공개 가이드 4절·5-B절)
UBOOT_673='73002a889406dcb9876d1b978dbd76fcb9fd7cdf32a3b6810a06f4b9b1280555'   # ab673. tf 가 쓰는 서명 U-Boot 와 같은 파일
UBOOT_326='032856ba7462b08749592789f5f9f01d07955cec773040db86a6eccd7c217d4d'   # ab326. 673 U-Boot 를 쓰면 안 되는 빌드

# 시험용: TF_STUB 를 주면 내려받지 않고 그 파일을 tf 로 쓴다.
TF_STUB="${TF_STUB:-}"
POLL_SECONDS="${POLL_SECONDS:-2}"

# ----------------------------------------------------------------------------- 화면 출력·입력

c_reset=$'\033[0m'; c_cyan=$'\033[36m'; c_green=$'\033[32m'; c_yellow=$'\033[33m'; c_red=$'\033[31m'; c_dim=$'\033[2m'; c_bold=$'\033[1m'

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2> /dev/null || true; }
say() { printf '%s\n' "$*"; log "$*"; }
color() { printf '%s%s%s\n' "$1" "$2" "$c_reset"; log "$2"; }
ok() { color "$c_green" "$*"; }
warn() { color "$c_yellow" "  ! $*"; }
title() {
    printf '\n'
    color "$c_cyan" "================================================================"
    color "$c_cyan$c_bold" "  $*"
    color "$c_cyan" "================================================================"
}
die() {
    printf '\n'
    color "$c_red" "중단: $*"
    color "$c_dim" "기록 파일: $LOG"
    exit 1
}

ask() {   # ask "질문" → 답을 REPLY 에
    printf '%s: ' "$1"
    IFS= read -r REPLY || REPLY=''
    REPLY="$(printf '%s' "$REPLY" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    log "입력 [$1] -> $REPLY"
}

ask_yes_no() {   # ask_yes_no "질문" [y|n 기본값]
    local def="${2:-n}" hint a
    if [ "$def" = y ]; then hint='[Y/n]'; else hint='[y/N]'; fi
    while true; do
        ask "$1 $hint"
        a="$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]')"
        case "$a" in
            '') [ "$def" = y ]; return ;;
            y|yes|ㅛ) return 0 ;;
            n|no|ㅜ) return 1 ;;
        esac
    done
}

sha256() {
    if command -v shasum > /dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi
}

# ----------------------------------------------------------------------------- tf 준비

# GitHub Release 목록에서 태그가 builder-v 로 시작하는 가장 최근 것의 "태그 주소 sha256" 을 낸다.
latest_tf_release() {
    local asset="$1" json
    json="$(curl -fsSL -H 'Accept: application/vnd.github+json' -H 'User-Agent: tossfront-installer' \
            "https://api.github.com/repos/$TF_REPO/releases?per_page=50")" || return 1
    if command -v osascript > /dev/null 2>&1; then
        printf '%s' "$json" > "$WORK_DIR/.releases.json"
        osascript -l JavaScript - "$WORK_DIR/.releases.json" "$TF_TAG_PREFIX" "$asset" << 'JS'
function run(argv) {
    const text = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js;
    for (const r of JSON.parse(text)) {
        if (r.draft || r.prerelease || !r.tag_name.startsWith(argv[1])) continue;
        const a = r.assets.find(a => a.name === argv[2]);
        if (a) return [r.tag_name, a.browser_download_url, (a.digest || '').replace(/^sha256:/, '')].join(' ');
    }
    return '';
}
JS
        rm -f "$WORK_DIR/.releases.json"
    elif command -v python3 > /dev/null 2>&1; then
        printf '%s' "$json" | python3 -I -c '
import json, sys
for r in json.load(sys.stdin):
    if r.get("draft") or r.get("prerelease") or not r["tag_name"].startswith(sys.argv[1]): continue
    for a in r.get("assets", []):
        if a["name"] == sys.argv[2]:
            print(r["tag_name"], a["browser_download_url"], (a.get("digest") or "").replace("sha256:", "")); sys.exit()
' "$TF_TAG_PREFIX" "$asset"
    else
        return 1
    fi
}

# 제작자가 tf 를 Release 로 올려 두지 않았을 때: 공개 소스를 이 Mac 에서 직접 빌드한다.
# .NET SDK 는 작업 폴더 안(dotnet/)에만 설치하므로 관리자 권한이 필요 없고 시스템을 건드리지 않는다.
find_dotnet() {
    local d
    for d in "$WORK_DIR/dotnet/dotnet" "$(command -v dotnet 2> /dev/null)"; do
        [ -n "$d" ] && [ -x "$d" ] || continue
        if "$d" --list-sdks 2> /dev/null | grep -q -E '^(9|[1-9][0-9])\.'; then printf '%s' "$d"; return 0; fi
    done
    return 1
}

build_tf_from_source() {
    local short="${TF_SOURCE_COMMIT:0:7}" rid dotnet src out code
    if [ "$(uname -m)" = arm64 ]; then rid=osx-arm64; else rid=osx-x64; fi
    say ''
    color "$c_yellow" '  설치 도구 제작자가 tf 를 GitHub Release 에 올려 두지 않았습니다.'
    say '  대신 공개된 소스를 이 Mac 에서 직접 빌드합니다. (처음 한 번만, 5~10분)'
    say "   - .NET $DOTNET_CHANNEL SDK 를 $WORK_DIR/dotnet 에 설치합니다 (약 200 MB, 관리자 권한 불필요)"
    say "   - 소스: github.com/$TF_REPO (커밋 $short 로 고정)"
    ask_yes_no '  진행할까요?' y || die '사용자가 취소했습니다.'
    export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1

    if ! dotnet="$(find_dotnet)"; then
        say "  .NET $DOTNET_CHANNEL SDK 설치 중..."
        curl -fsSL "$DOTNET_INSTALL_URL" -o "$WORK_DIR/dotnet-install.sh" || die '.NET 설치 스크립트를 받지 못했습니다.'
        bash "$WORK_DIR/dotnet-install.sh" --channel "$DOTNET_CHANNEL" --install-dir "$WORK_DIR/dotnet" --no-path ||
            die '.NET SDK 설치에 실패했습니다. 위 메시지를 확인하세요.'
        dotnet="$(find_dotnet)" || die '.NET SDK 설치에 실패했습니다.'
    fi
    ok "  .NET SDK: $dotnet"

    src="$WORK_DIR/src/toss-front-stream-deck-$TF_SOURCE_COMMIT"
    if [ ! -f "$src/builder/native/Tf/Tf.csproj" ]; then
        say "  소스 받는 중 (커밋 $short)..."
        curl -fL --progress-bar "$SOURCE_ZIP_BASE/$TF_SOURCE_COMMIT" -o "$WORK_DIR/tf-source.zip" || die '소스를 받지 못했습니다.'
        rm -rf "$WORK_DIR/src"
        mkdir -p "$WORK_DIR/src"
        unzip -q "$WORK_DIR/tf-source.zip" -d "$WORK_DIR/src" || die '소스 압축을 풀지 못했습니다.'
        rm -f "$WORK_DIR/tf-source.zip"
        [ -f "$src/builder/native/Tf/Tf.csproj" ] || die "받은 소스에 builder/native/Tf 가 없습니다: $src"
    fi

    say '  tf 빌드 중... (처음엔 NuGet 패키지·libusb 를 받느라 몇 분 걸립니다)'
    out="$WORK_DIR/tf-build"
    rm -rf "$out"
    "$dotnet" publish "$src/builder/native/Tf" -c Release -r "$rid" -o "$out" --nologo
    code=$?
    [ "$code" -eq 0 ] && [ -f "$out/tf" ] || die "tf 빌드에 실패했습니다 (코드 $code). 위 메시지를 확인하세요."
    cp -f "$out/tf" "$TF"
    chmod +x "$TF"
    printf 'source-%s\n' "$short" > "$WORK_DIR/tf.release"
    ok "  준비됨: $TF (소스 $short 에서 빌드)"
}

install_tf() {
    title '1단계: 설치 도구(tf) 준비'
    mkdir -p "$WORK_DIR"
    if [ -n "$TF_STUB" ]; then
        cp "$TF_STUB" "$TF" && chmod +x "$TF"
        ok "  시험용 tf 사용: $TF_STUB"
        return
    fi
    [ "$(uname)" = Darwin ] || [ -n "${SKIP_RELEASE_CHECK:-}" ] ||
        die "이 스크립트는 macOS 용입니다. Windows 는 Install-Windows.bat 를 쓰세요. (tf 는 Linux 판이 없습니다)"
    local asset tag url want got current=''
    if [ "$(uname -m)" = arm64 ]; then asset='tf-mac-arm64'; else asset='tf-mac-x64'; fi
    [ -f "$WORK_DIR/tf.release" ] && current="$(cat "$WORK_DIR/tf.release")"

    tag=''; url=''; want=''
    # 시험용: SKIP_RELEASE_CHECK 를 주면 Release 가 없는 것으로 본다.
    [ -n "${SKIP_RELEASE_CHECK:-}" ] || read -r tag url want <<< "$(latest_tf_release "$asset" || true)"
    if [ -z "${tag:-}" ]; then
        if [ -x "$TF" ]; then ok "  이미 준비된 tf 를 씁니다 ($current)"; return; fi
        build_tf_from_source
        return
    fi
    if [ -x "$TF" ] && [ "$current" = "$tag" ]; then ok "  tf 최신 버전 사용 중 ($current)"; return; fi

    say "  내려받는 중: $tag / $asset"
    curl -fL --progress-bar "$url" -o "$TF.download" || die "tf 를 받지 못했습니다."
    got="$(sha256 "$TF.download")"
    if [ -n "${want:-}" ]; then
        [ "$got" = "$want" ] || { rm -f "$TF.download"; die "받은 tf 의 SHA-256 이 GitHub 에 표시된 값과 다릅니다. 다시 실행해 주세요."; }
        ok "  SHA-256 확인: $got"
    else
        warn "GitHub 가 이 파일의 SHA-256 을 알려 주지 않았습니다. 받은 파일: $got"
        ask_yes_no '  그래도 계속할까요?' || { rm -f "$TF.download"; die '사용자가 취소했습니다.'; }
    fi
    mv -f "$TF.download" "$TF"
    chmod +x "$TF"
    xattr -c "$TF" 2> /dev/null || true
    printf '%s\n' "$tag" > "$WORK_DIR/tf.release"
    ok "  준비됨: $TF ($tag)"
}

run_tf() {   # tf 를 이 터미널에서 그대로 실행한다(yes·Enter 입력을 tf 가 직접 받는다).
    log "실행: tf $*"
    local code
    (cd "$WORK_DIR" && "$TF" "$@")
    code=$?
    log "종료 코드: $code"
    return $code
}

tf_check() { (cd "$WORK_DIR" && "$TF" check 2>&1); }

# ----------------------------------------------------------------------------- 기기 연결 안내

show_gen1_entry() {   # $1 = 모델
    say ''
    color "$c_bold" "  [$1] MaskROM 연결 방법 (본체 분해 없이 아래쪽 덮개만 엽니다)"
    say '   1. 전원선과 micro-USB 를 모두 뽑고, 표시등이 꺼진 뒤 5초 기다립니다.'
    say '   2. 덮개 안의 BOOT 패드와 VCC_1V8 패드를 핀셋으로 이어(쇼트) 계속 누르고 있습니다.'
    say "      위치 사진: $PAD_PHOTO_URL"
    say '      GND·쉴드 캔 등 다른 지점으로 대신하지 마세요.'
    say '   3. 덮개 안의 micro-USB(5핀)를 Mac 에 연결합니다.'
    if [ "$1" = PLF00WH ]; then
        say '   4. 전원선을 꽂고, 쇼트를 유지한 채 전원 버튼을 누릅니다. (1세대는 전원선만으로 켜지지 않습니다)'
    else
        say '   4. USB-C 전원선을 꽂습니다. (1.5세대는 전원선만 꽂으면 켜집니다)'
    fi
    warn '덮개 안의 "초기화 버튼" 은 누르지 마세요. 누른 채 켜면 묻지 않고 공장 초기화가 실행됩니다.'
    say "   이 프로그램이 ${POLL_SECONDS}초마다 연결을 확인합니다. MaskROM 이 잡히면 알려 드립니다."
}

show_gen2_entry() {
    say ''
    color "$c_bold" '  [PLF20WH] EDL 연결 방법'
    say '   1. 아래쪽 덮개 안의 micro-USB(5핀)를 Mac 에 연결해 둡니다.'
    say '   2. USB-C 전원선을 뽑고 5초 기다립니다.'
    say '   3. 덮개 안의 버튼을 누른 채 USB-C 전원선을 꽂고, 2~3초 안에 버튼을 뗍니다. (화면은 꺼진 채)'
    warn '화면에 "지우는 중" 이 뜨면 공장 초기화가 시작된 것입니다. 그때는 본체를 분해해 내부 BOOT–1V8 패드를 쇼트하는 방법을 쓰세요.'
    say "      분해·패드 사진: $GEN2_PAD_URL"
}

# 기기가 잡힐 때까지 기다린다. 결과는 DEVICE_STATE 에: maskrom / ready / loader / edl
# shellcheck disable=SC2034
wait_device() {   # $1 = 모델, $2 = gen1|gen2, $3 = 안내 생략이면 quiet
    local model="$1" gen="$2" out='' i
    DEVICE_STATE=''
    if [ "${3:-}" != quiet ]; then
        if [ "$gen" = gen1 ]; then show_gen1_entry "$model"; else show_gen2_entry; fi
    fi
    while true; do
        i=0
        while [ $i -lt 60 ]; do
            out="$(tf_check)"
            if [ "$gen" = gen1 ]; then
                if printf '%s' "$out" | grep -q 'Rockchip): MaskROM (로더 올라감)'; then
                    ok '  연결됨: MaskROM (로더가 이미 올라가 있음)'; DEVICE_STATE=ready; return
                elif printf '%s' "$out" | grep -q 'Rockchip): MaskROM'; then
                    ok '  연결됨: MaskROM'
                    color "$c_bold" '  → 이제 핀셋(쇼트)을 떼세요. 다음 단계에서 tf 가 "쇼트를 뗐으면 Enter" 를 물으면 Enter 를 누릅니다.'
                    DEVICE_STATE=maskrom; return
                elif printf '%s' "$out" | grep -q 'Rockchip): Loader'; then
                    if [ "$model" = PLF00WH ]; then
                        warn '순정 Loader 모드로 잡혔습니다. 1세대는 이 경로를 쓰지 않습니다 (ab326 펌웨어의 진입 방식).'
                        warn '전원과 USB 를 모두 뽑고, 초기화 버튼이 아니라 BOOT–VCC_1V8 쇼트로 다시 연결하세요.'
                        sleep 5; i=$((i + 1)); continue
                    fi
                    ok '  연결됨: Loader 모드'; DEVICE_STATE=loader; return
                fi
            else
                if printf '%s' "$out" | grep -q '2세대 EDL'; then ok '  연결됨: EDL'; DEVICE_STATE=edl; return; fi
            fi
            [ $i -eq 0 ] && color "$c_dim" '  기기를 기다리는 중... (그만두려면 Ctrl+C)'
            sleep "$POLL_SECONDS"
            i=$((i + 1))
        done
        warn '기기를 찾지 못했습니다.'
        color "$c_dim" "$out"
        say '  - 케이블이 데이터용인지, 허브 없이 Mac 에 바로 꽂았는지 확인하세요.'
        ask_yes_no '  다시 기다릴까요?' y || die '기기를 연결하지 못했습니다.'
        if [ "$gen" = gen1 ]; then show_gen1_entry "$model"; else show_gen2_entry; fi
    done
}

# ----------------------------------------------------------------------------- 1·1.5세대 백업 검사

latest_gen1_backup() {   # 완료된 백업 중 가장 최근 폴더 경로. 없으면 빈 문자열
    local d best=''
    [ -d "$WORK_DIR/backups" ] || return 0
    for d in "$WORK_DIR"/backups/*; do
        [ -d "$d" ] || continue
        case "$d" in *.partial) continue ;; esac
        [ -f "$d/table.txt" ] || continue
        if [ -z "$best" ] || [ "$(basename "$d")" \> "$(basename "$best")" ]; then best="$d"; fi
    done
    printf '%s' "$best"
}

kernel_tag() {   # boot.img 에서 "4.19.x-abNNN" 을 찾는다. 압축된 커널이면 못 찾을 수 있다.
    [ -f "$1" ] || return 0
    LC_ALL=C grep -a -o -m1 '4\.19\.[0-9]*-ab[0-9]*' "$1" 2> /dev/null | head -n1
}

# 설치를 계속해도 되는 백업인지 본다. 1세대는 확인된 펌웨어(ab673)만 통과시킨다.
check_gen1_backup() {   # $1 = 모델, $2 = 백업 폴더
    local model="$1" backup="$2" sha kernel
    title '안전 검사: 백업으로 펌웨어 빌드 확인'
    [ -f "$backup/uboot.img" ] || die "백업에 uboot.img 가 없습니다: $backup"
    sha="$(sha256 "$backup/uboot.img")"
    kernel="$(kernel_tag "$backup/boot.img")"
    say "  백업 폴더 : $backup"
    say "  U-Boot    : $sha"
    if [ -n "$kernel" ]; then say "  커널      : $kernel"; else color "$c_dim" '  커널      : (boot.img 에서 버전 문자열을 찾지 못함. 압축된 커널일 수 있습니다)'; fi

    if [ "$model" != PLF00WH ]; then
        ok '  1.5세대는 tf 가 build 단계에서 서명·vendor 를 직접 검사합니다.'
        return
    fi
    if [ "$sha" = "$UBOOT_326" ] || [ "${kernel##*-}" = ab326 ]; then
        say ''
        color "$c_red" '  이 기기는 PLF00WH ab326 펌웨어입니다.'
        color "$c_red" '  ab326 에는 tf 가 쓰는 673 U-Boot 를 쓰면 안 됩니다(공개 가이드 4절). 여기서 멈춥니다.'
        say "  ab326 은 공개 가이드의 Android 15 경로(Linux PC, 5-B·8절)로 설치된 사례가 있습니다: $GUIDE_URL"
        die '지원하지 않는 펌웨어(ab326)'
    fi
    if [ "$sha" != "$UBOOT_673" ]; then
        say ''
        color "$c_red" '  알려지지 않은 PLF00WH 펌웨어입니다 (U-Boot 가 ab673·ab326 어느 쪽과도 다름).'
        color "$c_red" '  확인되지 않은 조합에 U-Boot 를 바꿔 쓰면 부팅하지 못할 수 있어 여기서 멈춥니다.'
        say "  백업은 그대로 남아 있습니다. 위 SHA-256 과 커널 값을 가지고 공개 가이드를 참고하세요: $GUIDE_URL"
        die '확인되지 않은 1세대 펌웨어'
    fi
    ok '  통과: PLF00WH ab673. 순정 U-Boot 가 tf 의 서명 U-Boot 와 같은 파일이라 U-Boot 는 사실상 바뀌지 않습니다.'
    warn 'PLF00WH 에 tf 로 LineageOS 18.1 을 설치한 실기 사례는 아직 공개된 것이 없습니다(1.5세대만 확인).'
    warn '설치 뒤 부팅하지 않으면 이 프로그램의 "순정으로 되돌리기" 로 백업을 다시 쓸 수 있습니다.'
    ask '  위 내용을 이해했고 계속하려면 "계속" 이라고 입력하세요'
    [ "$REPLY" = '계속' ] || die '사용자가 취소했습니다.'
}

# ----------------------------------------------------------------------------- 흐름

gen1_install() {   # $1 = 모델
    local model="$1" backup='' connected=n out
    title '2단계: 로더 준비 (tf setup gen1)'
    run_tf setup gen1 || die 'tf setup gen1 이 실패했습니다. 위 메시지를 확인하세요.'

    title '3단계: 순정 펌웨어 백업'
    backup="$(latest_gen1_backup)"
    if [ -n "$backup" ]; then
        say "  이미 완료된 백업이 있습니다: $backup"
        color "$c_dim" '  (설치는 백업한 그 기기에만 됩니다. tf 가 시리얼을 대조합니다)'
        ask_yes_no '  이 백업을 다시 쓸까요? (n 이면 새로 백업)' y || backup=''
    fi
    if [ -z "$backup" ]; then
        wait_device "$model" gen1
        if ! run_tf gen1 backup; then
            say ''
            color "$c_yellow" '  백업이 실패했습니다. 기기에는 아무것도 쓰지 않았습니다.'
            say '  - 전원선과 micro-USB 를 모두 뽑고 5초 뒤 MaskROM 부터 다시 해 보세요.'
            if [ "$model" = PLF00WH ]; then
                say '  - 1세대 ab326 펌웨어는 공용 로더가 멈추는 것으로 알려져 있어 이 경로로 백업할 수 없습니다.'
                say "    이 경우 공개 가이드의 ab326 경로(Linux)를 참고하세요: $GUIDE_URL"
            fi
            die 'tf gen1 backup 실패'
        fi
        connected=y
        backup="$(latest_gen1_backup)"
        [ -n "$backup" ] || die '완료된 백업 폴더를 찾지 못했습니다.'
        warn "백업 폴더($backup)를 다른 디스크에도 복사해 두세요. 기기 시리얼이 들어 있으니 공유하지 마세요."
    fi

    check_gen1_backup "$model" "$backup"

    title '4단계: 설치 이미지 만들기 (기기 연결 불필요, 처음엔 약 580 MB 내려받기)'
    run_tf gen1 build "$backup" ||
        die 'tf gen1 build 가 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다. 위 메시지(서명·vendor·fstab 검사)를 확인하세요.'

    title '5단계: LineageOS 18.1 설치'
    say '  - 기기의 결제 기능, 앱, 데이터가 모두 지워집니다.'
    say '  - uboot·vbmeta·boot·super 를 쓰고, 쓴 내용을 다시 읽어 확인합니다.'
    say '  - 다음에 tf 가 쓸 내용을 보여 주고 yes 입력을 한 번 더 받습니다.'
    ask_yes_no '  설치를 시작할까요?' || die '사용자가 설치 전에 멈췄습니다. 백업과 이미지는 남아 있습니다.'
    out="$(tf_check)"
    if ! printf '%s' "$out" | grep -q -E 'Rockchip\): (MaskROM|Loader)'; then
        [ "$connected" = y ] && warn '기기 연결이 끊겼습니다. MaskROM 으로 다시 연결하세요.'
        wait_device "$model" gen1
    elif [ "$model" = PLF00WH ] && printf '%s' "$out" | grep -q 'Rockchip): Loader'; then
        warn '순정 Loader 모드입니다. MaskROM 으로 다시 연결하세요.'
        wait_device "$model" gen1
    else
        ok '  기기가 아직 연결돼 있습니다. 이어서 진행합니다.'
    fi
    if ! run_tf gen1 install "$backup"; then
        say ''
        color "$c_red" '  설치가 끝까지 되지 않았습니다.'
        say '  MaskROM 으로 다시 연결한 뒤 이 프로그램의 "순정으로 되돌리기" 를 실행하면 백업을 다시 씁니다.'
        die 'tf gen1 install 실패'
    fi

    title '완료'
    ok '  기기가 다시 시작합니다. LineageOS 첫 부팅은 몇 분 걸릴 수 있습니다(1.5세대 약 2분).'
    say '  설정 화면에서 언어와 Wi-Fi 를 설정하세요. Google 앱은 들어 있지 않습니다.'
    say "  되돌리려면: 이 프로그램 → 순정으로 되돌리기 (백업: $backup)"
}

gen1_restore() {   # $1 = 모델
    local backup
    title '순정으로 되돌리기 (1·1.5세대)'
    backup="$(latest_gen1_backup)"
    [ -n "$backup" ] || die "$WORK_DIR/backups 에 완료된 백업이 없습니다."
    say "  사용할 백업: $backup"
    run_tf setup gen1 || die 'tf setup gen1 실패'
    wait_device "$1" gen1
    if ask_yes_no '  userdata 도 지울까요? (먼저 n 으로 해 보고, 순정 화면이 제대로 안 뜨면 y 로 다시)'; then
        run_tf gen1 restore "$backup" --erase-userdata || die 'tf gen1 restore 실패'
    else
        run_tf gen1 restore "$backup" || die 'tf gen1 restore 실패'
    fi
    title '완료'
    ok '  순정 영역을 다시 썼습니다. 기기가 다시 시작합니다.'
}

gen2_install() {
    title '2단계: 도구 준비 (tf setup)'
    run_tf setup || die 'tf setup 이 실패했습니다.'

    title '3단계: 순정 UFS 전체 백업 (약 30분, 디스크 약 32 GB)'
    wait_device PLF20WH gen2
    if ! run_tf gen2 backup; then
        warn '백업이 중간에 끊겼다면 EDL 로 다시 넣은 뒤 이어서 받습니다.'
        ask_yes_no '  이어서 받을까요?' y || die 'tf gen2 backup 실패'
        wait_device PLF20WH gen2
        run_tf gen2 backup --resume || die 'tf gen2 backup 실패'
    fi

    title '4단계: 설치 이미지 만들기 (약 1.2 GB 내려받기)'
    run_tf gen2 build || die 'tf gen2 build 가 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다.'

    title '5단계: LineageOS 23.2 설치'
    say '  2세대는 명령 하나가 끝나면 기기가 USB 에서 사라집니다. EDL 로 다시 넣어 주세요.'
    ask_yes_no '  설치를 시작할까요?' || die '사용자가 설치 전에 멈췄습니다.'
    wait_device PLF20WH gen2
    until run_tf gen2 install; do
        warn '설치가 중간에 멈췄습니다. EDL 로 다시 넣고 같은 명령을 다시 실행하면 이어서 씁니다.'
        ask_yes_no '  다시 시도할까요?' y || die 'tf gen2 install 실패'
        wait_device PLF20WH gen2
    done
    title '완료'
    ok '  USB-C 전원선을 뽑았다가 다시 꽂으세요(버튼은 누르지 않음). 약 2분 뒤 설정 화면이 뜹니다.'
}

gen2_restore() {
    title '순정으로 되돌리기 (2세대)'
    run_tf setup || die 'tf setup 실패'
    wait_device PLF20WH gen2
    if ask_yes_no '  백업 당시 앱·데이터까지 되돌릴까요? (약 20 GB 를 써서 오래 걸립니다)'; then
        run_tf gen2 restore --with-userdata || die 'tf gen2 restore 실패'
    else
        run_tf gen2 restore || die 'tf gen2 restore 실패'
    fi
    title '완료'
}

# ----------------------------------------------------------------------------- 시작

main() {
    local task pick model gen name
    mkdir -p "$WORK_DIR" || { echo "작업 폴더를 만들 수 없습니다: $WORK_DIR"; exit 1; }
    log '----- 시작 -----'
    title '토스 프론트 올인원 OS 설치 프로그램'
    say '  설치하면 결제 기능과 기기의 앱·데이터가 지워집니다.'
    say '  본인 소유 기기에만 쓰세요. 약정·대여 단말기라면 계약 조건부터 확인하세요.'
    say '  작업 중 생기는 고장은 직접 책임져야 합니다. 시작 전에 이 프로그램이 전체 백업을 받습니다.'
    say "  작업 폴더: $WORK_DIR"
    say ''
    color "$c_bold" '  어떤 작업을 할까요?'
    say '   1) LineageOS 설치 (백업 → 검사 → 이미지 → 설치)'
    say '   2) 순정으로 되돌리기'
    say '   3) 연결 상태만 확인'
    ask '  번호'; task="$REPLY"
    case "$task" in 1|2|3) ;; *) die '잘못된 선택입니다.' ;; esac

    say ''
    color "$c_bold" '  기기 모델을 고르세요. (기기 아래 라벨의 모델명. 2세대는 카드리더기가 분리형)'
    say '   1) PLF00WH  토스 프론트 1세대'
    say '   2) PLF02WH  토스 프론트 1.5세대'
    say '   3) PLF20WH  토스 프론트 2세대'
    ask '  번호'; pick="$REPLY"
    case "$pick" in
        1) model=PLF00WH; gen=gen1; name='토스 프론트 1세대' ;;
        2) model=PLF02WH; gen=gen1; name='토스 프론트 1.5세대' ;;
        3) model=PLF20WH; gen=gen2; name='토스 프론트 2세대' ;;
        *) die '잘못된 선택입니다.' ;;
    esac
    ok "  선택: $model ($name)"

    install_tf

    case "$task" in
        1) if [ "$gen" = gen1 ]; then gen1_install "$model"; else gen2_install; fi ;;
        2) if [ "$gen" = gen1 ]; then gen1_restore "$model"; else gen2_restore; fi ;;
        3)
            if [ "$gen" = gen1 ]; then run_tf setup gen1; else run_tf setup; fi
            wait_device "$model" "$gen"
            run_tf check
            ;;
    esac
    log '----- 끝 -----'
}

# 시험에서 source 할 때는 바로 시작하지 않는다.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
