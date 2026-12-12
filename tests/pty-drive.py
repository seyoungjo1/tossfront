#!/usr/bin/env python3
"""가짜 터미널(pty)에서 명령을 돌리며, 출력이 잠시 멈출 때마다 입력을 한 줄씩 넣는다.
사람이 질문을 보고 답하는 것과 같은 순서가 된다. 입력 줄은 표준입력으로 받는다.
사용: printf '1\\n2\\n' | python3 pty-drive.py 명령 인자..."""
import os, pty, select, sys, time

lines = sys.stdin.read().split('\n')
if lines and lines[-1] == '':
    lines.pop()
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
out = bytearray()
last = time.time()
idle = float(os.environ.get('PTY_IDLE', '0.8'))
deadline = time.time() + float(os.environ.get('PTY_TIMEOUT', '120'))
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.1)
    if r:
        try:
            data = os.read(fd, 65536)
        except OSError:
            break
        if not data:
            break
        out += data
        # 진짜 터미널처럼 커서 위치 질문(ESC[6n)에 답한다. pwsh 는 답이 없으면 입력을 기다리며 멈춘다.
        for _ in range(data.count(b'\x1b[6n')):
            os.write(fd, b'\x1b[1;1R')
        last = time.time()
    elif time.time() - last > idle:
        if lines:
            os.write(fd, (lines.pop(0) + '\r').encode())
        last = time.time()
sys.stdout.write(out.decode('utf-8', 'replace'))
if time.time() >= deadline:
    sys.stdout.write('\n[pty-drive] 시간 초과: 프로그램을 끝냅니다\n')
    os.kill(pid, 9)
_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status))
