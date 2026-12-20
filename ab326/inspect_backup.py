#!/usr/bin/env python3
"""ab326 백업 검사 (PC 의 파일만 읽음, 기기·인터넷 사용 안 함).

가이드의 이미지 생성기(build_android15_ab326.py)가 고정해 둔 값과 이 기기 백업을 하나씩 비교해,
이미지 생성이 통과할지, 막힌다면 어디가 왜 다른지 알려 준다.

특히 boot 영역(40 MiB) 해시가 다를 때, 실제 boot 이미지 구성요소(커널·ramdisk·dtb 등)는 같고
이미지 뒤의 남는 공간(채움값)만 다른 것인지 가려낸다. 생성기는 구성요소만 꺼내 새 boot 를 만들고
남는 공간은 0 으로 채우므로, 채움값만 다르면 만들어지는 결과는 같다.

사용: python3 inspect_backup.py <plf-tools 폴더> <emmc.img> [결과 json]
종료 코드: 0 = 모든 고정값 일치, 2 = boot 채움값만 다름(나머지 일치), 3 = 그 밖의 불일치, 1 = 검사 오류
"""
import gzip
import hashlib
import json
import struct
import sys
import tempfile
from pathlib import Path


def main():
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
