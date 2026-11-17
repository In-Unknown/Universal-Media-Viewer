// NODE_PATH must point to a node_modules directory containing sharp.
// Preserve the supplied vectors; rasterize every size independently.
const fs = require('node:fs');
const path = require('node:path');
const sharp = require('sharp');
// Optional asset subdirectory, e.g. `node build-icons.cjs groups`.
const root = process.argv[2] ? path.resolve(__dirname, process.argv[2]) : __dirname;
const sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 192, 256];
async function build(name) {
    const svg = fs.readFileSync(path.join(root, name + '.svg'));
    const entries = [], images = [];
    let offset = 6 + sizes.length * 16;
    for (const size of sizes) {
        const png = await sharp(svg, {density: 72 * size / 256}).resize(size, size).png().toBuffer();
        fs.writeFileSync(path.join(root, `${name}-${size}.png`), png);
        let payload = png;
        if (size < 256) {
            const rgba = await sharp(png).ensureAlpha().raw().toBuffer();
            const stride = Math.ceil(size / 32) * 4;
            payload = Buffer.alloc(40 + size * size * 4 + stride * size);
            payload.writeUInt32LE(40, 0); payload.writeInt32LE(size, 4); payload.writeInt32LE(size * 2, 8);
            payload.writeUInt16LE(1, 12); payload.writeUInt16LE(32, 14); payload.writeUInt32LE(size * size * 4, 20);
            for (let y=0;y<size;y++) for (let x=0;x<size;x++) {
                const src=(y*size+x)*4, dst=40+((size-1-y)*size+x)*4;
                payload[dst]=rgba[src+2]; payload[dst+1]=rgba[src+1]; payload[dst+2]=rgba[src]; payload[dst+3]=rgba[src+3];
                if (!rgba[src+3]) payload[40+size*size*4+(size-1-y)*stride+(x>>3)] |= 0x80>>(x&7);
            }
        }
        const entry = Buffer.alloc(16);
        entry[0] = entry[1] = size === 256 ? 0 : size;
        entry.writeUInt16LE(1, 4); entry.writeUInt16LE(32, 6);
        entry.writeUInt32LE(payload.length, 8); entry.writeUInt32LE(offset, 12);
        entries.push(entry); images.push(payload); offset += payload.length;
    }
    const header = Buffer.alloc(6);
    header.writeUInt16LE(1, 2); header.writeUInt16LE(sizes.length, 4);
    fs.writeFileSync(path.join(root, name + '.ico'), Buffer.concat([header, ...entries, ...images]));
}
Promise.all(['image', 'video', 'audio'].map(build)).catch(e => { console.error(e); process.exitCode = 1; });
