#!/bin/bash
# 토스 프론트 1세대(PLF00WH) · 펌웨어 ab326 → Android 15 설치 진행 프로그램 (Linux · WSL2 안에서 root 로 실행)
#
# 공개 가이드(luftaquila, "토스 기기 OS 설치 가이드")의 ab326 경로를 그대로 따른다.
#   3절 도구 준비 → 5-B 순정 Loader 진입·RAM reader → 6절 전체 백업 → 8절 이미지 생성·check·apply → 재부팅
# 기기에 읽고 쓰는 일은 모두 가이드에 든 원래 스크립트(해시 확인 후 추출)가 하고,
# 이 프로그램은 순서, 대기, 재시도 지점, 한국어 안내, 추가 안전 검사를 맡는다.
#
# 사용:  bash linux.sh [install|restore|status|gsf]  (기본 install. gsf = 설치 뒤 Play 프로텍트 예외 등록)
# Windows 에서는 Install-ab326-Windows.bat 이 WSL 을 준비한 뒤 이 파일을 실행한다.

set -u
umask 077

# ----------------------------------------------------------------------------- 고정값 (가이드 원문 기준)

GUIDE_REPO='https://gist.github.com/f15c2db7a4a81bde3f6d7ba9b983d71c.git'
GUIDE_COMMIT='c1340a0646bdda5f14b2aeaa3f4f94a7cdfd4b5f'
GUIDE_FILE='PLF00WH-PLF02WH-Android15-Debian.md'
GUIDE_SHA='0544b3c15def2bd014e44a6984f0f6a3ac888e674d5348e76828ed8e4f8f80b2'

RKDEV_REPO='https://github.com/rockchip-linux/rkdeveloptool.git'
RKDEV_COMMIT='304f073752fd25c854e1bcf05d8e7f925b1f4e14'
MKBOOTIMG_REPO='https://android.googlesource.com/platform/system/tools/mkbootimg'
MKBOOTIMG_COMMIT='d2bb0af5ba6d3198a3e99529c97eda1be0b5a093'

GSI_URL='https://dl.google.com/developers/android/vic/images/gsi/gsi_gms_arm64-exp-BP1A.250405.005.C1-13151952-48d6db2a.zip'
GSI_ZIP_SHA='48d6db2ad0638ff7a23bb1dcb154221ee693afe0f88340b4000bda44940ff885'
GSI_SYSTEM_SHA='1514fa7127b2bc446f637507cde10b1887fcf263306189f12f75fa799e235ccf'
ALPINE_URL='https://dl-cdn.alpinelinux.org/alpine/v3.22/releases/aarch64/alpine-minirootfs-3.22.6-aarch64.tar.gz'
ALPINE_SHA='821565fa8f3953eefd12497b166b4b50add2f7c57fb312e75862f5867e06fefe'

UBOOT_AB326='032856ba7462b08749592789f5f9f01d07955cec773040db86a6eccd7c217d4d'   # 5-B 절, build_ab326_ram_reader.py
TOTAL_SECTORS="${PLF_TEST_TOTAL_SECTORS:-30539776}"                              # 6 절 (16 GB eMMC). 시험에서만 줄인다
CHUNK="${PLF_TEST_CHUNK:-1048576}"                                               # 6 절: 512 MiB 단위로 두 번 읽기

APT_PACKAGES='ca-certificates curl git jq unzip xz-utils python3 python3-usb clang lld llvm e2fsprogs build-essential autoconf automake libtool pkg-config libusb-1.0-0-dev libudev-dev usbutils'

# ----------------------------------------------------------------------------- 경로 (시험에서 바꿀 수 있음)

BASE="${PLF_HOME:-/root/tossfront-ab326}"
PLF="$BASE/plf-tools"
DEB="$PLF/debian"
AND="$PLF/android"
RK="${PLF_RK:-$DEB/tools/rkdeveloptool/rkdeveloptool}"
SYSFS_USB="${PLF_SYSFS_USB:-/sys/bus/usb/devices}"
LOG="$BASE/ab326.log"
WIN_COPY="${PLF_WIN_COPY:-/mnt/c/tfdeck/ab326-backup}"
POLL="${PLF_POLL:-1}"
WAIT_LIMIT="${PLF_WAIT_LIMIT:-600}"            # 기기 진입을 기다리는 최대 초
PY=python3                                      # 가이드 3절: -O·PYTHONOPTIMIZE 금지 (assert 검사가 사라짐)
unset PYTHONOPTIMIZE

# 시험용 건너뛰기 (실사용에서는 쓰지 않음)
SKIP_DEPS="${PLF_SKIP_DEPS:-}"; SKIP_GUIDE="${PLF_SKIP_GUIDE:-}"; SKIP_TOOLS="${PLF_SKIP_TOOLS:-}"; SKIP_DOWNLOADS="${PLF_SKIP_DOWNLOADS:-}"

# ----------------------------------------------------------------------------- 출력·입력

c_reset=$'\033[0m'; c_cyan=$'\033[36m'; c_green=$'\033[32m'; c_yellow=$'\033[33m'; c_red=$'\033[31m'; c_dim=$'\033[2m'; c_bold=$'\033[1m'
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG" 2> /dev/null || true; }
say() { printf '%s\n' "$*"; log "$*"; }
color() { printf '%s%s%s\n' "$1" "$2" "$c_reset"; log "$2"; }
ok() { color "$c_green" "$*"; }
warn() { color "$c_yellow" "  ! $*"; }
title() {
    printf '\n'; color "$c_cyan" "================================================================"
    color "$c_cyan$c_bold" "  $*"; color "$c_cyan" "================================================================"
}
die() {
    printf '\n'; color "$c_red" "중단: $*"
    color "$c_dim" "기록 파일: $LOG (WSL 안 경로)"
    exit 1
}
ask() { printf '%s: ' "$1"; IFS= read -r REPLY || { printf '\n'; die '입력이 끝났습니다.'; }; REPLY="$(printf '%s' "$REPLY" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"; log "입력 [$1] -> $REPLY"; }
ask_yes_no() {
    local def="${2:-n}" hint a
    if [ "$def" = y ]; then hint='[Y/n]'; else hint='[y/N]'; fi
    while true; do
        ask "$1 $hint"; a="$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]')"
        case "$a" in '') [ "$def" = y ]; return ;; y|yes|ㅛ) return 0 ;; n|no|ㅜ) return 1 ;; esac
    done
}
drain_input() {   # 기다리는 동안 눌린 키(Enter 등)를 버린다. 다음 질문에 잘못 들어가지 않게.
    [ -t 0 ] || return 0      # 키보드 입력일 때만 (파일·파이프로 넣은 답은 버리지 않는다)
    while IFS= read -r -t 0.2 _; do :; done 2> /dev/null || true
}
confirm_explicit() {   # 중요한 확인: 기본값 없이 y 또는 n 을 직접 입력해야 한다
    local a
    drain_input
    while true; do
        ask "$1 [y/n]"
        a="$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]')"
        case "$a" in y|yes|ㅛ) return 0 ;; n|no|ㅜ) return 1 ;; *) say '  y 또는 n 을 입력하세요.' ;; esac
    done
}
run() {   # 명령을 기록하고 실행한다. 실패하면 0 이 아닌 코드를 돌려준다.
    log "실행: $*"
    "$@"
    local code=$?
    log "종료 코드: $code"
    return $code
}
sha256() { sha256sum "$1" | cut -d' ' -f1; }
need_root() { [ "$(id -u)" = 0 ] || [ -n "${PLF_ALLOW_NONROOT:-}" ] || die 'root 로 실행해야 합니다 (USB 장치를 직접 다룹니다). Windows 에서는 Install-ab326-Windows.bat 으로 실행하세요.'; }

# ----------------------------------------------------------------------------- USB 상태 (sysfs)

