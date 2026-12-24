"""Build-time only. Only modify the staged copy of the Xe module."""
from pathlib import Path
from hashlib import sha256
from subprocess import check_output
import sys

STOCK = '6a00a51e53a133c806a68436468cbfb57ff55f69613651e790825225ed16bfce'
PATCH = '5c25951b473d4de4215938a83fc92b2888b7f7db6a0f8dc72ef02b4e01dd4872'
MARKER = b'Applying PSR2 minimum SU Y granularity of 8 quirk'

def native_fix(data):
    # The upstream proposal uses DEVICE_ID_ANY, our local patch uses B080.
    ids = bytes.fromhex('72 1d 00 00 24 24 00 00 94 0b d5') + bytes(6)
    return MARKER in data and any(dev + ids in data for dev in
                                  (bytes(4), bytes.fromhex('80 b0 00 00')))

def select(root, version):
    root = root.resolve()
    module = (root / 'usr/lib/modules' / version / 'kernel/drivers/gpu/drm/xe/xe.ko.zst').resolve()
    if root == Path('/') or not module.is_relative_to(root) or not module.is_file():
        return False
    def info(path, field):
        return check_output(['modinfo', '-F', field, path]).strip()
    if info(module, 'name') != b'xe' or info(module, 'vermagic').split()[0] != version.encode():
        return False
    if version != '7.3.9_1' or sha256(module.read_bytes()).hexdigest() != STOCK:
        return native_fix(check_output(['zstd', '-dc', module]))
    patch = Path('/usr/local/lib/conchy/tm2424/7.3.9_1/xe.ko.zst')
    raw = check_output(['zstd', '-dc', patch])
    if sha256(raw).hexdigest() != PATCH or not native_fix(raw):
        return False
    if any(info(module, key) != info(patch, key) for key in ('name', 'vermagic', 'depends')):
        return False
    tmp = module.with_suffix('.tmp')
    tmp.write_bytes(patch.read_bytes())
    tmp.replace(module)
    return True

if __name__ == '__main__':
    sys.exit(0 if select(Path(sys.argv[1]), sys.argv[2]) else 1)
