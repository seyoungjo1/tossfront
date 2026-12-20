import json, os, sys
# 시험용 가짜 백업 검사: FAKE_INSPECT 값(기본 0)을 종료 코드로 돌려주고, 결과 json 에 가짜 boot 해시를 적는다.
open(os.environ['FAKE_LOG'], 'a').write('inspect\n')
if len(sys.argv) > 3:
    open(sys.argv[3], 'w').write(json.dumps({'boot_partition_sha256': 'ab' * 32}))
print('가짜 검사', os.environ.get('FAKE_INSPECT', '0'))
sys.exit(int(os.environ.get('FAKE_INSPECT', '0')))