# 결과: "모드 시리얼" 한 줄. 모드: stock(순정 Loader) / reader(RAM reader) / fastboot / maskrom / other / none / many
usb_state() {
    local d vid pid product serial found=0 line=''
    LAST_USB='-'
    for d in "$SYSFS_USB"/*; do
        [ -f "$d/idVendor" ] || continue
        vid="$(cat "$d/idVendor" 2> /dev/null)"; pid="$(cat "$d/idProduct" 2> /dev/null)"
        case "$vid:$pid" in 2207:330c|18d1:d00d) ;; *) continue ;; esac
        # 가이드 스크립트처럼 앞뒤 공백·NUL 을 떼고 비교한다. RAM reader 의 제품 문자열은 끝에 공백이 붙어 있다
        # ("PLF00 RAM backup   ", build_ab326_ram_reader.py).
        product="$(tr -d '\000\r' < "$d/product" 2> /dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        serial="$(tr -d '\000\r' < "$d/serial" 2> /dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        found=$((found + 1))
        LAST_USB="$vid:$pid product=\"$product\" serial=$serial bcdDevice=$(cat "$d/bcdDevice" 2> /dev/null || true)"
        if [ "$vid:$pid" = 18d1:d00d ]; then line="fastboot $serial"
        elif [ "$product" = 'USB download gadget' ]; then line="stock $serial"
        elif [ "$product" = 'PLF00 RAM backup' ]; then line="reader $serial"
        elif [ -z "$product" ]; then line="maskrom $serial"
        else line="other $serial"
        fi
    done
    if [ "$found" -eq 0 ]; then echo 'none -'; elif [ "$found" -gt 1 ]; then echo 'many -'; else echo "$line"; fi
}

# 원하는 모드가 될 때까지 기다린다. $1 = stock|reader
wait_mode() {
    local want="$1" waited=0 state mode last=''
    while true; do
        state="$(usb_state)"; mode="${state%% *}"
        [ "$mode" = "$want" ] && { DEVICE_SERIAL="${state#* }"; return 0; }
        if [ "$mode" != "$last" ]; then
            case "$mode" in
                none) color "$c_dim" '  기기를 기다리는 중... (그만두려면 Ctrl+C)' ;;
                many) warn 'Rockchip 기기가 두 대 이상 보입니다. 토스 프론트 한 대만 연결하세요.' ;;
                maskrom) warn 'MaskROM 으로 잡혔습니다. ab326 은 MaskROM 경로(패드 쇼트)를 쓰면 안 됩니다. 전원과 USB 를 모두 뽑고 위의 방법(초기화 버튼 + 전원 버튼)으로 다시 하세요.' ;;
                stock) [ "$want" = reader ] && warn '순정 Loader 로 잡혔습니다. RAM reader 상태가 아닙니다.' ;;
                fastboot) color "$c_dim" '  Fastboot 모드 (RAM reader 로 넘어가는 중일 수 있습니다)' ;;
                other) warn "알 수 없는 Rockchip 모드입니다 ($LAST_USB). 이 줄을 그대로 알려 주세요. 기기에는 아무것도 쓰지 않았습니다." ;;
            esac
            last="$mode"
        fi
        sleep "$POLL"; waited=$((waited + POLL))
        [ "$waited" -ge "$WAIT_LIMIT" ] && return 1
    done
}

show_entry_guide() {
    say ''
    color "$c_bold" '  [PLF00WH ab326] 순정 Loader 로 연결하기 (가이드 5-B) — 패드 쇼트는 하지 않습니다'
    say '   1. 전원선(USB-C)과 micro-USB 를 모두 뽑고, 초록불이 꺼진 뒤 5초 기다립니다.'
    say '   2. 아래쪽 덮개 안의 micro-USB(5핀)를 PC 에, USB-C 를 전원 어댑터에 꽂습니다. (아직 켜지 않음)'
    say '   3. 덮개 안의 "초기화 버튼" 을 누른 채로, 전원 버튼을 누릅니다.'
    say '   4. 초록불이 켜지고 화면이 까만 채로 있으면 두 버튼을 놓습니다.'
    warn '화면에 "지우는 중" 이 뜨면 즉시 멈추세요. 같은 버튼 조합을 반복하지 마세요. (공장 초기화가 시작된 것)'
    say '   PC 에 "USB download gadget" 이 잡히면 이 프로그램이 알아서 다음으로 넘어갑니다.'
}

# ----------------------------------------------------------------------------- 1~4단계: 준비 (기기 없이)

deps_present() {
    local c
    for c in python3 git curl jq unzip clang ld.lld llvm-objcopy e2fsck debugfs cmp dd sha256sum make; do
        command -v "$c" > /dev/null 2>&1 || return 1
    done
    python3 -c 'import usb.core' 2> /dev/null
}

step_deps() {
    title '1단계: 필요한 프로그램 설치 (apt)'
    [ -n "$SKIP_DEPS" ] && { ok '  (시험: 건너뜀)'; return; }
    if deps_present; then ok '  이미 모두 설치돼 있습니다.'; return; fi
    export DEBIAN_FRONTEND=noninteractive
    run apt-get update -qq || die 'apt-get update 실패. 인터넷 연결을 확인하세요.'
    # shellcheck disable=SC2086
    run apt-get install -y -qq $APT_PACKAGES || die '필요한 패키지를 설치하지 못했습니다.'
    command -v ld.lld > /dev/null && command -v llvm-objcopy > /dev/null || die 'lld/llvm-objcopy 가 없습니다.'
    ok '  준비됨'
}

# 가이드 3절의 추출 코드를 그대로 쓴다 (38개 파일, 파일마다 SHA-256 확인)
step_guide() {
    title '2단계: 가이드 원문과 설치 코드 받기 (고정 버전)'
    [ -n "$SKIP_GUIDE" ] && { ok '  (시험: 건너뜀)'; return; }
    if [ -f "$PLF/.extracted-$GUIDE_COMMIT" ]; then ok "  이미 준비됨 ($PLF)"; return; fi
    # $PLF 안에는 원본 백업(debian/stock)·설치 계획(android/out)·RAM reader 가 있다. 지우지 않고,
    # 새 폴더에 꺼낸 뒤 코드 파일만 덮어쓴다.
    rm -rf "$BASE/guide" "$BASE/plf-tools.new"
    run git clone -q "$GUIDE_REPO" "$BASE/guide" || die '가이드를 받지 못했습니다.'
    run git -C "$BASE/guide" checkout -q "$GUIDE_COMMIT" || die '가이드의 고정 버전을 찾지 못했습니다.'
    [ "$(sha256 "$BASE/guide/$GUIDE_FILE")" = "$GUIDE_SHA" ] || die '가이드 원문의 SHA-256 이 다릅니다.'
    (cd "$BASE" && mkdir -p extract-tmp && cd extract-tmp && rm -rf plf-tools && "$PY" - "$BASE/guide/$GUIDE_FILE" << 'PY'
import hashlib, re, sys
from pathlib import Path, PurePosixPath
text = Path(sys.argv[1]).read_text(encoding='utf-8')
pattern = r'<!-- plf-file:([^\n]+) sha256:([0-9a-f]{64}) -->\n```[^\n]*\n(.*?)\n```\n'
files = {}
for name, expected, body in re.findall(pattern, text, re.S):
    p = PurePosixPath(name)
    if p.is_absolute() or '..' in p.parts or p.parts[0] not in ('android', 'debian', 'qualcomm') or name in files:
        raise SystemExit('Invalid or duplicated path: ' + name)
    data = (body + '\n').encode('utf-8')
    if hashlib.sha256(data).hexdigest() != expected:
        raise SystemExit('Code hash mismatch: ' + name)
    files[name] = data
if len(files) != 38:
    raise SystemExit('Expected 38 source/config files; download the complete Raw document')
root = Path('plf-tools')
root.mkdir(mode=0o700)
for name, data in files.items():
    target = root/name
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open('xb') as stream:
        stream.write(data)
print('Saved', len(files), 'source/config files under', root)
PY
    ) || die '가이드에서 설치 코드를 꺼내지 못했습니다 (해시 불일치 가능).'
    mkdir -p "$PLF"
    cp -r "$BASE/extract-tmp/plf-tools/." "$PLF/" || die '설치 코드를 복사하지 못했습니다.'
    rm -rf "$BASE/extract-tmp"
    touch "$PLF/.extracted-$GUIDE_COMMIT"
    ok "  38개 파일 추출·해시 확인 완료"
}

step_tools() {
    title '3단계: rkdeveloptool 빌드, mkbootimg 받기 (가이드 3절)'
    [ -n "$SKIP_TOOLS" ] && { ok '  (시험: 건너뜀)'; return; }
    mkdir -p "$DEB/tools" "$DEB/stock" "$DEB/out" "$DEB/logs"
    if [ ! -x "$DEB/tools/rkdeveloptool/rkdeveloptool" ]; then
        rm -rf "$DEB/tools/rkdeveloptool"
        run git clone -q "$RKDEV_REPO" "$DEB/tools/rkdeveloptool" || die 'rkdeveloptool 을 받지 못했습니다.'
        run git -C "$DEB/tools/rkdeveloptool" checkout -q "$RKDEV_COMMIT" || die 'rkdeveloptool 고정 버전이 없습니다.'
        (cd "$DEB/tools/rkdeveloptool" && run ./autogen.sh > /dev/null && run ./configure > /dev/null && run make -s) ||
            die 'rkdeveloptool 빌드 실패'
    fi
    if [ ! -f "$DEB/tools/mkbootimg/mkbootimg.py" ]; then
        rm -rf "$DEB/tools/mkbootimg"
        run git clone -q "$MKBOOTIMG_REPO" "$DEB/tools/mkbootimg" || die 'mkbootimg 를 받지 못했습니다.'
        run git -C "$DEB/tools/mkbootimg" checkout -q "$MKBOOTIMG_COMMIT" || die 'mkbootimg 고정 버전이 없습니다.'
    fi
    ok '  준비됨'
}

fetch_checked() {   # $1 주소 $2 저장 경로 $3 SHA-256
    if [ -f "$2" ] && [ "$(sha256 "$2")" = "$3" ]; then ok "  이미 받음: $(basename "$2")"; return 0; fi
    say "  받는 중: $(basename "$2")"
    run curl -fL --retry 3 --progress-bar "$1" -o "$2.part" || die "받지 못했습니다: $1"
    [ "$(sha256 "$2.part")" = "$3" ] || { rm -f "$2.part"; die "받은 파일의 SHA-256 이 다릅니다: $(basename "$2")"; }
    mv -f "$2.part" "$2"
}

step_downloads() {
    title '4단계: Android 15 GSI·Alpine·AOSP 호스트 도구 받기 (가이드 8-2, 기기 연결 전에 미리)'
    [ -n "$SKIP_DOWNLOADS" ] && { ok '  (시험: 건너뜀)'; return; }
    mkdir -p "$AND/downloads" "$AND/tools" "$AND/out"
    fetch_checked "$GSI_URL" "$AND/downloads/android15-gms.zip" "$GSI_ZIP_SHA"
    if [ ! -f "$AND/downloads/google-15/system.img" ] || [ "$(sha256 "$AND/downloads/google-15/system.img")" != "$GSI_SYSTEM_SHA" ]; then
        rm -rf "$AND/downloads/google-15"
        run unzip -q "$AND/downloads/android15-gms.zip" -d "$AND/downloads/google-15" || die 'GSI 압축을 풀지 못했습니다.'
        [ "$(sha256 "$AND/downloads/google-15/system.img")" = "$GSI_SYSTEM_SHA" ] || die 'system.img 해시가 가이드와 다릅니다.'
    fi
    fetch_checked "$ALPINE_URL" "$AND/downloads/alpine.tar.gz" "$ALPINE_SHA"
    if [ ! -f "$AND/tools/aosp/.complete" ]; then
        rm -rf "$AND/tools/aosp"
        (cd "$AND" && run "$PY" build_android15.py fetch-tools --output tools/aosp) || die 'AOSP 호스트 도구(lpmake 등)를 받지 못했습니다.'
        touch "$AND/tools/aosp/.complete"
    fi
    ok '  준비됨'
}

# ----------------------------------------------------------------------------- 5단계: 순정 Loader → RAM reader (5-B)

rk_read() {   # 가이드 3절의 rk_read 와 같다: 새 파일에만 읽는다
    [ "$#" -eq 3 ] || return 1
    [ ! -L "$3" ] || return 1
    : > "$3" || return 1
    run "$RK" rl "$1" "$2" "$3" > /dev/null
}

confirm_serial() {   # 기기 시리얼을 라벨과 대조하고 저장한다 (가이드 3절: 라벨의 일련번호를 직접 입력)
    local saved="$BASE/serial" typed
    if [ -f "$saved" ]; then
        [ "$(cat "$saved")" = "$DEVICE_SERIAL" ] || die "연결된 기기 시리얼($DEVICE_SERIAL)이 처음 백업한 기기($(cat "$saved"))와 다릅니다. 한 대씩만 작업하세요."
        return
    fi
    say ''
    while true; do
        ask '  기기 아래 라벨에 적힌 일련번호(S/N)를 그대로 입력하세요'
        typed="$(printf '%s' "$REPLY" | tr -d ' ' | tr '[:lower:]' '[:upper:]')"
        [ "$typed" = "$(printf '%s' "$DEVICE_SERIAL" | tr '[:lower:]' '[:upper:]')" ] && break
        warn "입력한 값($REPLY)이 USB 로 읽은 시리얼과 다릅니다. 라벨을 다시 확인하세요."
        ask_yes_no '  다시 입력할까요?' y || die '라벨과 USB 시리얼이 달라 멈춥니다. 다른 기기가 연결된 것은 아닌지 확인하세요.'
    done
    ok '  라벨 일련번호 확인'
    printf '%s\n' "$DEVICE_SERIAL" > "$saved"
}

# 가장 최근 RAM reader 진입 기록에 원하는 사건이 있는지. $1 = reader_verified | reader_ready_for_restore
latest_entry_has() {
    local latest
    latest="$(ls -d "$DEB"/out/reader-entry-* 2> /dev/null | sort | tail -n 1)"
    [ -n "$latest" ] && grep -q "\"$1\"" "$latest/events.json" 2> /dev/null
}

prefix_ok() {   # 앞 32 MiB 두 파일이 온전하고 같은지
    [ -f "$1" ] && [ -f "$2" ] && [ "$(stat -c %s "$1")" -eq 33554432 ] && [ "$(stat -c %s "$2")" -eq 33554432 ] && cmp -s "$1" "$2"
}

# $1 = install|restore.  성공하면 기기는 RAM reader("PLF00 RAM backup") 상태다.
enter_reader() {
    local purpose="$1" state prefix_a prefix_b entry stamp
    state="$(usb_state)"
    if [ "${state%% *}" = reader ]; then
        DEVICE_SERIAL="${state#* }"; confirm_serial
        # 진입 스크립트는 RAM reader 로 바뀐 뒤에도 misc 복원·U-Boot·boot 검사를 한다. 그 검사가 끝까지 통과한
        # 기록이 있을 때만 건너뛴다 (가이드 5-B: reader_verified 필수).
        if latest_entry_has reader_verified || { [ "$purpose" = restore ] && latest_entry_has reader_ready_for_restore; }; then
            ok '  이미 RAM reader 상태이고, 마지막 진입 검사가 통과했습니다. 진입 단계를 건너뜁니다.'; return
        fi
        die 'RAM reader 상태이지만 마지막 진입 검사(reader_verified)가 끝까지 통과한 기록이 없습니다. 전원선과 USB 를 모두 뽑고 5초 뒤 다시 실행해 처음부터 들어가세요.'
    fi
    show_entry_guide
    wait_mode stock || die '순정 Loader 를 찾지 못했습니다. 전원과 USB 를 모두 뽑고 처음부터 다시 하세요.'
    ok "  순정 Loader 연결됨"
    confirm_serial
    stamp="$(date +%Y%m%d-%H%M%S)"
    if [ "$purpose" = install ]; then
        prefix_a="$DEB/stock/prefix-a.img"; prefix_b="$DEB/stock/prefix-b.img"
    else
        # 가이드 11-2: 설치 뒤 상태 검사에 예전 순정 prefix 를 쓰지 않는다. 새 파일 두 개로 읽는다.
        prefix_a="$AND/out/restore-prefix-$stamp-a.img"; prefix_b="$AND/out/restore-prefix-$stamp-b.img"
    fi
    # 설치용 prefix 는 두 파일이 온전하고 같을 때만 다시 쓴다. 아니면 지우고 새로 두 번 읽는다.
    if [ "$purpose" = restore ] || ! prefix_ok "$prefix_a" "$prefix_b"; then
        say '  앞 32 MiB 를 두 번 읽어 대조합니다 (읽기만 함)...'
        rm -f "$prefix_a" "$prefix_b"
        if ! rk_read 0 65536 "$prefix_a" || ! rk_read 0 65536 "$prefix_b"; then
            rm -f "$prefix_a" "$prefix_b"; die '앞부분을 읽지 못했습니다. 전원과 USB 를 모두 뽑고 다시 하세요.'
        fi
        prefix_ok "$prefix_a" "$prefix_b" || { rm -f "$prefix_a" "$prefix_b"; die '두 번 읽은 앞부분이 32 MiB 가 아니거나 서로 다릅니다. 케이블·포트를 바꿔 다시 하세요.'; }
    fi
    # 추가 안전 검사: U-Boot 가 ab326 원본인지 (8 MiB 위치, 4 MiB)
    local uboot_sha
    uboot_sha="$(dd if="$prefix_a" bs=1M skip=8 count=4 status=none | sha256sum | cut -d' ' -f1)"
    if [ "$uboot_sha" != "$UBOOT_AB326" ]; then
        say "  U-Boot SHA-256: $uboot_sha"
        die '이 기기의 U-Boot 가 ab326 원본과 다릅니다. ab326 이 아니거나 이미 바뀐 기기입니다. 아무것도 쓰지 않았습니다.'
    fi
    ok '  U-Boot 가 ab326 원본과 일치합니다.'

    if [ ! -f "$DEB/out/reader/RAM_ONLY_reader.uimg" ]; then
        [ "$purpose" = install ] || die 'RAM reader 이미지가 없습니다.'
        say '  RAM reader 이미지 만들기 (PC 에서만, 기기에 쓰지 않음)...'
        rm -rf "$DEB/out/reader"
        (cd "$DEB" && run "$PY" build_ab326_ram_reader.py --prefix "$prefix_a" --output out/reader) ||
            die 'RAM reader 를 만들지 못했습니다 (기기가 ab326 원본이 아니면 여기서 멈춥니다). 기기에는 아무것도 쓰지 않았습니다.'
    fi

    entry="$DEB/out/reader-entry-$stamp"
    say '  RAM reader 로 들어갑니다. (misc 512바이트에 1회용 Fastboot 요청을 썼다가 원래대로 돌아오는지 확인합니다. 가이드 5-B)'
    local extra=()
    [ "$purpose" = restore ] && extra=(--recovery-only)
    (cd "$DEB" && run "$PY" enter_ab326_ram_reader.py --rk "$RK" --serial "$DEVICE_SERIAL" \
        --prefix "$prefix_a" --reader "$DEB/out/reader/RAM_ONLY_reader.uimg" \
        --output "$entry" "${extra[@]}" --execute) || {
        say ''
        if grep -q 'misc-fastboot.bin' "$entry/events.json" 2> /dev/null; then
            warn 'misc 에 1회용 Fastboot 요청을 쓴 뒤에 멈췄습니다. 이 기기의 U-Boot 는 부팅할 때 이 요청을 지우는 것으로 보이지만(첫 실행 기록), 확실하지 않습니다.'
            warn '전원을 껐다 켜면 토스 화면 대신 Fastboot 화면(검은 화면)이 한 번 뜰 수 있습니다. 그때는 다시 한 번 껐다 켜면 됩니다.'
            warn "다음 실행이 'Existing boot request' 로 멈추면 그 상태를 알려 주세요. 기록: $entry/events.json"
        else
            warn "misc 를 쓰기 전에 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다. 기록: $entry/events.json"
        fi
        die 'RAM reader 진입 실패'
    }
    wait_mode reader || die 'RAM reader 상태가 확인되지 않습니다.'
    if [ "$purpose" = install ]; then
        grep -q '"reader_verified"' "$entry/events.json" 2> /dev/null || die 'RAM reader 검증 기록(reader_verified)이 없습니다.'
    else
        grep -q '"reader_ready_for_restore"' "$entry/events.json" 2> /dev/null || die 'RAM reader 복원 준비 기록(reader_ready_for_restore)이 없습니다.'
    fi
    ok '  RAM reader 상태 ("PLF00 RAM backup") 확인'
}

# ----------------------------------------------------------------------------- 6단계: 전체 백업 (6절)

host_free_gb() {   # WSL 이면 실제 Windows 드라이브(/mnt/c 등) 여유 공간, 아니면 작업 폴더의 여유 공간 (GB)
    local target="$1"
    if [ -d "$(dirname "$WIN_COPY")" ]; then target="$(dirname "$WIN_COPY")"; elif [ -d /mnt/c ]; then target=/mnt/c; fi
    df -Pk "$target" 2> /dev/null | awk 'NR==2{print int($4/1024/1024)}'
}

need_space() {   # $1 = 필요한 GB, $2 = 무엇을 위해
    local free
    free="$(host_free_gb "$BASE")"
    [ -z "$free" ] && return 0
    [ "$free" -ge "$1" ] || die "디스크 여유 공간이 부족합니다 ($2 에 약 $1 GB 필요, 남은 공간 $free GB). 공간을 비운 뒤 다시 실행하세요."
}

backup_stamp() {   # 백업 파일이 바뀌었는지 알아보는 표시: 해시 파일 내용 + 크기 + 수정 시각
    printf '%s %s\n' "$(cat "$DEB/stock/emmc.sha256" 2> /dev/null)" "$(stat -c '%s %Y' "$DEB/stock/emmc.img" 2> /dev/null)"
}

step_backup() {
    title '6단계: 16 GB 전체 백업 (조각마다 두 번 읽어 대조, 약 1시간)'
    local stock="$DEB/stock" start count total n=0 chunks
    if [ -f "$stock/emmc.sha256" ] && [ -f "$BASE/backup-verified" ] && [ "$(cat "$BASE/backup-verified")" = "$(backup_stamp)" ]; then
        ok '  이미 완료된 전체 백업이 있습니다 (지난번에 확인한 뒤 바뀌지 않음).'; return
    fi
    [ -f "$stock/emmc.sha256" ] && say '  이미 받은 백업이 있습니다. 손상되지 않았는지 확인하는 중입니다 (3~5분, 화면이 멈춘 것처럼 보입니다)...'
    if [ -f "$stock/emmc.sha256" ] && (cd "$stock" && sha256sum -c --status emmc.sha256 2> /dev/null); then
        backup_stamp > "$BASE/backup-verified"
        ok '  이미 완료된 전체 백업이 있습니다 (SHA-256 재확인 통과).'; return
    fi
    need_space 30 '백업과 설치 이미지'
    rm -f "$stock/emmc.img" "$stock/emmc.sha256" "$stock/chunk-a.bin" "$stock/chunk-b.bin" "$stock/gpt-primary.bin"
    rk_read 0 64 "$stock/gpt-primary.bin" || die 'GPT 를 읽지 못했습니다.'
    (cd "$DEB" && "$PY" plf_image.py gpt stock/gpt-primary.bin > stock/layout.json) || die 'GPT 를 해석하지 못했습니다.'
    total="$(jq -er .total_sectors "$stock/layout.json")" || die 'GPT 정보가 없습니다.'
    [ "$total" -eq "$TOTAL_SECTORS" ] || die "eMMC 크기가 가이드와 다릅니다 ($total 섹터)."
    chunks=$(((total + CHUNK - 1) / CHUNK))
    say "  ${chunks}개 조각을 하나씩 두 번 읽어 비교합니다. PC 가 절전 모드에 들어가지 않게 해 주세요."
    : > "$stock/emmc.img"
    for ((start = 0; start < total; start += CHUNK)); do
        n=$((n + 1))
        count=$((total - start)); [ "$count" -le "$CHUNK" ] || count=$CHUNK
        printf '  조각 %2d/%d  %3d%%  (첫 번째 읽기)  \r' "$n" "$chunks" $((start * 100 / total))
        rk_read "$start" "$count" "$stock/chunk-a.bin" || die "읽기 실패 (섹터 $start). 기기가 RAM reader 상태인지 확인하고 다시 실행하면 처음부터 다시 받습니다."
        printf '  조각 %2d/%d  %3d%%  (두 번째 읽기)  \r' "$n" "$chunks" $((start * 100 / total))
        rk_read "$start" "$count" "$stock/chunk-b.bin" || die "읽기 실패 (섹터 $start). 기기가 RAM reader 상태인지 확인하고 다시 실행하면 처음부터 다시 받습니다."
        [ "$(stat -c %s "$stock/chunk-a.bin")" -eq $((count * 512)) ] && [ "$(stat -c %s "$stock/chunk-b.bin")" -eq $((count * 512)) ] ||
            die "읽은 크기가 다릅니다 (섹터 $start)."
        cmp -s "$stock/chunk-a.bin" "$stock/chunk-b.bin" || die "두 번 읽은 내용이 다릅니다 (섹터 $start). 케이블·포트를 확인하세요."
        cat "$stock/chunk-a.bin" >> "$stock/emmc.img"
    done
    rm -f "$stock/chunk-a.bin" "$stock/chunk-b.bin"
    printf '  조각 %2d/%d  100%%                          \n' "$chunks" "$chunks"
    (cd "$DEB" && "$PY" plf_image.py gpt stock/emmc.img > stock/layout-verified.json) || die '백업 검사 실패'
    [ "$(jq -r .full_image_and_both_gpts_verified "$stock/layout-verified.json")" = true ] ||
        die '백업의 양쪽 GPT 검사가 통과하지 못했습니다 (0xCC 채움 등). 백업을 쓰면 안 됩니다.'
    (cd "$stock" && sha256sum emmc.img > emmc.sha256)
    backup_stamp > "$BASE/backup-verified"
    ok "  전체 백업 완료: $stock/emmc.img"
}

# 원본 백업을 Windows 쪽에도 보관한다. (WSL 안의 파일이 지워져도 원본을 잃지 않도록. 복원은 WSL 안의 파일로 한다.)
copy_backup_to_windows() {
    [ -d /mnt/c ] || return 0
    [ -n "${PLF_NO_WIN_COPY:-}" ] && return 0
    if [ -f "$WIN_COPY/emmc.sha256" ]; then
        if [ -f "$BASE/win-copy-verified" ]; then
            [ -f "$PLAN" ] && cp -f "$PLAN" "$WIN_COPY/" 2> /dev/null
            return 0
        fi
        say "  Windows 쪽 사본($WIN_COPY)을 확인하는 중입니다 (5~15분, 화면이 멈춘 것처럼 보입니다)..."
        if (cd "$WIN_COPY" && sha256sum -c --status emmc.sha256 2> /dev/null); then
            touch "$BASE/win-copy-verified"; ok '  Windows 쪽 사본 확인 완료'
            [ -f "$PLAN" ] && cp -f "$PLAN" "$WIN_COPY/" 2> /dev/null
            return 0
        fi
        warn 'Windows 쪽 사본이 온전하지 않습니다.'
    fi
    say ''
    say "  원본 백업을 Windows 쪽($WIN_COPY)에도 한 부 보관할 수 있습니다 (약 16 GB, 몇 분)."
    say '  WSL 안의 백업이 지워지는 사고에 대비한 보관용입니다. 기기 시리얼·보안 데이터가 들어 있으니 남에게 주지 마세요.'
    ask_yes_no '  보관해 둘까요?' y || return 0
    local free; free="$(host_free_gb "$BASE")"
    if [ -n "$free" ] && [ "$free" -lt 20 ]; then warn "Windows 드라이브 여유 공간이 부족해($free GB) 보관을 건너뜁니다."; return 0; fi
    if mkdir -p "$WIN_COPY" && cp -f "$DEB/stock/emmc.img" "$DEB/stock/emmc.sha256" "$DEB/stock/prefix-a.img" "$DEB/stock/prefix-b.img" "$BASE/serial" "$WIN_COPY/" &&
        (cd "$WIN_COPY" && sha256sum -c --status emmc.sha256); then
        touch "$BASE/win-copy-verified"; ok "  보관·확인 완료: $WIN_COPY"
    else
        warn 'Windows 쪽 보관에 실패했습니다. WSL 안의 백업은 그대로 있습니다.'
    fi
}

# ----------------------------------------------------------------------------- 7단계: 설치 이미지 (8-3)

PLAN="$AND/out/android15-ab326/install-plan.json"
APPLY_MARK="$BASE/apply-started"
DONE_MARK="$BASE/installed"
INSPECT="${PLF_INSPECT:-$(dirname "$(readlink -f "$0")")/inspect_backup.py}"
OWN_BOOT_MARK="$BASE/own-boot-accepted"      # 사용자가 '이 기기 자신의 boot 구성요소 사용' 에 동의한 기록 (boot 해시)
BUILDER='build_android15_ab326.py'

# 백업을 가이드 고정값과 비교한다 (읽기만 함). 막히는 이유를 이미지 만들기 전에 알려 준다.
step_inspect() {
    title '7단계 준비: 백업을 가이드가 검증한 ab326 과 비교 (PC 파일만 읽음, 몇 분)'
    [ -f "$INSPECT" ] || { warn "검사 프로그램이 없습니다: $INSPECT (건너뜀)"; return 0; }
    local code
    if [ -f "$BASE/inspect.json" ] && [ -f "$BASE/inspect-result" ] && [ "$(sed -n 2,\$p "$BASE/inspect-result")" = "$(backup_stamp)" ]; then
        code="$(head -n 1 "$BASE/inspect-result")"
        ok "  같은 백업으로 이미 검사했습니다 (결과 코드 $code). 다시 검사하지 않습니다."
    else
        "$PY" "$INSPECT" "$PLF" "$DEB/stock/emmc.img" "$BASE/inspect.json"
        code=$?
        case "$code" in 0|2|3|4) { echo "$code"; backup_stamp; } > "$BASE/inspect-result" ;; esac
    fi
    case $code in
        0) ok '  모든 고정값이 가이드와 같습니다.' ;;
        2)
            say ''
            warn 'boot 영역의 남는 공간(채움값)만 가이드와 다르고, 실제 내용(커널·ramdisk)과 나머지 펌웨어는 같습니다.'
            warn '가이드의 이미지 생성기는 boot 영역 전체 해시가 정확히 같을 때만 진행하므로 여기서 멈춥니다. 기기에는 아무것도 쓰지 않았습니다.'
            say "  위 결과를 그대로 알려 주세요. (자세한 기록: $BASE/inspect.json)"
            die '이미지 생성 전 확인 필요 (boot 채움값만 다름)'
            ;;
        4) accept_own_boot ;;
        3) die "가이드가 검증한 ab326 과 다른 펌웨어 부분이 있습니다. 이대로 진행하면 안 됩니다. 위 결과를 그대로 알려 주세요. (기록: $BASE/inspect.json)" ;;
        *) die '백업 검사 중 오류가 났습니다. 위 메시지를 알려 주세요.' ;;
    esac
}

# 커널·U-Boot·vbmeta·Trust·vendor·odm 은 가이드와 같고 boot 안의 ramdisk·자원·dtb 만 다를 때.
# 가이드 생성기는 boot 영역 전체 해시를 고정해 두었으므로, 그 한 줄만 이 기기 값으로 바꾼 사본을 쓴다.
# 커널 해시·커널 패치 자리·fstab 검사 등 나머지 모든 검사는 그대로 남는다.
accept_own_boot() {
    local sha
    sha="$(jq -r '.boot_partition_sha256 // empty' "$BASE/inspect.json" 2> /dev/null)"
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || die '검사 결과에서 boot 해시를 읽지 못했습니다.'
    if [ -f "$OWN_BOOT_MARK" ] && [ "$(cat "$OWN_BOOT_MARK")" = "$sha" ]; then
        ok '  이 기기 자신의 boot 구성요소를 쓰기로 이미 동의하셨습니다.'
    else
        say ''
        color "$c_bold" '  확인이 필요합니다'
        say '   - 커널과 나머지 펌웨어(U-Boot·vbmeta·Trust·vendor·odm)는 가이드 작성자가 검증한 기기와 같습니다.'
        say '   - boot 안의 ramdisk(초기 시작 파일)·로고 자원·dtb(하드웨어 설정) 중 일부만 다릅니다.'
        say '     설치 이미지에는 이 부분을 이 기기 자신의 것으로 그대로 씁니다.'
        warn '이 조합(이 기기의 ramdisk + Android 15)은 아직 아무도 실기에서 시험하지 않았습니다. 부팅되지 않을 수 있습니다.'
        say '   - 부팅되지 않아도 U-Boot·Trust·vbmeta 는 건드리지 않으므로, 초기화 버튼 + 전원으로 다시 들어가'
        say '     Restore-ab326-Windows.bat 으로 원본 백업을 되돌리는 길이 남습니다. (복원도 가이드에서 실기 미검증)'
        confirm_explicit '  위 내용을 이해했고 진행할까요?' || die '진행하지 않기로 하셨습니다. 기기에는 아무것도 쓰지 않았습니다.'
        printf '%s\n' "$sha" > "$OWN_BOOT_MARK"
    fi
    # 생성기 사본: ① boot 고정값 한 줄을 이 기기 값으로, ② boot 를 해석하기 직전에 boot 머리말 글자 칸
    # (name·cmdline·extra_cmdline)의 끝 표시(0) 뒤 쓰레기 값을 0 으로 지우는 몇 줄을 넣는다.
    # 이 기기의 boot 머리말에는 끝 표시 뒤에 쓰레기 값이 있어 구글 unpack_bootimg 가 읽다가 멈춘다.
    # U-Boot 는 끝 표시까지만 읽으므로 부팅에 영향이 없다. 원본 백업은 건드리지 않는다.
    local src="$AND/build_android15_ab326.py" dst="$AND/build_android15_ab326_ownboot.py"
    "$PY" - "$src" "$dst" "$sha" << 'PY' || die '가이드 생성기 사본을 만들지 못했습니다 (예상한 줄이 없음).'
import sys
src, dst, sha = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(src, encoding='utf-8').read()
pin = "    'boot': '184d6285bc53ca1ff854d9b6722fa359cb1de04bb377ef020771f87afb110d51',\n"
call = "    b.build_boot(args, out)\n"
if text.count(pin) != 1 or text.count(call) != 1:
    sys.exit(1)
clean = (
    "    # [설치 프로그램 추가] boot 머리말 글자 칸의 끝 표시(0) 뒤 쓰레기 값을 0 으로 (원본 백업은 그대로)\n"
    "    _p = out / 'boot-stock.img'\n"
    "    _h = bytearray(_p.read_bytes())\n"
    "    _n = 0\n"
    "    for _o, _l in ((48, 16), (64, 512), (608, 1024)):\n"
    "        _i = bytes(_h[_o:_o + _l]).find(b'\\0')\n"
    "        if _i >= 0:\n"
    "            _n += sum(1 for _x in _h[_o + _i:_o + _l] if _x)\n"
    "            _h[_o + _i:_o + _l] = bytes(_l - _i)\n"
    "    _p.write_bytes(bytes(_h))\n"
    "    print('boot 머리말 글자 칸 끝 뒤의 쓰레기 값', _n, '바이트를 0 으로 정리했습니다', flush=True)\n"
)
text = text.replace(pin, "    'boot': '%s',\n" % sha).replace(call, clean + call)
open(dst, 'w', encoding='utf-8').write(text)
PY
    BUILDER='build_android15_ab326_ownboot.py'
    ok "  boot 고정값만 이 기기 값으로 바꾼 생성기 사본을 씁니다 ($BUILDER)."
}

step_build() {
    title '7단계: 이 기기 전용 Android 15 이미지 만들기 (기기에 쓰지 않음)'
    if [ -f "$PLAN" ]; then ok '  이미 만든 이미지가 있습니다.'; return; fi
    local out="$AND/out/android15-ab326"
    # 가이드 8-3: 실패한 출력 디렉터리 사용 금지 → 옆으로 치운다
    [ -e "$out" ] && mv "$out" "$out.failed-$(date +%Y%m%d-%H%M%S)"
    need_space 10 '설치 이미지'
    local backup_sha
    backup_sha="$(cut -d' ' -f1 "$DEB/stock/emmc.sha256")"
    say '  가이드 기본 구성과 다른 점: Google 백업 복원 앱(9-2절)은 넣지 않습니다. 이 앱은 Android 15 가 설치된 기기에서만 꺼낼 수 있습니다.'
    (cd "$AND" && run "$PY" "$BUILDER" \
        --backup "$DEB/stock/emmc.img" --backup-sha256 "$backup_sha" \
        --serial "$(cat "$BASE/serial")" --gsi-dir downloads/google-15 \
        --alpine downloads/alpine.tar.gz --mkbootimg "$DEB/tools/mkbootimg" \
        --host-tools tools/aosp --output out/android15-ab326) ||
        die '이미지를 만들지 못했습니다. 기기 펌웨어가 가이드가 검증한 ab326 과 정확히 같지 않으면 여기서 멈춥니다. 기기에는 아무것도 쓰지 않았습니다.'
    [ -f "$PLAN" ] || die 'install-plan.json 이 만들어지지 않았습니다.'
    ok '  준비됨'
}

# ----------------------------------------------------------------------------- 8단계: check → apply → 재부팅 (8-4)

RESTORE_HINT='복원하려면: Windows 에서는 Restore-ab326-Windows.bat 을 실행하세요. (WSL 안에서는 bash linux.sh restore)'

step_flash() {
    title '8단계: 설치 (check → 확인 → apply → 재부팅)'
    wait_mode reader || die 'RAM reader 상태가 아닙니다.'
    (cd "$AND" && run "$PY" flash_android15_ab326.py check --rk "$RK" --plan "$PLAN") ||
        die 'check 실패: 기기·백업·이미지가 서로 맞지 않습니다. 이번 실행에서는 기기에 아무것도 쓰지 않았습니다.'
    say ''
    color "$c_bold" '  지금부터 기기에 씁니다.'
    say '   - super, userdata, metadata, cache, boot, 양쪽 GPT 를 씁니다. (U-Boot·Trust·vbmeta·misc 는 그대로)'
    say '   - 토스 결제 앱과 기기의 모든 데이터가 지워집니다. 16 MiB 마다 다시 읽어 비교하며, 수십 분 걸릴 수 있습니다.'
    say '   - 진행 중에는 전원·USB 를 건드리지 말고, 이 창을 닫거나 Ctrl+C 를 누르지 마세요. PC 절전도 막아 두세요.'
    confirm_explicit '  기기에 쓰기 시작할까요?' || die '설치 전에 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다.'
    printf '%s\n' "$(date '+%F %T')" > "$APPLY_MARK"
    trap '' INT TERM        # 기록 도중 Ctrl+C 로 조각이 반쯤 써지지 않게 막는다 (자식 프로세스에도 적용)
    (cd "$AND" && run "$PY" flash_android15_ab326.py apply --erase-userdata --rk "$RK" --plan "$PLAN")
    local code=$?
    trap - INT TERM
    if [ "$code" -ne 0 ]; then
        say ''
        color "$c_red" '  기록이 중간에 멈췄습니다. 기기를 재부팅하지 마세요(자동 재부팅 없음).'
        say "  $RESTORE_HINT"
        die 'apply 실패'
    fi
    rm -f "$APPLY_MARK"; printf '%s\n' "$(date '+%F %T')" > "$DONE_MARK"
    say '  모든 기록·비교 성공. 기기를 다시 시작합니다.'
    run "$RK" rd > /dev/null || warn '재부팅 명령이 실패했습니다. 전원선을 뽑았다 다시 꽂으세요.'
    title '완료'
    ok '  첫 부팅은 약 4분 걸립니다(ART 최적화). 토스 로고만 보고 멈췄다고 판단하지 마세요.'
    say '  초기 설정: Wi-Fi → 날짜·시간 자동 → Google 로그인'
    say '  Google 백업 복원 화면에서 오류가 나거나 반복되면(가이드 9-1): 로그인을 건너뛰고 홈에서 Play 스토어로 로그인하세요.'
    warn '이 설치에는 USB 진단 채널(가이드 5-C)이 들어 있습니다. USB 로 PC 에 연결하면 root 셸을 쓸 수 있으니 기기를 남에게 맡길 때 주의하세요.'
}

# ----------------------------------------------------------------------------- 9단계: Play 프로텍트 예외 등록 (GSF ID)
#
# 이 기기는 구글 시험용 GSI 라서 Play 프로텍트 '인증 목록'에 없다. 구글의 예외 등록(google.com/android/uncertified)
# 에는 GSF ID 가 필요한데, Android 14 이후로는 일반 앱이 이 번호를 읽지 못한다.
# 설치에 들어 있는 USB 진단 채널(UID 0 셸)로 기기 안에서 직접 읽는다. 못 읽으면 Find Hub 방법을 안내한다.

FINDHUB_JS='(()=>{const out=[];document.querySelectorAll("script").forEach(s=>{const t=s.text;if(!t.includes("AF_initDataCallback"))return;const i=t.indexOf("data:"),j=t.lastIndexOf(", sideChannel");if(i<0||j<i)return;let d;try{d=JSON.parse(t.slice(i+5,j))}catch(e){return}const walk=a=>{if(!Array.isArray(a))return;const id=a?.[0]?.[0]?.[0];if(id!=null&&/^\d{15,20}$/.test(String(id))&&typeof a[4]==="string")out.push(a[4]+" ("+(a[2]?.[3]||"")+" "+(a[2]?.[2]||"")+") - "+id);a.forEach(walk)};walk(d)});console.log(out.length?[...new Set(out)].join("\n"):"not found: "+[...new Set(document.documentElement.innerHTML.match(/\b\d{17,20}\b/g)||[])].join(", "))})()'

console_shell() {   # $1 = 기기에서 실행할 스크립트 파일. 진단 채널로 보내고 출력을 그대로 낸다
    (cd "$AND" && "$PY" android_console.py --model PLF00WH --serial "$(cat "$BASE/serial")" SHELL --script "$1" --timeout 90) 2>&1
}

win_open() {        # WSL 에서 Windows 기본 브라우저로 연다 (아니면 주소만 보여 준다)
    if command -v cmd.exe > /dev/null 2>&1; then (cd /mnt/c 2> /dev/null; cmd.exe /c start "" "$1" > /dev/null 2>&1) || true
    elif [ -x /mnt/c/Windows/System32/cmd.exe ]; then (cd /mnt/c; /mnt/c/Windows/System32/cmd.exe /c start "" "$1" > /dev/null 2>&1) || true; fi
}

win_clip() {        # Windows 클립보드에 넣는다 (가능할 때만)
    local c=/mnt/c/Windows/System32/clip.exe
    [ -x "$c" ] && printf '%s' "$1" | "$c" 2> /dev/null && return 0
    return 1
}

findhub_help() {
    local f; f="$(dirname "$WIN_COPY")/findhub-gsf.txt"
    { [ -z "${PLF_NO_WIN_COPY:-}" ] && [ -d "$(dirname "$f")" ] && printf '%s\n' "$FINDHUB_JS" > "$f" 2> /dev/null; } || f=''
    say ''
    color "$c_bold" '  PC 연결 없이 GSF ID 를 찾는 방법 (Find Hub, 실기기에서 확인한 방법):'
    say '   1. 기기에 로그인한 구글 계정으로 PC Chrome 에서 google.com/android/find 를 엽니다.'
    say '   2. Ctrl+Shift+J → (경고가 나오면 allow pasting 입력) → 아래 한 줄을 붙여 넣고 Enter.'
    [ -n "$f" ] && say "      (같은 내용을 Windows 의 C:\\tfdeck\\findhub-gsf.txt 에도 저장했습니다)"
    say ''
    say "$FINDHUB_JS"
    say ''
    say '   3. "Google GMS on ARM64" 줄의 19자리 숫자가 이 기기의 GSF ID 입니다.'
}

step_gsf() {
    title '9단계: Play 프로텍트 예외 등록 (GSF ID)'
    say '  이 기기는 구글 시험용 GSI 로 돌아가서 Play 프로텍트 "인증 목록" 에 없습니다.'
    say '  구글의 예외 등록에 이 기기의 GSF ID 를 올리면 구글 앱 · Play 사용 제한이 풀립니다.'
    say '  (등록해도 Play 스토어 정보 화면의 "인증" 표시는 기기에 따라 그대로 "미인증" 일 수 있습니다.)'
    say ''
    say '  준비: 기기가 부팅을 마쳤고, Wi-Fi 연결 + Google 계정 로그인까지 끝났고, 아래쪽 micro-USB 가 PC 에 꽂혀 있어야 합니다.'
    say '        GSF ID 는 Google 로그인 뒤 구글 서버에 한 번 등록(체크인)해야 생깁니다.'
    ask_yes_no '  준비됐으면 y, 이 단계를 건너뛰려면 n' || { findhub_help; return 0; }
    [ -s "$BASE/serial" ] || die '기기 시리얼 기록이 없습니다. 설치를 먼저 하세요.'
    [ -f "$AND/android_console.py" ] || die "진단 채널 도구가 없습니다: $AND/android_console.py"
    local sh="$BASE/gsf-id.sh" out id
    cat > "$sh" <<'SH'
u=$(cmd activity get-current-user 2>/dev/null); [ -n "$u" ] || u=0
echo GSF_TRY_CONTENT
content query --uri content://com.google.android.gsf.gservices --where "name='android_id'" 2>&1 | head -n 5
for f in /data/user/$u/com.google.android.gsf/databases/gservices.db /data/data/com.google.android.gsf/databases/gservices.db; do
  for g in "$f" "$f-wal"; do
    [ -f "$g" ] || continue
    echo "GSF_TRY_DB $g"
    grep -ao 'android_id[0-9]\{6,20\}' "$g" 2>&1 | tail -n 3
  done
done
echo GSF_DONE
SH
    local n=0
    while :; do
        n=$((n + 1))
        say '  기기 안에서 GSF ID 를 읽는 중...'
        out="$(console_shell "$sh")"
        log "gsf 출력(긴 숫자는 가림): $(printf '%s' "$out" | tr '\n' '|' | sed -E 's/[0-9]{6,}/######/g' | cut -c1-600)"
        id="$(printf '%s\n' "$out" | grep -oE 'android_id[^0-9]{0,12}[0-9]{6,20}' | grep -oE '[0-9]{6,20}$' | grep -v '^0$' | tail -n 1)"
        [ -n "$id" ] && break
        if printf '%s' "$out" | grep -q GSF_DONE; then
            warn '진단 채널은 동작했지만 GSF ID 가 아직 없습니다 (체크인 전이거나 읽기가 막혔습니다).'
        else
            warn "진단 채널로 명령을 보내지 못했습니다: $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"
        fi
        [ "$n" -ge 3 ] && break
        say '  Google 로그인 뒤 몇 분 기다렸다가 다시 시도할 수 있습니다.'
        ask_yes_no '  다시 시도할까요?' || break
    done
    if [ -z "$id" ]; then findhub_help; say ''; say '  숫자를 찾으면 google.com/android/uncertified 에 넣고 [등록] 하세요.'; return 0; fi
    local hex; hex="$(printf '%x' "$id" 2> /dev/null || true)"
    say ''
    # 번호는 화면에만 보인다 (기록 파일에는 남기지 않는다)
    printf '%s  이 기기의 GSF ID: %s%s\n' "$c_green" "$id" "$c_reset"
    [ -n "$hex" ] && printf '  (16진수: %s — 등록 페이지는 위 10진수를 넣으면 됩니다)\n' "$hex"
    log 'GSF ID 를 읽었습니다 (번호는 기록하지 않음)'
    win_clip "$id" && ok '  숫자를 Windows 클립보드에 복사했습니다.'
    say ''
    say '  지금 브라우저로 등록 페이지를 엽니다: https://www.google.com/android/uncertified/'
    say '   - 기기에 로그인한 것과 같은 구글 계정으로 로그인 → 숫자 붙여 넣기 → 로봇 확인 → [등록]'
    win_open 'https://www.google.com/android/uncertified/'
    ask_yes_no '  등록을 마쳤으면 y (기기의 Play 스토어 데이터를 지우고 다시 시작합니다), 나중에 하려면 n' || return 0
    local sh2="$BASE/gsf-refresh.sh"
    printf '%s\n' 'pm clear com.android.vending' 'echo PLAY_CLEARED' 'sleep 1' 'svc power reboot' > "$sh2"
    out="$(console_shell "$sh2")"
    if printf '%s' "$out" | grep -q PLAY_CLEARED; then
        ok '  Play 스토어 데이터를 지우고 기기를 다시 시작합니다. (Google 서비스 프레임워크 데이터는 지우지 않습니다 — 지우면 GSF ID 가 바뀝니다)'
    else
        warn '자동으로 지우지 못했습니다. 기기에서 설정 → 앱 → Google Play 스토어 → 저장공간 → 데이터 삭제 후 재부팅하세요.'
    fi
    say '  구글 쪽 반영에는 몇 분~몇 시간 걸릴 수 있습니다. Play 스토어 → 설정 → 정보 → Play 프로텍트 인증에서 확인하세요.'
}

# ----------------------------------------------------------------------------- 복원 (11-2)

do_restore() {
    title '순정으로 되돌리기 (가이드 11-2)'
    warn 'ab326 의 원본 전체 복원은 가이드 작성자도 실기에서 끝까지 확인하지 못한 경로입니다.'
    [ -f "$PLAN" ] || die "install-plan.json 이 없습니다: $PLAN"
    { [ -f "$DEB/stock/emmc.sha256" ] && (cd "$DEB/stock" && sha256sum -c --status emmc.sha256); } || die '원본 전체 백업이 없거나 손상됐습니다.'
    [ -f "$DEB/out/reader/RAM_ONLY_reader.uimg" ] || die 'RAM reader 이미지가 없습니다.'
    enter_reader restore
    say ''
    color "$c_bold" '  원본 백업을 다시 씁니다 (userdata, super, metadata, cache, boot, 양쪽 GPT).'
    say '   - 진행 중에는 전원·USB 를 건드리지 말고, 이 창을 닫거나 Ctrl+C 를 누르지 마세요.'
    confirm_explicit '  원본 백업을 다시 쓰기 시작할까요?' || die '복원 전에 멈췄습니다.'
    trap '' INT TERM
    (cd "$AND" && run "$PY" flash_android15_ab326.py restore --erase-userdata --rk "$RK" --plan "$PLAN")
    local code=$?
    trap - INT TERM
    [ "$code" -eq 0 ] || die '복원이 중간에 멈췄습니다. 재부팅하지 말고 Restore-ab326-Windows.bat 을 다시 실행하세요.'
    rm -f "$APPLY_MARK" "$DONE_MARK"
    run "$RK" rd > /dev/null || warn '재부팅 명령이 실패했습니다. 전원선을 뽑았다 다시 꽂으세요.'
    title '완료'; ok '  원본 백업을 다시 썼습니다. 기기가 다시 시작합니다.'
}

# ----------------------------------------------------------------------------- 시작

main() {
    local cmd="${1:-install}"
    mkdir -p "$BASE" || { echo "작업 폴더를 만들 수 없습니다: $BASE"; exit 1; }
    log "----- 시작: $cmd -----"
    need_root
    mkdir -p "$DEB/stock" "$DEB/out" "$DEB/logs" "$AND/out" 2> /dev/null || true
    case "$cmd" in
        status) LAST_USB='-'; say "USB 상태: $(usb_state)"; usb_state > /dev/null; say "USB 정보: $LAST_USB"; return 0 ;;
        restore) step_deps; step_guide; step_tools; do_restore; return 0 ;;
        gsf) step_deps; step_guide; step_gsf; return 0 ;;
        install) ;;
        *) die "알 수 없는 명령: $cmd (install|restore|status|gsf)" ;;
    esac
    if [ -f "$APPLY_MARK" ]; then
        color "$c_red" '  지난번 설치(기록)가 끝까지 되지 않은 기록이 있습니다. 설치를 다시 하지 말고 먼저 복원하세요.'
        die "$RESTORE_HINT"
    fi
    if [ -f "$DONE_MARK" ]; then
        ok "  이 기기에는 이미 설치를 마쳤습니다 ($(cat "$DONE_MARK"))."
        say "  다시 설치하려면 먼저 복원해야 합니다. $RESTORE_HINT"
        return 0
    fi
    title '토스 프론트 1세대 (PLF00WH · ab326) → Android 15 설치'
    say '  - 가이드 작성자가 PLF00WH ab326 실기에서 설치·부팅·화면·터치·Wi-Fi·Play 스토어를 확인한 경로를 따릅니다.'
    say '    (다른 점: 첫 설치에는 Google 백업 복원 앱을 넣지 않습니다.)'
    say '  - 토스 결제 기능과 기기의 모든 데이터가 지워집니다. 본인 소유 기기에만 쓰세요.'
    say '  - 기기에 쓰기 전에 16 GB 전체 백업을 받고, 펌웨어가 가이드와 정확히 같을 때만 진행합니다.'
    say '  - 처음엔 다운로드·빌드·백업 때문에 1~2시간 걸릴 수 있습니다. 중간에 멈춰도 다시 실행하면 이어서 합니다.'
    step_deps; step_guide; step_tools; step_downloads
    title '5단계: 기기 연결 → RAM reader'
    enter_reader install
    step_backup
    copy_backup_to_windows
    step_inspect
    step_build
    copy_backup_to_windows
    step_flash
    say ''
    say '  기기가 켜지면 Wi-Fi 연결 · Google 로그인까지 마치고 이어서 Play 프로텍트 예외 등록(9단계)을 합니다.'
    say '  (지금 안 하면 나중에 Register-Play-ab326-Windows.bat 으로 할 수 있습니다)'
    step_gsf
    log '----- 끝 -----'
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
