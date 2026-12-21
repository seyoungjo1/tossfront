#!/bin/bash
# ab326/linux.sh 를 가짜 기기(가짜 sysfs·가짜 eMMC·가짜 rkdeveloptool·가짜 가이드 스크립트)로 끝까지 돌려 본다.
# 실제 USB·인터넷·apt 는 쓰지 않는다.   bash tests/ab326/run.sh
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
here="$root/tests/ab326"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pass=0; failed=0
TOTAL=81920      # 40 MiB 가짜 eMMC
CHUNK=16384      # 8 MiB

# 가짜 eMMC (결정적인 내용). U-Boot 자리(8 MiB 부터 4 MiB)의 해시를 시험용 "ab326" 값으로 쓴다.
python3 -I -c "
import hashlib,sys
b=bytearray()
i=0
while len(b)<$TOTAL*512: b+=hashlib.sha256(str(i).encode()).digest(); i+=1
open(sys.argv[1],'wb').write(bytes(b[:$TOTAL*512]))" "$tmp/emmc-template.img"
UB="$(dd if="$tmp/emmc-template.img" bs=1M skip=8 count=4 status=none | sha256sum | cut -d' ' -f1)"
sed "s/^UBOOT_AB326='[0-9a-f]*'/UBOOT_AB326='$UB'/" "$root/ab326/linux.sh" > "$tmp/linux.sh"
grep -q "$UB" "$tmp/linux.sh" || { echo "시험용 사본 만들기 실패"; exit 1; }
chmod +x "$here/fake-rk.sh"

new_world() {   # 새 작업 폴더·가짜 기기를 만든다. $1 = 이름
    W="$tmp/$1"; rm -rf "$W"; mkdir -p "$W/home" "$W/sysfs"
    cp -r "$here/fake-plf" "$W/home/plf-tools"
    cp "$tmp/emmc-template.img" "$W/emmc.img"
    : > "$W/log"
}
plug() {   # $1 = 제품 문자열 ("" 이면 MaskROM)
    local d="$W/sysfs/1-1"; mkdir -p "$d"
    echo 2207 > "$d/idVendor"; echo 330c > "$d/idProduct"; echo ABC123 > "$d/serial"
    if [ -n "$1" ]; then echo "$1" > "$d/product"; else rm -f "$d/product"; fi
}
# go <스크립트 사본> <명령> <입력> [환경...]
go() {
    local script="$1" cmd="$2" input="$3"; shift 3
    OUT="$(printf '%b' "$input" | env PLF_HOME="$W/home" PLF_RK="$here/fake-rk.sh" PLF_SYSFS_USB="$W/sysfs" \
        PLF_SKIP_DEPS=1 PLF_SKIP_GUIDE=1 PLF_SKIP_TOOLS=1 PLF_SKIP_DOWNLOADS=1 PLF_NO_WIN_COPY=1 PLF_POLL=1 PLF_WAIT_LIMIT=8 \
        PLF_INSPECT="$here/fake-inspect.py" PLF_TEST_TOTAL_SECTORS=$TOTAL PLF_TEST_CHUNK=$CHUNK FAKE_DEV="$W/sysfs/1-1" FAKE_EMMC="$W/emmc.img" FAKE_LOG="$W/log" \
        "$@" bash "$script" "$cmd" 2>&1)"
    CODE=$?
}
check() {   # check <이름> <조건 명령...>
    local name="$1"; shift
    if "$@"; then echo "통과  $name"; pass=$((pass + 1))
    else echo "실패  $name"; printf '%s\n' "$OUT" | tail -n 15 | sed 's/^/      /'; echo "      --- 기록"; sed 's/^/      /' "$W/log" | tail -n 12; failed=$((failed + 1)); fi
}
has() { printf '%s' "$OUT" | grep -q -- "$1"; }
logged() { grep -q -- "$1" "$W/log"; }
order() {   # 기록에 주어진 순서대로 나타나는지
    local pat line=0 n
    for pat in "$@"; do
        n="$(grep -n -- "$pat" "$W/log" | awk -F: -v l="$line" '$1>l{print $1; exit}')"
        [ -n "$n" ] || return 1; line="$n"
    done
}

# 1. 처음부터 끝까지 (기기가 조금 뒤에 순정 Loader 로 잡힘)
new_world full
(sleep 2; plug 'USB download gadget') &
go "$tmp/linux.sh" install 'ABC123\ny\nn\n'
wait
check "설치 전체 흐름이 끝까지 감 (종료 코드 0)" test "$CODE" = 0
check "순서: reader 만들기 → 진입 → 백업 읽기 → 이미지 → check → apply → 재부팅" \
    order build_reader 'enter --rk' 'rk rl 0 64 ' 'build_android noapk' 'flash check' 'flash apply --erase-userdata' rebooted
