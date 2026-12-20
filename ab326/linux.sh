#!/bin/bash
# 토스 프론트 1세대(PLF00WH) · 펌웨어 ab326 → Android 15 설치 진행 프로그램 (Linux · WSL2 안에서 root 로 실행)
#
# 공개 가이드(luftaquila, "토스 기기 OS 설치 가이드")의 ab326 경로를 그대로 따른다.
#   3절 도구 준비 → 5-B 순정 Loader 진입·RAM reader → 6절 전체 백업 → 8절 이미지 생성·check·apply → 재부팅
# 기기에 읽고 쓰는 일은 모두 가이드에 든 원래 스크립트(해시 확인 후 추출)가 하고,
# 이 프로그램은 순서, 대기, 재시도 지점, 한국어 안내, 추가 안전 검사를 맡는다.
#
# 사용:  bash linux.sh [install|restore|status]      (기본 install)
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
ask() { printf '%s: ' "$1"; IFS= read -r REPLY || REPLY=''; REPLY="$(printf '%s' "$REPLY" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"; log "입력 [$1] -> $REPLY"; }
ask_yes_no() {
    local def="${2:-n}" hint a
    if [ "$def" = y ]; then hint='[Y/n]'; else hint='[y/N]'; fi
    while true; do
        ask "$1 $hint"; a="$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]')"
        case "$a" in '') [ "$def" = y ]; return ;; y|yes|ㅛ) return 0 ;; n|no|ㅜ) return 1 ;; esac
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

