"""Profile image processing in the packaged library on generated PNGs only."""
import struct
from time import perf_counter
import zlib
from smoke import request, Path, tempfile


def chunk(name, data):
    return (struct.pack('>I', len(data)) + name + data
            + struct.pack('>I', zlib.crc32(name + data)))


def sample(width, height, index):
    header = struct.pack('>IIBBBBB', width, height, 8, 0, 0, 0, 0)
    # Each pattern gets two different sizes. No metadata or real photos.
    rows = [bytes([0] + [(x * 17 + index * 13 + y * index) % 256
                        for x in range(12) for _ in range(width // 12)])
            for y in range(8) for _ in range(height // 8)]
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
            + chunk(b'IDAT', zlib.compress(b''.join(rows)))
            + chunk(b'IEND', b''))


with tempfile.TemporaryDirectory(prefix='echo-images-') as temp:
    root = Path(temp).resolve()
    images = root / 'photos'
    images.mkdir()
    for index in range(24):
        for w, h in ((1200, 800), (600, 400)):
            (images / f'{index}-{w}.png').write_bytes(sample(w, h, index))
    db = root / 'index.sqlite'
    for label in ('initial', 'repeat'):
        start = perf_counter()
        scan = request(db, 'scan', options=dict(roots=[str(images)], images=True))
        elapsed = perf_counter() - start
        assert scan['stats']['files'] == 48 and scan['stats']['skipped'] == 0
        rows = request(db, 'similar', id=scan['id'])['rows']
        assert rows
        start = perf_counter()
        frame = request(db, 'preview', id=rows[0]['a']['id'])
        assert 'image' in frame and frame['edges'] > 0
        print(f'{label} 48 PNGs {elapsed:.3f}s, first preview {(perf_counter()-start)*1000:.1f}ms')
