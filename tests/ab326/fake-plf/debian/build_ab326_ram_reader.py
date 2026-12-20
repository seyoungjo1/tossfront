import os, sys
from pathlib import Path
a = sys.argv; out = Path(a[a.index('--output') + 1])
if os.environ.get('FAKE_FAIL') == 'reader-build': sys.exit('Only the exact ab326 U-Boot is supported')
out.mkdir(parents=True); (out / 'RAM_ONLY_reader.uimg').write_bytes(b'reader')
open(os.environ['FAKE_LOG'], 'a').write('build_reader\n')