check "진입은 --execute 로, 설치용(--recovery-only 아님)" bash -c "grep 'enter' '$W/log' | grep -q -- '--execute' && ! grep 'enter' '$W/log' | grep -q -- '--recovery-only'"
check "백업 파일 크기가 eMMC 전체와 같음" test "$(stat -c %s "$W/home/plf-tools/debian/stock/emmc.img")" -eq $((TOTAL * 512))
check "시리얼을 저장함" test "$(cat "$W/home/serial")" = ABC123
check "Google 백업 앱 없이, 가이드 원본 생성기로 이미지를 만듦" logged 'build_android noapk build_android15_ab326.py 184d6285'

# 2. 이미 설치된 뒤 복원
SAVED="$W"
go "$tmp/linux.sh" restore 'y\n'
check "복원: 기기가 없으면 기다리다 멈춤" test "$CODE" != 0
plug 'USB download gadget'
: > "$W/log"
go "$tmp/linux.sh" restore 'y\n'
check "복원 흐름이 끝까지 감" test "$CODE" = 0
check "복원: 새 prefix 두 번 읽기 → --recovery-only 진입 → restore → 재부팅" \
    order 'rk rl 0 65536 .*restore-prefix-.*-a.img' 'rk rl 0 65536 .*restore-prefix-.*-b.img' 'enter .*--recovery-only' 'flash restore --erase-userdata' rebooted
check "복원은 예전 순정 prefix 가 아니라 새로 읽은 prefix 를 씀" bash -c "grep -q 'restore-prefix' '$W/log'"

# 3. U-Boot 가 ab326 이 아니면 진입 전에 멈춤 (원본 스크립트 그대로)
new_world wrong_uboot
plug 'USB download gadget'
go "$root/ab326/linux.sh" install 'ABC123\ny\nn\n'
check "U-Boot 불일치: 멈춤" test "$CODE" != 0
check "U-Boot 불일치: 안내 문구" has 'ab326 원본과 다릅니다'
check "U-Boot 불일치: reader 만들기·진입·쓰기 없음" bash -c "! grep -q -e build_reader -e enter -e 'rk wl' -e flash '$W/log'"

# 4. 마지막 yes 를 안 하면 쓰지 않음
new_world no_yes
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\nno\nn\n'
check "yes 대신 다른 답: 멈춤" test "$CODE" != 0
check "yes 대신 다른 답: check 는 했지만 apply 없음" bash -c "grep -q 'flash check' '$W/log' && ! grep -q 'flash apply' '$W/log' && ! grep -q rebooted '$W/log'"

# 5. apply 실패: 재부팅하지 않고 복원 안내
new_world apply_fail
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\ny\nn\n' FAKE_FAIL=flash-apply
check "apply 실패: 멈춤" test "$CODE" != 0
check "apply 실패: 재부팅하지 않음" bash -c "! grep -q rebooted '$W/log'"
check "apply 실패: 복원 안내" has '복원'

# 6. 이미지 만들기 실패 → 다시 실행하면 실패한 폴더를 치우고 이어서 진행 (기기는 RAM reader 상태 유지)
new_world build_fail
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\ny\nn\n' FAKE_FAIL=build
check "이미지 실패: 멈추고 기기에 쓰지 않음" bash -c "[ $CODE != 0 ] && ! grep -q 'flash' '$W/log'"
: > "$W/log"
go "$tmp/linux.sh" install 'y\nn\n'
check "다시 실행: 이어서 끝까지 감" test "$CODE" = 0
check "다시 실행: 진입·백업을 다시 하지 않음 (이미 RAM reader, 백업 해시 통과)" bash -c "! grep -q -e 'enter' -e 'rk rl 0 64 ' '$W/log'"
check "다시 실행: 실패한 출력 폴더를 옆으로 치움" bash -c "ls -d '$W'/home/plf-tools/android/out/android15-ab326.failed-* > /dev/null 2>&1"

# 7. MaskROM 으로 잡히면 경고하고 순정 Loader 를 기다림
new_world maskrom
plug ''
(sleep 3; plug 'USB download gadget') &
go "$tmp/linux.sh" install 'ABC123\ny\nn\n'
wait
check "MaskROM 경고 후 순정 Loader 로 진행" bash -c "[ $CODE = 0 ]"
check "MaskROM 경고 문구" has 'MaskROM 경로(패드 쇼트)를 쓰면 안 됩니다'

