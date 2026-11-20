"""Independent source samples; never calls the viewer image reader."""
import struct
import numpy as np

def source_pixels(path, x, y, w, h):
    if path.suffix.lower() == '.exr':
        import OpenEXR, Imath
        f = OpenEXR.InputFile(str(path))
        header = f.header()
        assert not header.get('chromaticities'), 'Supply an independently color-converted reference for non-709 EXR'
        dw = header['dataWindow']
        width = dw.max.x-dw.min.x+1
        channels = [np.frombuffer(f.channel(c, Imath.PixelType(Imath.PixelType.FLOAT), y+dw.min.y, y+h-1+dw.min.y),
                                  dtype='<f4').reshape(h, width)[:, x:x+w] for c in 'RGB']
        f.close()
        linear = np.stack(channels, axis=2)
        assert np.isfinite(linear).all()
        encoded = np.where(linear <= .0031308, linear*12.92,
                           1.055*np.maximum(linear, 0)**(1/2.4)-.055)
        return np.rint(np.clip(encoded, 0, 1)*255).astype('uint8')
    with path.open('rb') as f:
        header = f.read(8)
        order = '<' if header[:2] == b'II' else '>'
        assert struct.unpack(order+'H', header[2:4])[0] == 42
        f.seek(struct.unpack(order+'I', header[4:8])[0])
        n, = struct.unpack(order+'H', f.read(2))
        table = f.read(n*12)
        tags = {}
        for i in range(n):
            entry = table[i*12:i*12+12]
            tag, kind, count = struct.unpack(order+'HHI', entry[:8])
            if tag not in (256,257,258,259,262,273,277,278,279,284,34675):
                continue
            if tag == 34675:
                raise AssertionError('This raw TIFF oracle requires untagged source; ICC tests use independent PNG references')
            code = {3:'H',4:'I'}[kind]
            length = count*struct.calcsize(code)
            if length <= 4:
                data = entry[8:8+length]
            else:
                f.seek(struct.unpack(order+'I', entry[8:12])[0]);data = f.read(length)
            tags[tag] = struct.unpack(order+code*count, data)
        width = tags[256][0]
        assert tags[258] == (8,8,8) and tags[259] == (1,) and tags[262] == (2,)
        assert tags.get(284,(1,)) == (1,) and tags[277] == (3,)
        rows = tags.get(278,(tags[257][0],))[0]
        result = np.empty((h,w,3), dtype='uint8')
        for j in range(h):
            row = y+j
            f.seek(tags[273][row//rows]+((row%rows)*width+x)*3)
            result[j] = np.frombuffer(f.read(w*3),dtype='uint8').reshape(w,3)
        return result
