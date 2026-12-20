#!/usr/bin/env python3
"""Stop 훅: 이번 턴에 사용자에게 보인 답변에 영어 문장이 섞였으면 막고, 한국어로 다시 쓰게 한다.

코드 블록(```), 백틱(`...`), 주소(http...) 안은 검사하지 않는다. 한 줄에서 한글 없이 영어 단어가
4개 이상 이어지면 영어 문장으로 본다. 같은 턴에서 이미 한 번 막혔으면(stop_hook_active) 다시 막지 않는다.
"""
import json
import re
import sys

WORD = re.compile(r"[A-Za-z][A-Za-z'’\-]*")
# 기술 이름 나열(vendor, odm, vbmeta, Trust)은 문장이 아니다. 영어 기능어가 하나라도 있어야 문장으로 본다.
FUNCTION_WORDS = {
    'a', 'an', 'the', 'is', 'are', 'was', 'were', 'be', 'been', 'it', 'its', 'this', 'that', 'these', 'those',
    'i', 'you', 'we', 'they', 'he', 'she', 'my', 'your', 'our', 'to', 'of', 'in', 'on', 'for', 'with', 'from',
    'and', 'or', 'but', 'so', 'if', 'then', 'not', 'no', 'will', 'can', 'should', 'would', 'do', 'does', 'did',
    'have', 'has', 'had', 'there', 'here', "it's", "isn't", "don't", "i'll", "i'm", "you'll", "that's", 'what',
    'which', 'when', 'where', 'how', 'why', 'now', 'just', 'only', 'also', 'still', 'already', 'into', 'as',
}


def real_user(entry):
    if entry.get('type') != 'user':
        return False
    content = (entry.get('message') or {}).get('content')
    if isinstance(content, str):
        return True
    return isinstance(content, list) and any(b.get('type') == 'text' for b in content if isinstance(b, dict))


def english_lines(text):
    text = re.sub(r'```.*?```', ' ', text, flags=re.S)
    text = re.sub(r'`[^`\n]*`', ' ', text)
    text = re.sub(r'https?://\S+', ' ', text)
    # 화면 문구·오류 원문을 따옴표로 그대로 옮긴 부분은 검사하지 않는다
    text = re.sub(r'"[^"\n]*"', ' ', text)
    text = re.sub(r'“[^”\n]*”', ' ', text)
    found = []
    for line in text.splitlines():
        # 한글이 아닌 구간마다 영어 단어가 몇 개 이어지는지 센다
        for chunk in re.split(r'[\uac00-\ud7a3\u3131-\u318e]+', line):
            words = WORD.findall(chunk)
            if len(words) >= 4 and any(w.lower() in FUNCTION_WORDS for w in words):
                found.append(line.strip()[:80])
                break
    return found


def main():
    data = json.load(sys.stdin)
    if data.get('stop_hook_active'):
        return
    path = data.get('transcript_path')
    if not path:
        return
    entries = []
    with open(path, encoding='utf-8') as f:
        for line in f:
            try:
                entries.append(json.loads(line))
            except ValueError:
                pass
    start = max((i for i, e in enumerate(entries) if real_user(e)), default=-1)
    texts = []
    for e in entries[start + 1:]:
        if e.get('type') != 'assistant':
            continue
        for b in (e.get('message') or {}).get('content') or []:
            if isinstance(b, dict) and b.get('type') == 'text':
                texts.append(b.get('text', ''))
    bad = english_lines('\n'.join(texts))
    if bad:
        reason = ('영어 문장이 섞였습니다. 같은 내용을 한국어로 다시 쓰세요 (CLAUDE.md 언어 규칙). '
                  '걸린 줄: ' + ' / '.join(bad[:3]))
        print(json.dumps({'decision': 'block', 'reason': reason}, ensure_ascii=False))


if __name__ == '__main__':
    try:
        main()
    except Exception:  # 검사 오류로 작업을 막지 않는다
        pass
