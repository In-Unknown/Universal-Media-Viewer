// Regenerate Windows cursors from the editable SVGs: node build-cursors.cjs
// Requires sharp. Every DPI size is rendered from vectors, never upscaled.
const fs = require('node:fs');
const path = require('node:path');
const sharp = require('sharp');
const sizes = [32, 40, 48, 64, 80, 96, 128];
async function build(name) {
    const svg = fs.readFileSync(path.join(__dirname, name + '.svg'));
    const entries = [], images = [];
    let offset = 6 + sizes.length * 16;
    for (const size of sizes) {
        // Windows CUR uses a bottom-up 32-bit DIB plus a 1-bit AND mask.
        const rgba = await sharp(svg, { density: 72 * size / 64 }).resize(size, size).ensureAlpha().raw().toBuffer();
        const maskStride = Math.ceil(size / 32) * 4;
        const dib = Buffer.alloc(40 + size * size * 4 + maskStride * size);
        dib.writeUInt32LE(40, 0);
        dib.writeInt32LE(size, 4); dib.writeInt32LE(size * 2, 8);
        dib.writeUInt16LE(1, 12); dib.writeUInt16LE(32, 14);
        dib.writeUInt32LE(size * size * 4, 20);
        for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
            const src = (y * size + x) * 4;
            const dst = 40 + ((size - 1 - y) * size + x) * 4;
            dib[dst] = rgba[src + 2]; dib[dst + 1] = rgba[src + 1];
            dib[dst + 2] = rgba[src]; dib[dst + 3] = rgba[src + 3];
            if (!rgba[src + 3]) dib[40 + size * size * 4 + (size - 1 - y) * maskStride + (x >> 3)] |= 0x80 >> (x & 7);
        }
        const entry = Buffer.alloc(16);
        entry[0] = entry[1] = size;
        entry.writeUInt16LE(Math.round(31 * size / 64), 4);
        entry.writeUInt16LE(Math.round(33 * size / 64), 6);
        entry.writeUInt32LE(dib.length, 8); entry.writeUInt32LE(offset, 12);
        entries.push(entry); images.push(dib); offset += dib.length;
    }
    const header = Buffer.alloc(6);
    header.writeUInt16LE(2, 2); header.writeUInt16LE(sizes.length, 4);
    fs.writeFileSync(path.join(__dirname, name + '.cur'), Buffer.concat([header, ...entries, ...images]));
}
Promise.all(['grab', 'grabbing'].map(build)).catch(error => { console.error(error); process.exitCode = 1; });