# 8. 백업의 GPT 검사 실패 → 이미지 만들기 전에 멈춤
new_world bad_gpt
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\ny\nn\n' FAKE_BAD_GPT=1
check "GPT 검사 실패: 멈추고 이미지·쓰기 없음" bash -c "[ $CODE != 0 ] && ! grep -q -e build_android -e flash '$W/log'"

# 9. 시리얼 확인에서 n
new_world serial_no
plug 'USB download gadget'
go "$tmp/linux.sh" install 'WRONG\nn\nn\n'
check "시리얼이 라벨과 다르다고 답함: 멈추고 아무것도 안 함" bash -c "[ $CODE != 0 ] && ! grep -q -e 'rk rl' -e enter '$W/log'"

# 10. 다른 기기(시리얼이 다름)로 이어서 하려 하면 멈춤
W="$SAVED"; rm -rf "$W/sysfs/1-1"; plug 'USB download gadget'; echo OTHER999 > "$W/sysfs/1-1/serial"; : > "$W/log"
go "$tmp/linux.sh" restore 'y\n'
check "다른 시리얼의 기기: 멈춤" bash -c "[ $CODE != 0 ] && ! grep -q -e enter -e flash '$W/log'"

# 11. 라벨 일련번호를 소문자·띄어쓰기로 입력해도 같은 값이면 통과
new_world serial_case
plug 'USB download gadget'
go "$tmp/linux.sh" install 'abc 123\ny\nn\n'
check "라벨 일련번호: 대소문자·띄어쓰기 무시하고 통과" test "$CODE" = 0

# 12. RAM reader 상태인데 마지막 진입 검사 기록이 없으면 건너뛰지 않고 멈춤
new_world reader_unverified
plug 'PLF00 RAM backup   '
echo ABC123 > "$W/home/serial"
go "$tmp/linux.sh" install 'y\nn\n'
check "검증 기록 없는 RAM reader: 멈추고 백업·쓰기 없음" bash -c "[ $CODE != 0 ] && ! grep -q -e 'rk rl' -e flash '$W/log'"
check "검증 기록 없는 RAM reader: 안내 문구" has 'reader_verified'

# 13. 지난번 apply 가 끝나지 않은 표시가 있으면 설치를 다시 하지 않고 복원 안내
new_world apply_marker
plug 'USB download gadget'
echo x > "$W/home/apply-started"
go "$tmp/linux.sh" install 'ABC123\ny\nn\n'
check "끝나지 않은 apply 표시: 멈추고 복원 안내" bash -c "[ $CODE != 0 ] && grep -q 'Restore-ab326-Windows.bat' <<< \"\$0\" && ! grep -q -e 'rk ' -e flash '$W/log'" "$OUT"

# 14. 설치 완료 표시가 있으면 다시 설치하지 않음
new_world done_marker
plug 'USB download gadget'
echo x > "$W/home/installed"
go "$tmp/linux.sh" install 'ABC123\ny\nn\n'
check "설치 완료 표시: 아무것도 하지 않고 끝냄" bash -c "[ $CODE = 0 ] && ! grep -q -e 'rk ' -e flash '$W/log'"

# 15. 백업 검사 결과가 '채움값만 다름'(2) 또는 '불일치'(3)면 이미지 만들기 전에 멈춤
for code in 2 3; do
    new_world inspect_$code
    plug 'USB download gadget'
    go "$tmp/linux.sh" install 'ABC123\ny\nn\n' FAKE_INSPECT=$code
    check "백업 검사 결과 $code: 이미지 만들기·쓰기 전에 멈춤" bash -c "[ $CODE != 0 ] && ! grep -q -e build_android -e flash '$W/log'"
done

# 16. 설치가 끝나면 완료 표시를 남기고 apply 표시는 지움
new_world marks
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\ny\nn\n'
check "완료 뒤: installed 표시 있음, apply-started 없음" bash -c "[ -f '$W/home/installed' ] && [ ! -f '$W/home/apply-started' ]"

# 17. apply 실패 뒤에는 apply-started 표시가 남아 다음 실행이 복원으로 안내함
new_world apply_fail_mark
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\ny\nn\n' FAKE_FAIL=flash-apply
check "apply 실패 뒤: apply-started 표시가 남음" test -f "$W/home/apply-started"
check "apply 실패 안내에 복원 실행 파일 이름이 나옴" has 'Restore-ab326-Windows.bat'

