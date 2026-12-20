import json, os, sys
# 가이드 생성기의 boot 고정값 줄 (설치 프로그램이 이 줄만 바꾼 사본을 만든다)
def _guide_shape(b, args, out):   # 가이드 생성기처럼 boot 해석을 부르는 줄 (설치 프로그램이 이 앞에 정리 코드를 넣는다)
    b.build_boot(args, out)


STOCK = {
    'boot': '184d6285bc53ca1ff854d9b6722fa359cb1de04bb377ef020771f87afb110d51',
}
from pathlib import Path
a = sys.argv; out = Path(a[a.index('--output') + 1])
open(os.environ['FAKE_LOG'], 'a').write('build_android ' + ('apk' if '--restore-apk-dir' in a else 'noapk') + ' ' + os.path.basename(a[0]) + ' ' + STOCK['boot'][:8] + '\n')
if os.environ.get('FAKE_FAIL') == 'build': out.mkdir(parents=True); sys.exit('Unsupported vendor build')
assert not out.exists()
out.mkdir(parents=True); (out / 'install-plan.json').write_text(json.dumps({'firmware_profile': 'ab326'}))
