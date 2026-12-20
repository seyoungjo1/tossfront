import os, sys
from pathlib import Path
mode = sys.argv[1]; dev = Path(os.environ['FAKE_DEV'])
open(os.environ['FAKE_LOG'], 'a').write('flash ' + ' '.join(sys.argv[1:2] + [x for x in sys.argv[2:] if x.startswith('--erase')]) + '\n')
assert (dev / 'product').read_text().strip() == 'PLF00 RAM backup'
if os.environ.get('FAKE_FAIL') == 'flash-' + mode: sys.exit('Readback differs; stop and restore')
print('ok', mode)