# 18. 커널·나머지 펌웨어는 같고 boot 일부만 다름(4): "계속" 을 입력하면 boot 고정값만 바꾼 생성기 사본으로 진행
new_world own_boot
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\ny\ny\nn\n' FAKE_INSPECT=4
check "boot 일부만 다름: '계속' 입력 뒤 끝까지 진행" test "$CODE" = 0
check "boot 일부만 다름: 사본 생성기(ownboot)로 이미지를 만들고 boot 고정값이 이 기기 값으로 바뀜" logged 'build_android noapk build_android15_ab326_ownboot.py abababab'
check "boot 일부만 다름: 사본은 boot 고정값 한 줄과 머리말 정리 11줄만 원본과 다름" bash -c "[ \$(diff '$W/home/plf-tools/android/build_android15_ab326.py' '$W/home/plf-tools/android/build_android15_ab326_ownboot.py' | grep -c '^[<>]') -eq 13 ]"
check "boot 일부만 다름: 동의 기록을 남김" test -f "$W/home/own-boot-accepted"

# 19. 같은 경우에 "계속" 대신 다른 답이면 이미지 만들기 전에 멈춤
new_world own_boot_no
plug 'USB download gadget'
go "$tmp/linux.sh" install 'ABC123\nn\nn\n' FAKE_INSPECT=4
check "boot 일부만 다름: 동의하지 않으면 이미지·쓰기 없이 멈춤" bash -c "[ $CODE != 0 ] && ! grep -q -e build_android -e flash '$W/log'"

# 20. 9단계(gsf): 진단 채널의 content 조회로 GSF ID 를 읽고, 등록은 나중에
new_world gsf_content
echo ABC123 > "$W/home/serial"
go "$tmp/linux.sh" gsf 'y\nn\n' FAKE_GSF=content
check "gsf: content 조회로 GSF ID 를 보여 줌" has 'GSF ID: 4384541193911539105'
check "gsf: 16진수도 보여 줌" has '3cd904fc4e2a15a1'
check "gsf: 기록 파일에는 GSF ID 를 남기지 않음" bash -c "! grep -q 4384541193911539105 '$W/home/ab326.log'"
check "gsf: 등록 페이지 주소 안내" has 'google.com/android/uncertified'
check "gsf: 나중에 하면 Play 데이터를 지우지 않음" bash -c "[ $CODE = 0 ] && [ \$(grep -c '^console PLF00WH' '$W/log') = 1 ]"

# 21. content 가 비어도 DB 에서 읽고, 등록 뒤 Play 스토어 데이터 지우기·재시작
new_world gsf_db
echo ABC123 > "$W/home/serial"
go "$tmp/linux.sh" gsf 'y\ny\n' FAKE_GSF=db
check "gsf: DB 에서 GSF ID 를 읽음" has 'GSF ID: 4384541193911539105'
check "gsf: 등록 뒤 Play 스토어 데이터 지우기 명령을 보냄" bash -c "grep -q '^console PLF00WH refresh' '$W/log'"
check "gsf: GSF 데이터는 지우지 말라고 안내" has '지우면 GSF ID 가 바뀝니다'

# 22. 번호가 없으면 다시 시도한 뒤 Find Hub 방법 안내
new_world gsf_none
echo ABC123 > "$W/home/serial"
go "$tmp/linux.sh" gsf 'y\nn\n' FAKE_GSF=none
check "gsf: 번호가 없다고 알림" has 'GSF ID 가 아직 없습니다'
check "gsf: Find Hub 방법과 콘솔 코드 안내" bash -c "printf '%s' \"\$0\" | grep -q 'google.com/android/find' && printf '%s' \"\$0\" | grep -q 'AF_initDataCallback'" "$OUT"

# 23. 진단 채널이 안 잡히면 그 이유를 보여 주고 Find Hub 안내
new_world gsf_down
echo ABC123 > "$W/home/serial"
go "$tmp/linux.sh" gsf 'y\nn\n' FAKE_GSF=down
check "gsf: 진단 채널 실패 이유를 보여 줌" has 'Expected exactly one matching Android diagnostic device'
check "gsf: 그래도 Find Hub 안내로 끝남" has 'google.com/android/find'

# 24. 건너뛰면 진단 채널을 쓰지 않고 Find Hub 안내만
new_world gsf_skip
echo ABC123 > "$W/home/serial"
go "$tmp/linux.sh" gsf 'n\n'
check "gsf: 건너뛰면 기기에 명령을 보내지 않음" bash -c "[ $CODE = 0 ] && ! grep -q '^console' '$W/log' && printf '%s' \"\$0\" | grep -q 'google.com/android/find'" "$OUT"

echo
echo "통과 $pass, 실패 $failed"
[ "$failed" -eq 0 ]
