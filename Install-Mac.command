#!/bin/bash
# 토스 프론트 올인원 OS 설치 프로그램 (macOS) — Finder 에서 더블클릭하면 터미널에서 열립니다.
cd "$(dirname "$0")" || exit 1
exec bash ./installer/tossfront.sh "$@"
