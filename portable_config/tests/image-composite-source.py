"""Merged-image adapter pixel/range regression; optional real layered TIFF."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import time
import urllib.request
import zlib
from PIL import Image, TiffImagePlugin
from player_session import ROOT

parser = argparse.ArgumentParser()
parser.add_argument('--sample', type=Path)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
helper = ROOT / 'portable_config/windows/media-source.exe'
http = urllib.request.build_opener(urllib.request.ProxyHandler({}))
ready = out / 'service.json'
ready.unlink(missing_ok=True)
proc = subprocess.Popen([str(helper), '--serve', str(os.getpid()), str(ready)],
                        creationflags=subprocess.CREATE_NO_WINDOW)

def raw(path):
    return subprocess.check_output(['ffmpeg', '-v', 'error', '-i', str(path),
                                   '-frames:v', '1', '-pix_fmt', 'rgb24',
                                   '-f', 'rawvideo', '-'], timeout=25)

try:
    for _ in range(200):
        if ready.exists():
            break
        time.sleep(.025)
    base = json.loads(ready.read_text())['base']

    def url(path):
        return base + str(path).encode().hex() + '/media'

    def adapt(path):
        return http.open(url(path), timeout=15).read()

    pixels = bytes((i*29+17) % 256 for i in range(17*11*3))
    im = Image.frombytes('RGB', (17, 11), pixels)
    for compression in ('raw', 'tiff_lzw', 'packbits', 'tiff_adobe_deflate'):
        path = out / (compression+'.tif')
        tags = TiffImagePlugin.ImageFileDirectory_v2()
        tags[37724] = b'layer payload should never be exposed'*100
        tags[34675] = b'test ICC payload preserved verbatim'
        im.save(path, compression=compression, tiffinfo=tags)
        data = adapt(path)
        with Image.open(io.BytesIO(data)) as decoded:
            assert decoded.tobytes() == pixels
            assert decoded.tag_v2[34675] == tags[34675]
            assert 37724 not in decoded.tag_v2
        for start, end in [(0, 7), (3, 51), (len(data)-30, len(data)-1)]:
            request = urllib.request.Request(url(path), headers={'Range': f'bytes={start}-{end}'})
            assert http.open(request).read() == data[start:end+1]
        print(compression, 'pixels, ICC and ranges passed', flush=True)
    # PSD / PSB with RAW, PackBits and ZIP merged data, and skipped layer bytes.
    planar = b''.join(pixels[c::3] for c in range(3))
    for version in (1, 2):
        for method in (0, 1, 2, 3):
            payload = planar
            if method == 1:
                rows = [b'\x10'+planar[i:i+17] for i in range(0, len(planar), 17)]
                payload = b''.join(struct.pack('>H' if version == 1 else '>I', len(row))
                                   for row in rows)+b''.join(rows)
            elif method == 2:
                payload = zlib.compress(planar)
            elif method == 3:
                predicted = bytearray(planar)
                for row in range(33):
                    for x in range(16, 0, -1):
                        i = row*17+x
                        predicted[i] = (planar[i]-planar[i-1]) & 255
                payload = zlib.compress(predicted)
            header = b'8BPS'+struct.pack('>H', version)+bytes(6)+struct.pack('>HIIHH', 3, 11, 17, 8, 3)
            layers = bytes(4096)
            data = header+bytes(8)+struct.pack('>I' if version == 1 else '>Q', len(layers))+layers
            path = out / f'v{version}-{method}.{"psd" if version == 1 else "psb"}'
            path.write_bytes(data+struct.pack('>H', method)+payload)
            assert raw(url(path)) == pixels, path
            print(path.name, 'merged pixels passed', flush=True)
    for version in (1, 2):
        values = [v*257 for v in planar]
        predicted = list(values)
        for row in range(33):
            for x in range(16, 0, -1):
                i = row*17+x
                predicted[i] = (values[i]-values[i-1]) & 65535
        header = b'8BPS'+struct.pack('>H', version)+bytes(6)+struct.pack('>HIIHH', 3, 11, 17, 16, 3)
        data = header+bytes(8)+bytes(4 if version == 1 else 8)+b'\0\3'
        data += zlib.compress(struct.pack('>'+str(len(predicted))+'H', *predicted))
        path = out / f'16bit-{version}.{"psd" if version == 1 else "psb"}'
        path.write_bytes(data)
        result = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', url(path),
                                         '-frames:v', '1', '-pix_fmt', 'rgb48be',
                                         '-f', 'rawvideo', '-'], timeout=20)
        assert result == b''.join(struct.pack('>H', v*257) for v in pixels)
        print(path.name, '16-bit predicted merged pixels passed', flush=True)
    # BigTIFF and big-endian classic TIFF, including the 64-bit storage offsets.
    for big, endian in [(True, '<'), (False, '>')]:
        count_size, entry_size = (8, 20) if big else (2, 12)
        start = 16 if big else 8
        pixel_offset = start+count_size+9*entry_size+(8 if big else 4)+6
        bits_offset = pixel_offset-6
        tags = [(256, 4, 1, 17), (257, 4, 1, 11), (258, 3, 3, bits_offset),
                (259, 3, 1, 1), (262, 3, 1, 2), (273, 16 if big else 4, 1, pixel_offset),
                (277, 3, 1, 3), (278, 4, 1, 11), (279, 16 if big else 4, 1, len(pixels))]
        data = (b'II'+struct.pack('<HHHQ', 43, 8, 0, start)) if big else (b'MM'+struct.pack('>HI', 42, start))
        data += struct.pack(endian+('Q' if big else 'H'), len(tags))
        for tag, typ, count, value in tags:
            data += struct.pack(endian+'HH'+('Q' if big else 'I'), tag, typ, count)
            if tag == 258 and big:
                data += struct.pack('<HHH', 8, 8, 8)+bytes(2)
            elif typ == 3 and count == 1:
                data += struct.pack(endian+'H', value)+bytes(6 if big else 2)
            elif big and typ == 4:
                data += struct.pack('<I', value)+bytes(4)
            else:
                data += struct.pack(endian+('Q' if big else 'I'), value)
        data += bytes(8 if big else 4)+struct.pack(endian+'HHH', 8, 8, 8)+pixels
        path = out / f'big-{big}.tif'
        path.write_bytes(data)
        assert raw(url(path)) == pixels
        print(path.name, 'pixels passed', flush=True)
    # Bad sources must be rejected, without exposing raw layer bytes.
    bad = out / 'truncated.psb'
    bad.write_bytes(b'8BPS'+bytes(20))
    try:
        adapt(bad)
        raise AssertionError('Truncated image accepted')
    except urllib.error.HTTPError as error:
        assert error.code == 422
    if args.sample:
        sample = args.sample.resolve()
        before = sample.stat()
        started = time.monotonic()
        data = adapt(sample)
        virtual = out / 'sample-composite.tif'
        virtual.write_bytes(data)
        # Independent reference for the reported raw RGB TIFF: seek directly
        # to the merged strip, never load Photoshop's multi-gigabyte tag.
        with Image.open(io.BytesIO(data)) as decoded:
            decoded.load()
            actual = decoded.tobytes()
        with sample.open('rb') as f:
            header = f.read(8)
            endian = '<' if header[:2] == b'II' else '>'
            offset = struct.unpack(endian+'I', header[4:])[0]
            f.seek(offset)
            n = struct.unpack(endian+'H', f.read(2))[0]
            entries = [struct.unpack(endian+'HHII', f.read(12)) for _ in range(n)]
            tags = {tag: (typ, count, value) for tag, typ, count, value in entries}
            assert tags[259][2] == 1 and tags[273][1] == tags[279][1] == 1
            f.seek(tags[273][2])
            expected = f.read(tags[279][2])
        assert expected == actual
        assert (before.st_size, before.st_mtime_ns) == (sample.stat().st_size, sample.stat().st_mtime_ns)
        report = {'source_bytes': before.st_size, 'virtual_bytes': len(data),
                  'size': decoded.size, 'pixel_sha256': hashlib.sha256(actual).hexdigest(),
                  'elapsed_seconds': time.monotonic()-started}
        (out/'sample-results.json').write_text(json.dumps(report, indent=2))
        print(report, flush=True)
finally:
    proc.terminate()
    proc.wait(timeout=5)
    ready.unlink(missing_ok=True)
