#!/bin/bash
# 시험용 가짜 tf. 실제 기기 없이 설치 프로그램의 흐름을 돌려 보려고 만든 것이다.
# 현재 폴더(설치 프로그램이 tf 를 실행하는 작업 폴더)에 상태를 둔다.
#   STUB_CONNECT_AFTER  check 를 몇 번 부른 뒤 기기가 잡힐지 (기본 2)
#   STUB_MODE           잡혔을 때 보일 모드: maskrom | loader | edl (기본 maskrom)
#   STUB_KERNEL         가짜 boot.img 에 넣을 커널 문자열 (기본 4.19.193-ab673)
#   STUB_UBOOT_TEXT     가짜 uboot.img 내용 (기본 "fake-uboot-673")
#   STUB_FAIL           실패시킬 명령 하나 (예: "gen1 backup", "gen2 install:1" = 첫 번만 실패)
set -u
here="$PWD"
echo "[fake tf] $*" >> "$here/fake-tf.calls"

fail_if() {
    local want="${STUB_FAIL:-}" cmd="$1"
    case "$want" in
        "$cmd") echo "오류: (가짜) $cmd 실패" >&2; exit 1 ;;
        "$cmd:1")
            if [ ! -f "$here/.failed-once" ]; then touch "$here/.failed-once"; echo "오류: (가짜) $cmd 첫 시도 실패" >&2; exit 1; fi ;;
    esac
}

case "${1:-}" in
    --version) echo "1.0.0-fake" ;;
    setup) echo "== 1·1.5세대 로더 (Rockchip rkbin)"; echo "  준비됨"; echo; echo "준비 완료." ;;
    check)
        n=$(( $(cat "$here/.checks" 2> /dev/null || echo 0) + 1 ))
        echo "$n" > "$here/.checks"
        if [ "$n" -lt "${STUB_CONNECT_AFTER:-2}" ]; then echo "연결된 기기가 없습니다."; exit 0; fi
        case "${STUB_MODE:-maskrom}" in
            maskrom) echo "1·1.5세대 (Rockchip): MaskROM" ;;
            ready)   echo "1·1.5세대 (Rockchip): MaskROM (로더 올라감)" ;;
            loader)  echo "1·1.5세대 (Rockchip): Loader 모드" ;;
            edl)     echo "2세대 EDL (05c6:9008): 1대" ;;
        esac
        ;;
    gen1)
        case "${2:-}" in
            backup)
                printf '쇼트를 뗐으면 Enter 를 누르세요. '
                read -r _
                fail_if "gen1 backup"
                d="$here/backups/20261212-120000"
                mkdir -p "$d"
                printf 'uboot 0 8192 x\n' > "$d/table.txt"
                printf '%s' "${STUB_UBOOT_TEXT:-fake-uboot-673}" > "$d/uboot.img"
                printf 'ANDROID!....Linux version %s (jenkins@build)....' "${STUB_KERNEL:-4.19.193-ab673}" > "$d/boot.img"
                echo "완료: $d"
                echo "ready" > "$here/.mode"
                ;;
            build) fail_if "gen1 build"; echo "== 입력 확인 ($3)"; echo "완료: $here/out" ;;
            install|restore)
                echo "== $2: 아래 영역을 기기에 씁니다. (${3:-})"
                printf '계속하려면 yes 를 입력하세요: '
                read -r a
                [ "$a" = yes ] || { echo "취소했습니다."; exit 1; }
                fail_if "gen1 $2"
                echo "  완료 (${*:3})"
                ;;
        esac
        ;;
    gen2)
        case "${2:-}" in
            backup) fail_if "gen2 backup"; echo "ALL_BACKUP_FILES_VERIFIED (${*:3})" ;;
            build) echo "완료" ;;
            install|restore)
                printf '계속하려면 yes 를 입력하세요: '
                read -r a
                [ "$a" = yes ] || { echo "취소했습니다."; exit 1; }
                fail_if "gen2 $2"
                echo "ALL_WRITES_VERIFIED (${*:3})"
                ;;
        esac
        ;;
    *) echo "사용법"; exit 1 ;;
esac
