import json, os, sys
# 가짜: gpt 명령만. 크기로 전체 이미지인지 판단한다.
path = sys.argv[2]
total = int(os.environ['PLF_TEST_TOTAL_SECTORS'])
full = os.path.getsize(path) == total * 512
print(json.dumps({'total_sectors': total, 'full_image_and_both_gpts_verified': full and os.environ.get('FAKE_BAD_GPT') != '1'}))
