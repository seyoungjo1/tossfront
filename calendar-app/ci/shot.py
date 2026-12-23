"""Prints a small screenshot into the CI log as "SHOT <name> <base64 jpeg>"."""
import base64, io, subprocess, sys
from PIL import Image
im = Image.open(io.BytesIO(subprocess.run(['adb', 'exec-out', 'screencap', '-p'], capture_output=True).stdout)).convert('RGB')
im.thumbnail((300, 480)); b = io.BytesIO(); im.save(b, 'JPEG', quality=45)
print('SHOT', sys.argv[1], base64.b64encode(b.getvalue()).decode())
