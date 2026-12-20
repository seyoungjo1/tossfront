import os, sys
# 시험용 가짜 백업 검사: FAKE_INSPECT 값(기본 0)을 종료 코드로 돌려준다.
open(os.environ['FAKE_LOG'], 'a').write('inspect\n')
print('가짜 검사', os.environ.get('FAKE_INSPECT', '0'))
sys.exit(int(os.environ.get('FAKE_INSPECT', '0')))
