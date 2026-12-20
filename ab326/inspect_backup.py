#!/usr/bin/env python3
"""ab326 백업 검사 (PC 의 파일만 읽음, 기기·인터넷 사용 안 함).

가이드의 이미지 생성기(build_android15_ab326.py)가 고정해 둔 값과 이 기기 백업을 하나씩 비교해,
이미지 생성이 통과할지, 막힌다면 어디가 왜 다른지 알려 준다.

특히 boot 영역(40 MiB) 해시가 다를 때, 실제 boot 이미지 구성요소(커널·ramdisk·dtb 등)는 같고
이미지 뒤의 남는 공간(채움값)만 다른 것인지 가려낸다. 생성기는 구성요소만 꺼내 새 boot 를 만들고
남는 공간은 0 으로 채우므로, 채움값만 다르면 만들어지는 결과는 같다.

사용: python3 inspect_backup.py <plf-tools 폴더> <emmc.img> [결과 json]
종료 코드: 0 = 모든 고정값 일치, 2 = boot 채움값만 다름(나머지 일치),
           4 = 커널·나머지 펌웨어는 같고 boot 안의 ramdisk·자원·dtb 만 다름, 3 = 그 밖의 불일치, 1 = 검사 오류
"""
import gzip
import hashlib
import json
import struct
import sys
import tempfile
from pathlib import Path


def boot_only(tools, boot_path):
    """boot 영역(40 MiB) 파일 하나만 검사한다. 종료 코드: 0 = 가이드와 같음, 2 = 커널·구조는 같고 다른 부분 있음, 3 = 커널이 다름."""
    sys.path.insert(0, str(tools / 'android'))
    sys.path.insert(0, str(tools / 'debian'))
    import build_android15 as b
    import build_android15_ab326 as a
    boot = boot_path.read_bytes()
    full = hashlib.sha256(boot).hexdigest()
    print('== boot 영역 검사 (RAM reader 진입 때 읽은 사본, 읽기만 함)')
    print(f'  boot 영역 전체 : {"일치" if full == a.STOCK["boot"] else "다름"}  ({full[:16]}…)')
    if boot[:8] != b'ANDROID!':
        print('  boot 이미지 머리말이 없습니다.'); return 3
    kernel_size, _, ramdisk_size, _, second_size, _, _, page, version = struct.unpack_from('<9I', boot, 8)
    recovery_size, _, _, dtb_size = struct.unpack_from('<IQII', boot, 1632)
    pos, comp = page, {}
    for name, size in [('kernel', kernel_size), ('ramdisk', ramdisk_size), ('second', second_size),
                       ('recovery_dtbo', recovery_size), ('dtb', dtb_size)]:
        comp[name] = boot[pos:pos + size]
        pos += (size + page - 1) // page * page
    tail = boot[pos:]
    ksha = hashlib.sha256(comp['kernel']).hexdigest()
    kernel_ok = ksha == '41a44d2b5458b9f25fa1e06882fa5c91d8b6dc37b91e3df9695073a983990824'
    print(f'  커널           : {"일치" if kernel_ok else "다름"}  ({ksha[:16]}…)')
    try:
        b.patched_kernel(comp['kernel'], 'PLF00WH'); patch_ok = True
    except Exception:  # noqa: BLE001
        patch_ok = False
    print(f'  커널 패치 자리 : {"일치" if patch_ok else "다름"}')
    try:
        entries = b.cpio_read(gzip.decompress(comp['ramdisk']))
        b.fix_fstab(entries['fstab.rk30board'][1]); fstab_ok = 'init' in entries
    except Exception:  # noqa: BLE001
        fstab_ok = False
    print(f'  ramdisk fstab  : {"일치" if fstab_ok else "다름"}')
    print(f'  이미지 크기 {pos:,} 바이트 / 뒤 남는 공간 {len(tail):,} 바이트 중 0 이 아닌 바이트 {sum(1 for x in tail if x):,} 개')
    for k, v in comp.items():
        print(f'    {k:14s} {len(v):>10,} 바이트  {hashlib.sha256(v).hexdigest()}')
    if full == a.STOCK['boot']:
        print('결론: boot 영역이 가이드와 완전히 같습니다.'); return 0
    if kernel_ok and patch_ok and fstab_ok:
        print('결론: 커널은 가이드가 검증한 것과 같고, 고쳐야 할 자리도 같습니다. 다른 곳은 boot 영역의 나머지 부분입니다.'); return 2
    print('결론: 커널 또는 고칠 자리가 가이드와 다릅니다. 가이드의 이미지를 그대로 쓰면 안 됩니다.'); return 3


