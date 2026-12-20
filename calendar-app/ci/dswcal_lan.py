# dswcal/dswcal/lan.py 의 시험용 사본 (cost-analyzer 저장소) — 일정판 LanServer 와 짝이 맞는지 CI 에서 확인한다
"""토스 프론트로 랜 케이블 직접 보내기 — PC ─ (썬더볼트 허브 랜 포트) ─ 토스 프론트 처럼 공유기 없이 이어도 된다.

일정판 APK 가 두 가지를 열어 둔다 (calendar-app LanServer.java 와 짝):
  찾기  UDP 8687  "TFCAL?" → "TFCAL!{app, version, name, port}"
  받기  TCP 8686  PUT /tfcal/calendar · /tfcal/memo   머리 X-TFCal-Key: 연결 코드(일정판 [설정] 에 나오는 6자리)

공유기가 없으면 주소를 나눠 주는 곳(DHCP)이 없으므로, 케이블을 꽂으면 양쪽에 저절로 생기는 IPv6 내부 주소(fe80::)로 찾는다:
모든 랜 카드로 ff02::1(같은 선의 모든 기기)에 "TFCAL?" 를 보내고, 답한 곳의 주소(+ 어느 랜 카드인지)로 그대로 TCP 연결.
IPv4 주소가 있는 경우(인터넷 연결 공유 · 고정 IP)를 위해 IPv4 브로드캐스트에도 같이 보낸다. 표준 라이브러리만 쓴다.
"""
from __future__ import annotations

import json
import select
import socket
import time
from typing import Any

FIND_PORT = 8687
HTTP_PORT = 8686


class LanError(Exception):
    pass


def _ifindexes() -> list[int]:
    try:
        return [i for i, name in socket.if_nameindex() if not name.lower().startswith(("lo", "loopback"))]
    except (OSError, AttributeError):
        return []


def _ipv4_broadcasts() -> list[str]:
    out = {"255.255.255.255"}
    try:
        for fam, _t, _p, _c, sa in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = sa[0]
            if not ip.startswith("127."):
                out.add(".".join(ip.split(".")[:3] + ["255"]))          # /24 로 본다 (인터넷 연결 공유는 192.168.137.x)
    except OSError:
        pass
    return sorted(out)


def discover(timeout: float = 1.5, find_port: int = FIND_PORT, extra_hosts: tuple[str, ...] = ()) -> list[dict[str, Any]]:
    """같은 선의 일정판을 찾는다 → [{host, addr(연결용 주소 튜플), port, name, version}] (IPv4 먼저)."""
    socks: list[socket.socket] = []
    msg = b"TFCAL?"
    try:
        s6 = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        try:
            s6.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 1)
        except OSError:
            pass
        sent6 = 0
        for idx in _ifindexes():
            try:
                s6.sendto(msg, ("ff02::1", find_port, 0, idx))
                sent6 += 1
            except OSError:
                pass
        for h in extra_hosts:
            if ":" in h:
                try:
                    s6.sendto(msg, (h, find_port, 0, 0))
                except OSError:
                    pass
        socks.append(s6)
    except OSError:
        pass
    try:
        s4 = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s4.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for b in _ipv4_broadcasts() + [h for h in extra_hosts if ":" not in h]:
            try:
                s4.sendto(msg, (b, find_port))
            except OSError:
                pass
        socks.append(s4)
    except OSError:
        pass
    found: dict[str, dict[str, Any]] = {}
    end = time.time() + timeout
    try:
        while socks and time.time() < end:
            r, _w, _x = select.select(socks, [], [], max(0.0, end - time.time()))
            for s in r:
                try:
                    data, addr = s.recvfrom(2048)
                except OSError:
                    continue
                if not data.startswith(b"TFCAL!"):
                    continue
                try:
                    info = json.loads(data[6:].decode("utf-8"))
                except ValueError:
                    continue
                if info.get("app") != "tfcal":
                    continue
                host = addr[0]
                key = host + ("%%%d" % addr[3] if len(addr) > 3 and addr[3] else "")
                found.setdefault(key, {"host": key, "addr": addr, "port": int(info.get("port") or HTTP_PORT),
                                       "name": str(info.get("name") or ""), "version": str(info.get("version") or "")})
                end = min(end, time.time() + 0.4)                       # 하나 찾으면 다른 길(IPv4·IPv6) 답만 잠깐 더 기다린다
    finally:
        for s in socks:
            s.close()
    return sorted(found.values(), key=lambda d: (":" in d["host"], d["host"]))


def _http(dev: dict[str, Any], method: str, path: str, body: bytes, key: str, timeout: float = 30) -> tuple[int, dict[str, Any]]:
    addr = dev["addr"]
    v6 = ":" in addr[0]
    s = socket.socket(socket.AF_INET6 if v6 else socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(timeout)
    try:
        s.connect((addr[0], dev["port"], 0, addr[3]) if v6 else (addr[0], dev["port"]))
        head = ("%s %s HTTP/1.1\r\nHost: tfcal\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %d\r\n"
                "X-TFCal-Key: %s\r\nConnection: close\r\n\r\n" % (method, path, len(body), key)).encode("ascii")
        s.sendall(head + body)
        chunks = []
        while True:
            c = s.recv(65536)
            if not c:
                break
            chunks.append(c)
    finally:
        s.close()
    raw = b"".join(chunks)
    head_b, _, rest = raw.partition(b"\r\n\r\n")
    try:
        code = int(head_b.split(b" ", 2)[1])
    except (IndexError, ValueError):
        raise LanError("일정판의 응답을 읽지 못했습니다") from None
    try:
        obj = json.loads(rest.decode("utf-8")) if rest else {}
    except ValueError:
        obj = {}
    return code, obj


def check_code(code: str) -> str:
    c = (code or "").strip()
    if c and not (len(c) == 6 and c.isdigit()):
        raise LanError("연결 코드는 일정판 [설정] 에 나오는 숫자 6자리입니다")
    return c


def send(name: str, payload: dict[str, Any], code: str, find_port: int = FIND_PORT, extra_hosts: tuple[str, ...] = (),
         timeout: float = 1.5) -> dict[str, Any]:
    """name(calendar|memo) 을 같은 선의 일정판에 보낸다 → {ok, to, error}"""
    if not code:
        return {"ok": False, "error": "연결 코드가 없습니다 — 일정판 [설정] 의 6자리를 cert.bat 화면에 넣으세요"}
    devs = discover(timeout=timeout, find_port=find_port, extra_hosts=extra_hosts)
    if not devs:
        return {"ok": False, "error": "랜으로 토스 프론트를 찾지 못했습니다 — 케이블 연결과 일정판 앱이 켜져 있는지 확인하세요"}
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    last = ""
    for d in devs:
        try:
            code_, obj = _http(d, "PUT", "/tfcal/" + name, body, code)
        except (OSError, LanError) as e:
            last = "%s: %s" % (d["host"], e)
            continue
        if code_ == 200:
            return {"ok": True, "to": d["host"], "bytes": len(body)}
        if code_ == 403:
            return {"ok": False, "error": "연결 코드가 다릅니다 — 일정판 [설정] 의 6자리를 다시 넣으세요"}
        last = "%s: HTTP %d %s" % (d["host"], code_, obj.get("error") or "")
    return {"ok": False, "error": "보내지 못했습니다 (%s)" % last}