step_deps() {
    title '1단계: 필요한 프로그램 설치 (apt)'
    [ -n "$SKIP_DEPS" ] && { ok '  (시험: 건너뜀)'; return; }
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
    rm -rf "$BASE/guide" "$PLF"
    run git clone -q "$GUIDE_REPO" "$BASE/guide" || die '가이드를 받지 못했습니다.'
    run git -C "$BASE/guide" checkout -q "$GUIDE_COMMIT" || die '가이드의 고정 버전을 찾지 못했습니다.'
    [ "$(sha256 "$BASE/guide/$GUIDE_FILE")" = "$GUIDE_SHA" ] || die '가이드 원문의 SHA-256 이 다릅니다.'
    (cd "$BASE" && "$PY" - "$BASE/guide/$GUIDE_FILE" << 'PY'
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

confirm_serial() {   # 기기 시리얼을 라벨과 대조하고 저장한다
    local saved="$BASE/serial"
    if [ -f "$saved" ]; then
        [ "$(cat "$saved")" = "$DEVICE_SERIAL" ] || die "연결된 기기 시리얼($DEVICE_SERIAL)이 처음 백업한 기기($(cat "$saved"))와 다릅니다. 한 대씩만 작업하세요."
        return
    fi
    say ''
    say "  연결된 기기 시리얼: ${c_bold}${DEVICE_SERIAL}${c_reset}"
    ask_yes_no '  기기 아래 라벨의 일련번호와 같습니까?' y || die '시리얼이 라벨과 다르다고 하셨습니다. 다른 기기가 연결된 것은 아닌지 확인하세요.'
    printf '%s\n' "$DEVICE_SERIAL" > "$saved"
}

# $1 = install|restore.  성공하면 기기는 RAM reader("PLF00 RAM backup") 상태다.
enter_reader() {
    local purpose="$1" state prefix_a prefix_b entry stamp
    state="$(usb_state)"
    if [ "${state%% *}" = reader ]; then
        DEVICE_SERIAL="${state#* }"; confirm_serial
        ok '  이미 RAM reader 상태입니다. 진입 단계를 건너뜁니다.'; return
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
    if [ "$purpose" = restore ] || [ ! -f "$prefix_a" ]; then
        say '  앞 32 MiB 를 두 번 읽어 대조합니다 (읽기만 함)...'
        rm -f "$prefix_a" "$prefix_b"
        rk_read 0 65536 "$prefix_a" && rk_read 0 65536 "$prefix_b" || die '앞부분을 읽지 못했습니다.'
        [ "$(stat -c %s "$prefix_a")" -eq 33554432 ] && [ "$(stat -c %s "$prefix_b")" -eq 33554432 ] || die '읽은 크기가 32 MiB 가 아닙니다.'
        cmp -s "$prefix_a" "$prefix_b" || { rm -f "$prefix_a" "$prefix_b"; die '두 번 읽은 내용이 다릅니다. 케이블·포트를 바꿔 다시 하세요.'; }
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
        say '  RAM reader 이미지 만들기 (PC 에서만, 기기에 쓰지 않음)...'
        rm -rf "$DEB/out/reader"
        (cd "$DEB" && run "$PY" build_ab326_ram_reader.py --prefix "$DEB/stock/prefix-a.img" --output out/reader) ||
            die 'RAM reader 를 만들지 못했습니다 (기기가 ab326 원본이 아니면 여기서 멈춥니다). 기기에는 아무것도 쓰지 않았습니다.'
    fi

    entry="$DEB/out/reader-entry-$stamp"
    say '  RAM reader 로 들어갑니다. (misc 512바이트를 한 번 바꿨다가 원래대로 되돌립니다. 가이드 5-B)'
    local extra=()
    [ "$purpose" = restore ] && extra=(--recovery-only)
    (cd "$DEB" && run "$PY" enter_ab326_ram_reader.py --rk "$RK" --serial "$DEVICE_SERIAL" \
        --prefix "$prefix_a" --reader "$DEB/out/reader/RAM_ONLY_reader.uimg" \
        --output "$entry" "${extra[@]}" --execute) || {
        say ''
        warn "RAM reader 진입이 끝까지 되지 않았습니다. 기록: $entry/events.json"
        warn '스크립트가 misc 를 원래대로 되돌렸는지 위 출력의 마지막 줄을 확인하세요. 전원을 뽑기 전에 이 화면을 사진으로 남겨 두세요.'
        die 'RAM reader 진입 실패'
    }
    wait_mode reader || die 'RAM reader 상태가 확인되지 않습니다.'
    if [ "$purpose" = install ]; then
        grep -q '"reader_verified"' "$entry/events.json" 2> /dev/null || die 'RAM reader 검증 기록(reader_verified)이 없습니다.'
    fi
    ok '  RAM reader 상태 ("PLF00 RAM backup") 확인'
}

# ----------------------------------------------------------------------------- 6단계: 전체 백업 (6절)

step_backup() {
    title '6단계: 16 GB 전체 백업 (조각마다 두 번 읽어 대조, 30분~1시간 이상)'
    local stock="$DEB/stock" start count total
    if [ -f "$stock/emmc.sha256" ] && (cd "$stock" && sha256sum -c --status emmc.sha256 2> /dev/null); then
        ok '  이미 완료된 전체 백업이 있습니다 (SHA-256 재확인 통과).'; return
    fi
    [ "$(df -Pk "$stock" | awk 'NR==2{print $4}')" -gt $((20 * 1024 * 1024)) ] || die '디스크 여유 공간이 20 GB 보다 적습니다.'
    rm -f "$stock/emmc.img" "$stock/emmc.sha256" "$stock/chunk-a.bin" "$stock/chunk-b.bin" "$stock/gpt-primary.bin"
    rk_read 0 64 "$stock/gpt-primary.bin" || die 'GPT 를 읽지 못했습니다.'
    (cd "$DEB" && "$PY" plf_image.py gpt stock/gpt-primary.bin > stock/layout.json) || die 'GPT 를 해석하지 못했습니다.'
    total="$(jq -er .total_sectors "$stock/layout.json")" || die 'GPT 정보가 없습니다.'
    [ "$total" -eq "$TOTAL_SECTORS" ] || die "eMMC 크기가 가이드와 다릅니다 ($total 섹터)."
    : > "$stock/emmc.img"
    for ((start = 0; start < total; start += CHUNK)); do
        count=$((total - start)); [ "$count" -le "$CHUNK" ] || count=$CHUNK
        printf '  %3d%%  (%d / %d 섹터)\r' $((start * 100 / total)) "$start" "$total"
        rk_read "$start" "$count" "$stock/chunk-a.bin" && rk_read "$start" "$count" "$stock/chunk-b.bin" ||
            die "읽기 실패 (섹터 $start). 기기가 RAM reader 상태인지 확인하고 다시 실행하면 처음부터 다시 받습니다."
        [ "$(stat -c %s "$stock/chunk-a.bin")" -eq $((count * 512)) ] && [ "$(stat -c %s "$stock/chunk-b.bin")" -eq $((count * 512)) ] ||
            die "읽은 크기가 다릅니다 (섹터 $start)."
        cmp -s "$stock/chunk-a.bin" "$stock/chunk-b.bin" || die "두 번 읽은 내용이 다릅니다 (섹터 $start). 케이블·포트를 확인하세요."
        cat "$stock/chunk-a.bin" >> "$stock/emmc.img"
    done
    rm -f "$stock/chunk-a.bin" "$stock/chunk-b.bin"
    printf '  100%%                                  \n'
    (cd "$DEB" && "$PY" plf_image.py gpt stock/emmc.img > stock/layout-verified.json) || die '백업 검사 실패'
    [ "$(jq -r .full_image_and_both_gpts_verified "$stock/layout-verified.json")" = true ] ||
        die '백업의 양쪽 GPT 검사가 통과하지 못했습니다 (0xCC 채움 등). 백업을 쓰면 안 됩니다.'
    (cd "$stock" && sha256sum emmc.img > emmc.sha256)
    ok "  전체 백업 완료: $stock/emmc.img"
}

copy_backup_to_windows() {
    [ -d /mnt/c ] || return 0
    [ -n "${PLF_NO_WIN_COPY:-}" ] && return 0
    if [ -f "$WIN_COPY/emmc.sha256" ] && (cd "$WIN_COPY" && sha256sum -c --status emmc.sha256 2> /dev/null); then return 0; fi
    say ''
    say "  백업을 Windows 쪽($WIN_COPY)에도 복사해 두면 WSL 을 지워도 복원할 수 있습니다 (약 16 GB, 몇 분)."
    ask_yes_no '  복사할까요?' y || return 0
    mkdir -p "$WIN_COPY" && cp -f "$DEB/stock/emmc.img" "$DEB/stock/emmc.sha256" "$DEB/stock/prefix-a.img" "$BASE/serial" "$WIN_COPY/" &&
        (cd "$WIN_COPY" && sha256sum -c --status emmc.sha256) && ok "  복사·확인 완료: $WIN_COPY" ||
        warn 'Windows 쪽 복사에 실패했습니다. WSL 안의 백업은 그대로 있습니다.'
}

# ----------------------------------------------------------------------------- 7단계: 설치 이미지 (8-3)

PLAN="$AND/out/android15-ab326/install-plan.json"

step_build() {
    title '7단계: 이 기기 전용 Android 15 이미지 만들기 (기기에 쓰지 않음)'
    if [ -f "$PLAN" ]; then ok '  이미 만든 이미지가 있습니다.'; return; fi
    local out="$AND/out/android15-ab326"
    # 가이드 8-3: 실패한 출력 디렉터리 사용 금지 → 옆으로 치운다
    [ -e "$out" ] && mv "$out" "$out.failed-$(date +%Y%m%d-%H%M%S)"
    local backup_sha
    backup_sha="$(cut -d' ' -f1 "$DEB/stock/emmc.sha256")"
    say '  Google 백업 복원 앱(9-2절)은 처음 설치에서는 넣지 않습니다 (설치된 기기에서만 얻을 수 있음).'
    (cd "$AND" && run "$PY" build_android15_ab326.py \
        --backup "$DEB/stock/emmc.img" --backup-sha256 "$backup_sha" \
        --serial "$(cat "$BASE/serial")" --gsi-dir downloads/google-15 \
        --alpine downloads/alpine.tar.gz --mkbootimg "$DEB/tools/mkbootimg" \
        --host-tools tools/aosp --output out/android15-ab326) ||
        die '이미지를 만들지 못했습니다. 기기 펌웨어(boot·vendor·odm 등)가 가이드가 검증한 ab326 과 정확히 같지 않으면 여기서 멈춥니다. 기기에는 아무것도 쓰지 않았습니다.'
    [ -f "$PLAN" ] || die 'install-plan.json 이 만들어지지 않았습니다.'
    ok '  준비됨'
}

# ----------------------------------------------------------------------------- 8단계: check → apply → 재부팅 (8-4)

step_flash() {
    title '8단계: 설치 (check → 확인 → apply → 재부팅)'
    wait_mode reader || die 'RAM reader 상태가 아닙니다.'
    (cd "$AND" && run "$PY" flash_android15_ab326.py check --rk "$RK" --plan "$PLAN") ||
        die 'check 실패: 기기·백업·이미지가 서로 맞지 않습니다. 아무것도 쓰지 않았습니다.'
    say ''
    color "$c_bold" '  지금부터 기기에 씁니다.'
    say '   - super, userdata, metadata, cache, boot, 양쪽 GPT 를 씁니다. (U-Boot·Trust·vbmeta·misc 는 그대로)'
    say '   - 토스 결제 앱과 기기의 모든 데이터가 지워집니다. 16 MiB 마다 다시 읽어 비교하며, 수십 분 걸릴 수 있습니다.'
    say '   - 진행 중에는 전원·USB 를 건드리지 마세요. PC 가 절전에 들어가지 않게 하세요.'
    ask '  계속하려면 yes 를 입력하세요'
    [ "$REPLY" = yes ] || die '설치 전에 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다.'
    (cd "$AND" && run "$PY" flash_android15_ab326.py apply --erase-userdata --rk "$RK" --plan "$PLAN") || {
        say ''
        color "$c_red" '  기록이 중간에 멈췄습니다. 기기를 재부팅하지 마세요(자동 재부팅 없음).'
        say '  같은 창에서 이 프로그램을 다시 실행해 "복원" 을 고르면 원본 백업을 다시 씁니다.'
        die 'apply 실패'
    }
    say '  모든 기록·비교 성공. 기기를 다시 시작합니다.'
    run "$RK" rd > /dev/null || warn '재부팅 명령이 실패했습니다. 전원선을 뽑았다 다시 꽂으세요.'
    title '완료'
    ok '  첫 부팅은 약 4분 걸립니다(ART 최적화). 토스 로고만 보고 멈췄다고 판단하지 마세요.'
    say '  초기 설정: Wi-Fi → 날짜·시간 자동 → Google 로그인(문제가 생기면 건너뛰고 홈에서 Play 스토어로 로그인)'
    warn '이 설치에는 USB 진단 채널(가이드 5-C)이 들어 있습니다. USB 로 PC 에 연결하면 root 셸을 쓸 수 있으니 기기를 남에게 맡길 때 주의하세요.'
}

# ----------------------------------------------------------------------------- 복원 (11-2)

do_restore() {
    title '순정으로 되돌리기 (가이드 11-2)'
    warn 'ab326 의 원본 전체 복원은 가이드 작성자도 실기에서 끝까지 확인하지 못한 경로입니다.'
    [ -f "$PLAN" ] || die "install-plan.json 이 없습니다: $PLAN"
    [ -f "$DEB/stock/emmc.sha256" ] && (cd "$DEB/stock" && sha256sum -c --status emmc.sha256) || die '원본 전체 백업이 없거나 손상됐습니다.'
    [ -f "$DEB/out/reader/RAM_ONLY_reader.uimg" ] || die 'RAM reader 이미지가 없습니다.'
    enter_reader restore
    say ''
    color "$c_bold" '  원본 백업을 다시 씁니다 (userdata, super, metadata, cache, boot, 양쪽 GPT).'
    ask '  계속하려면 yes 를 입력하세요'
    [ "$REPLY" = yes ] || die '복원 전에 멈췄습니다.'
    (cd "$AND" && run "$PY" flash_android15_ab326.py restore --erase-userdata --rk "$RK" --plan "$PLAN") ||
        die '복원이 중간에 멈췄습니다. 재부팅하지 말고 다시 실행하세요.'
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
        install) ;;
        *) die "알 수 없는 명령: $cmd (install|restore|status)" ;;
    esac
    title '토스 프론트 1세대 (PLF00WH · ab326) → Android 15 설치'
    say '  - 가이드 작성자가 PLF00WH ab326 실기에서 설치·부팅·화면·터치·Wi-Fi·Play 스토어를 확인한 경로입니다.'
    say '  - 토스 결제 기능과 기기의 모든 데이터가 지워집니다. 본인 소유 기기에만 쓰세요.'
    say '  - 기기에 쓰기 전에 16 GB 전체 백업을 받고, 펌웨어가 가이드와 정확히 같을 때만 진행합니다.'
    say '  - 처음엔 다운로드·빌드·백업 때문에 1~2시간 걸릴 수 있습니다. 중간에 멈춰도 다시 실행하면 이어서 합니다.'
    step_deps; step_guide; step_tools; step_downloads
    title '5단계: 기기 연결 → RAM reader'
    enter_reader install
    step_backup
    copy_backup_to_windows
    step_build
    step_flash
    log '----- 끝 -----'
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