def main():
    if len(sys.argv) > 1 and sys.argv[1] == '--boot':
        return boot_only(Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve())
    tools, backup = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    out_json = Path(sys.argv[3]) if len(sys.argv) > 3 else None
    sys.path.insert(0, str(tools / 'android'))
    sys.path.insert(0, str(tools / 'debian'))
    import plf_image
    import build_android15 as b
    import build_android15_ab326 as a
    from image_formats import read_at

    report = {'checks': {}}
    def put(name, ok, detail):
        report['checks'][name] = {'ok': ok, 'detail': detail}

    layout = plf_image.layout(backup)
    put('full_backup', bool(layout['full_image_and_both_gpts_verified']) and layout['total_sectors'] == 30539776,
        f"total_sectors={layout['total_sectors']}, both_gpts={layout['full_image_and_both_gpts_verified']}")
    parts = layout['partitions']

    with backup.open('rb') as f:
        region = {}
        for name in ('boot', 'uboot', 'vbmeta', 'trust'):
            p = parts[name]
            region[name] = read_at(f, p['start_lba'] * 512, p['bytes'])
            sha = hashlib.sha256(region[name]).hexdigest()
            put(name, sha == a.STOCK[name], f'sha256={sha} 가이드={a.STOCK[name]}')
            if name == 'boot':
                report['boot_partition_sha256'] = sha

    # boot 이미지 구조 (Android boot header v2)
    boot = region['boot']
    detail = {}
    try:
        if boot[:8] != b'ANDROID!':
            raise ValueError('ANDROID! 머리말이 아님')
        kernel_size, _, ramdisk_size, _, second_size, _, _, page, version = struct.unpack_from('<9I', boot, 8)
        recovery_size, _, header_size, dtb_size = struct.unpack_from('<IQII', boot, 1632)
        if version != 2 or page != 2048:
            raise ValueError(f'header v{version}, page {page}')
        pos, comp = page, {}
        for name, size in [('kernel', kernel_size), ('ramdisk', ramdisk_size), ('second', second_size),
                           ('recovery_dtbo', recovery_size), ('dtb', dtb_size)]:
            comp[name] = boot[pos:pos + size]
            pos += (size + page - 1) // page * page
        image_end = pos
        tail = boot[image_end:]
        detail = {
            'image_bytes': image_end,
            'image_sha256': hashlib.sha256(boot[:image_end]).hexdigest(),
            'tail_bytes': len(tail),
            'tail_all_zero': not any(tail),
            'tail_nonzero_bytes': sum(1 for x in tail if x),
            'components_sha256': {k: hashlib.sha256(v).hexdigest() for k, v in comp.items()},
        }
        kernel_sha = detail['components_sha256']['kernel']
        put('kernel', kernel_sha == '41a44d2b5458b9f25fa1e06882fa5c91d8b6dc37b91e3df9695073a983990824',
            f'sha256={kernel_sha}')
        try:
            b.patched_kernel(comp['kernel'], 'PLF00WH')
            put('kernel_patch', True, '가이드의 커널 패치가 그대로 적용됨')
        except Exception as e:  # noqa: BLE001 - 검사 결과로 보고만 한다
            put('kernel_patch', False, str(e))
        try:
            entries = b.cpio_read(gzip.decompress(comp['ramdisk']))
            b.fix_fstab(entries['fstab.rk30board'][1])
            put('ramdisk_fstab', 'init' in entries, 'fstab 의 dirsync 수정 자리가 가이드와 같음')
        except Exception as e:  # noqa: BLE001
            put('ramdisk_fstab', False, str(e))
    except Exception as e:  # noqa: BLE001
        put('boot_structure', False, str(e))
    report['boot'] = detail

    # super 안의 vendor·odm
    with tempfile.TemporaryDirectory(prefix='ab326-inspect-') as tmp:
        try:
            b.extract_logical(backup, parts['super'], Path(tmp))
            for name in ('vendor', 'odm'):
                sha = hashlib.sha256((Path(tmp) / f'{name}-stock.img').read_bytes()).hexdigest()
                put(name, sha == a.STOCK[name], f'sha256={sha} 가이드={a.STOCK[name]}')
        except Exception as e:  # noqa: BLE001
            put('super', False, str(e))

    checks = report['checks']
    others = [k for k, v in checks.items() if k != 'boot' and not v['ok']]
    if all(v['ok'] for v in checks.values()):
        verdict, code = 'all_match', 0
    elif not checks['boot']['ok'] and not others and detail and not detail['tail_all_zero']:
        verdict, code = 'boot_padding_only', 2
    elif not checks['boot']['ok'] and not others and all(
            checks.get(k, {}).get('ok') for k in ('kernel', 'kernel_patch', 'ramdisk_fstab', 'uboot', 'vbmeta',
                                                  'trust', 'vendor', 'odm', 'full_backup')):
        verdict, code = 'boot_own_components', 4
    else:
        verdict, code = 'mismatch', 3
    report['verdict'] = verdict

    print('== ab326 백업 검사 (가이드 고정값과 비교)')
    names = {'full_backup': '전체 백업', 'boot': 'boot 영역 전체(40 MiB)', 'uboot': 'U-Boot', 'vbmeta': 'vbmeta',
             'trust': 'Trust', 'kernel': '커널', 'kernel_patch': '커널 패치 자리', 'ramdisk_fstab': 'ramdisk fstab',
             'boot_structure': 'boot 구조', 'vendor': 'vendor', 'odm': 'odm', 'super': 'super'}
    for k, v in checks.items():
        print(f"  {'일치' if v['ok'] else '다름'}  {names.get(k, k)}")
    if detail:
        print(f"  boot 이미지 실제 크기 {detail['image_bytes']:,} 바이트, 뒤 남는 공간 {detail['tail_bytes']:,} 바이트 중 "
              f"0 이 아닌 바이트 {detail['tail_nonzero_bytes']:,} 개")
    print({'all_match': '결론: 모든 고정값이 가이드와 같습니다. 이미지 생성을 그대로 진행할 수 있습니다.',
           'boot_padding_only': '결론: boot 이미지 내용(커널·ramdisk 등)과 나머지 펌웨어는 가이드와 같고, '
                                'boot 영역 뒤의 남는 공간(채움값)만 다릅니다.',
           'boot_own_components': '결론: 커널과 나머지 펌웨어(U-Boot·vbmeta·Trust·vendor·odm)는 가이드와 같고, '
                                  'boot 안의 ramdisk·로고 자원·dtb 중 일부만 다릅니다. 이 부분은 이 기기 자신의 것을 그대로 씁니다.',
           'mismatch': '결론: 가이드가 검증한 펌웨어와 실제로 다른 부분이 있습니다. 이대로 진행하면 안 됩니다.'}[verdict])
    if out_json:
        out_json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    return code


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as e:  # noqa: BLE001
        print('검사 오류:', e)
        sys.exit(1)
