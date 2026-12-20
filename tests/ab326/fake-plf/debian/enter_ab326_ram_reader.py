import json, os, sys
from pathlib import Path
a = sys.argv; out = Path(a[a.index('--output') + 1]); dev = Path(os.environ['FAKE_DEV'])
log = open(os.environ['FAKE_LOG'], 'a'); log.write('enter ' + ' '.join(x for x in a[1:] if x.startswith('--')) + '\n')
assert '--execute' in a
if os.environ.get('FAKE_FAIL') == 'enter': sys.exit('Wrong mode')
assert (dev / 'product').read_text().strip() == 'USB download gadget'
out.mkdir(parents=True)
(dev / 'product').write_text('PLF00 RAM backup   \n')
ev = [{'event': 'stock_loader'}, {'event': 'reader_ready_for_restore' if '--recovery-only' in a else 'reader_verified'}]
(out / 'events.json').write_text(json.dumps(ev))
