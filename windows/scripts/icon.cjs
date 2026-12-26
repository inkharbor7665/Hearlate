// ICNS 已含各分辨率的 PNG。复用原始数据，只重写 Windows 图标目录。
const fs = require('node:fs');
const path = require('node:path');
const icon = fs.readFileSync(path.join(__dirname, '../../assets/AppIcon.icns'));
const bySize = new Map();
for (let offset = 8; offset < icon.length; ) {
  const size = icon.readUInt32BE(offset + 4);
  if (size < 8 || offset + size > icon.length) throw Error('无效的 ICNS 图标');
  const image = icon.subarray(offset + 8, offset + size);
  if (image.length > 24 && image.readUInt32BE(0) === 0x89504e47) {
    const width = image.readUInt32BE(16);
    if (width <= 256 && width === image.readUInt32BE(20)) bySize.set(width, image);
  }
  offset += size;
}
if (!bySize.has(256)) throw Error('缺少 256 像素的图标');
const header = Buffer.alloc(6 + bySize.size * 16);
header.writeUInt16LE(1, 2);
header.writeUInt16LE(bySize.size, 4);
let pos = 6,
  data = header.length;
for (const [width, image] of bySize) {
  header[pos] = header[pos + 1] = width % 256;
  header.writeUInt16LE(1, pos + 4);
  header.writeUInt16LE(32, pos + 6);
  header.writeUInt32LE(image.length, pos + 8);
  header.writeUInt32LE(data, pos + 12);
  pos += 16;
  data += image.length;
}
fs.mkdirSync('build', { recursive: true });
fs.writeFileSync('build/icon.ico', Buffer.concat([header, ...bySize.values()]));
