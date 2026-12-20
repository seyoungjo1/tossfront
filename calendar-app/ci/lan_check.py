"""CI: 같은 PC 에 일정판 LanServer(java)를 띄우고, dswcal 의 찾기·보내기가 IPv6 내부 주소(fe80::, 공유기 없는 직결)로 되는지 본다."""
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dswcal_lan as lan  # noqa: E402

data_dir = sys.argv[1]
devs = []
for _ in range(10):
    devs = lan.discover(timeout=2.0)
    if devs:
        break
    time.sleep(1)
print("찾음:", [(d["host"], d["version"]) for d in devs])
v6 = [d for d in devs if d["host"].lower().startswith("fe80")]
v4 = [d for d in devs if ":" not in d["host"]]
print("::notice title=LAN-FIND::IPv6 내부 주소 %d개 %s · IPv4 %d개 %s" % (len(v6), [d["host"] for d in v6], len(v4), [d["host"] for d in v4]))
ok = True
if not v6:
    print("::error::IPv6 내부 주소(fe80::)로 찾지 못했습니다")
    sys.exit(1)
body = json.dumps({"items": [{"text": "랜 시험 메모", "color": "green", "until": ""}], "updatedAt": 1}, ensure_ascii=False).encode("utf-8")
code, obj = lan._http(v6[0], "PUT", "/tfcal/memo", body, "123456")
bad, _ = lan._http(v6[0], "PUT", "/tfcal/memo", body, "000000")
got = open(os.path.join(data_dir, "lan-memo.json"), encoding="utf-8").read() if code == 200 else ""
print("::notice title=LAN-SEND::fe80 로 보내기 HTTP %s · 틀린 코드 HTTP %s · 받은 내용 %s" % (code, bad, got[:60]))
r = lan.send("calendar", {"data": "{\"viewentry\":[]}", "hash": "h", "updatedAt": 1, "count": 0}, "123456")
print("::notice title=LAN-SEND2::send() 결과 %s" % r)
if code != 200 or bad != 403 or "랜 시험 메모" not in got or not r.get("ok"):
    sys.exit(1)
print("모두 통과")
