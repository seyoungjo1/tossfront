#!/usr/bin/env bash
# Builds a release and puts it on the download page together with version.json, which installed apps read to update themselves.
#   TFCAL_KEYSTORE=… TFCAL_KEYSTORE_PASSWORD=… calendar-app/release.sh 1.10.0 "what changed (Korean, shown on the page)"
# It does not commit or push: every board installs what is pushed, so run the CI checks first.
set -euo pipefail
V=$1; NOTE=$2; cd "$(dirname "$0")"; D=../calendar/download; BT=$(ls -d "${ANDROID_HOME:?}"/build-tools/*/ | sort -V | tail -1)
SIGNER=159478e9400536e826657662c1b7aac52bcb6f1b5246829e3b9c7fb904038314
"${GRADLE:-gradle}" --no-daemon -q assembleRelease "-PappVersion=$V"
A=app/build/outputs/apk/release/app-release.apk
"$BT/apksigner" verify --print-certs "$A" 2>/dev/null | grep -q "$SIGNER" || { echo "서명 키가 다릅니다 — 배포하지 않습니다"; exit 1; }
CODE=$("$BT/aapt" dump badging "$A" 2>/dev/null | sed -nE "1s/.*versionCode='([0-9]+)'.*/\1/p")
cp "$A" "$D/tossfront-calendar.apk"; cp "$A" "../tossfront-calendar-$V.apk"
V=$V NOTE=$NOTE CODE=$CODE python3 - "$D" <<'PY'
import hashlib, json, os, re, sys
d = sys.argv[1]; v, note, code = os.environ['V'], os.environ['NOTE'], int(os.environ['CODE'])
old = json.load(open(d + '/version.json')) if os.path.exists(d + '/version.json') else {'code': 0}
assert code > old['code'] or old.get('version') == v, f"버전이 올라가지 않았습니다: {old} → {code}"
json.dump({'version': v, 'code': code, 'sha256': hashlib.sha256(open(d + '/tossfront-calendar.apk', 'rb').read()).hexdigest(), 'file': 'tossfront-calendar.apk', 'note': note},
          open(d + '/version.json', 'w'), ensure_ascii=False, indent=1)
p = d + '/index.html'; s = open(p, encoding='utf-8').read()
s, n = re.subn(r'버전 <b>[\d.]+</b>', f'버전 <b>{v}</b>', s); assert n == 1
if f'<small>{v}:' not in s: s = s.replace('<small>', f'<small>{v}: {note} · ', 1)
open(p, 'w', encoding='utf-8').write(s)
PY
cat "$D/version.json"
