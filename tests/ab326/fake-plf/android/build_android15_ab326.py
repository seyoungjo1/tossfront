import json, os, sys
from pathlib import Path
a = sys.argv; out = Path(a[a.index('--output') + 1])
open(os.environ['FAKE_LOG'], 'a').write('build_android ' + ('apk' if '--restore-apk-dir' in a else 'noapk') + '\n')
if os.environ.get('FAKE_FAIL') == 'build': out.mkdir(parents=True); sys.exit('Unsupported vendor build')
assert not out.exists()
out.mkdir(parents=True); (out / 'install-plan.json').write_text(json.dumps({'firmware_profile': 'ab326'}))
