## Minimal pure-Nim 24-bit RGB framebuffer, bitmap font, polygon rasterizer,
## and PNG encoder for automatic headless #127 visual audits (off the server tick).

import
  std/[algorithm, math],
  zippy

type
  Rgb* = tuple[r, g, b: uint8]

  RgbCanvas* = object
    w*, h*: int
    pixels*: seq[uint8]

  Pt2* = tuple[x, y: float64]

const
  PngSig = "\x89PNG\r\n\x1A\n"
  # 5x7 uppercase + digit + punctuation bitmap glyphs (5 bits/row, 7 rows).
  Glyphs = [
    (' ', [0x00'u8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),
    ('0', [0x0E'u8, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E]),
    ('1', [0x04'u8, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E]),
    ('2', [0x0E'u8, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F]),
    ('3', [0x1E'u8, 0x01, 0x01, 0x0E, 0x01, 0x01, 0x1E]),
    ('4', [0x02'u8, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02]),
    ('5', [0x1F'u8, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E]),
    ('6', [0x06'u8, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E]),
    ('7', [0x1F'u8, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08]),
    ('8', [0x0E'u8, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E]),
    ('9', [0x0E'u8, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C]),
    ('A', [0x0E'u8, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]),
    ('B', [0x1E'u8, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E]),
    ('C', [0x0E'u8, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E]),
    ('D', [0x1C'u8, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C]),
    ('E', [0x1F'u8, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F]),
    ('F', [0x1F'u8, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10]),
    ('G', [0x0E'u8, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F]),
    ('H', [0x11'u8, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]),
    ('I', [0x0E'u8, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E]),
    ('J', [0x07'u8, 0x02, 0x02, 0x02, 0x12, 0x12, 0x0C]),
    ('K', [0x11'u8, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11]),
    ('L', [0x10'u8, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F]),
    ('M', [0x11'u8, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11]),
    ('N', [0x11'u8, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11]),
    ('O', [0x0E'u8, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]),
    ('P', [0x1E'u8, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10]),
    ('Q', [0x0E'u8, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D]),
    ('R', [0x1E'u8, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11]),
    ('S', [0x0F'u8, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E]),
    ('T', [0x1F'u8, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04]),
    ('U', [0x11'u8, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]),
    ('V', [0x11'u8, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04]),
    ('W', [0x11'u8, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11]),
    ('X', [0x11'u8, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11]),
    ('Y', [0x11'u8, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04]),
    ('Z', [0x1F'u8, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F]),
    ('-', [0x00'u8, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00]),
    ('_', [0x00'u8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F]),
    ('.', [0x00'u8, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C]),
    (',', [0x00'u8, 0x00, 0x00, 0x00, 0x00, 0x04, 0x08]),
    (':', [0x00'u8, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00]),
    ('/', [0x01'u8, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10]),
    ('=', [0x00'u8, 0x00, 0x1F, 0x00, 0x1F, 0x00, 0x00]),
    ('|', [0x04'u8, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04]),
    ('(', [0x02'u8, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02]),
    (')', [0x08'u8, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08]),
    ('+', [0x00'u8, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00]),
    ('>', [0x10'u8, 0x08, 0x04, 0x02, 0x04, 0x08, 0x10]),
    ('<', [0x02'u8, 0x04, 0x08, 0x10, 0x08, 0x04, 0x02]),
    ('#', [0x0A'u8, 0x1F, 0x0A, 0x0A, 0x1F, 0x0A, 0x00])
  ]

proc makeCrcTable(): array[256, uint32] =
  ## Precompute IEEE 802.3 CRC32 lookup table for PNG chunks.
  for n in 0'u32 .. 255'u32:
    var c = n
    for _ in 0 ..< 8:
      if (c and 1'u32) != 0:
        c = 0xEDB88320'u32 xor (c shr 1)
      else:
        c = c shr 1
    result[n] = c

const CrcTable = makeCrcTable()

proc crc32(data: openArray[char]): uint32 =
  ## Compute PNG CRC32 over chunk type and payload bytes.
  var c = 0xFFFFFFFF'u32
  for ch in data:
    c = CrcTable[(c xor uint32(ord(ch))) and 0xFF'u32] xor (c shr 8)
  c xor 0xFFFFFFFF'u32

proc newCanvas*(w, h: int, bg: Rgb): RgbCanvas =
  ## Allocate a solid-filled RGB framebuffer.
  result.w = max(1, w)
  result.h = max(1, h)
  result.pixels = newSeq[uint8](result.w * result.h * 3)
  for i in 0 ..< result.w * result.h:
    let off = i * 3
    result.pixels[off] = bg.r
    result.pixels[off + 1] = bg.g
    result.pixels[off + 2] = bg.b

proc setPixel*(c: var RgbCanvas, x, y: int, col: Rgb) {.inline.} =
  ## Plot one pixel when inside canvas bounds.
  if x < 0 or x >= c.w or y < 0 or y >= c.h: return
  let off = (y * c.w + x) * 3
  c.pixels[off] = col.r
  c.pixels[off + 1] = col.g
  c.pixels[off + 2] = col.b

proc fillRect*(c: var RgbCanvas, x, y, w, h: int, col: Rgb) =
  ## Fill an axis-aligned rectangle clipped to canvas bounds.
  let
    x0 = max(0, x)
    y0 = max(0, y)
    x1 = min(c.w, x + w)
    y1 = min(c.h, y + h)
  for py in y0 ..< y1:
    var off = (py * c.w + x0) * 3
    for _ in x0 ..< x1:
      c.pixels[off] = col.r
      c.pixels[off + 1] = col.g
      c.pixels[off + 2] = col.b
      off += 3

proc drawRect*(c: var RgbCanvas, x, y, w, h: int, col: Rgb, thickness = 1) =
  ## Stroke an axis-aligned rectangle border.
  if w <= 0 or h <= 0 or thickness <= 0: return
  c.fillRect(x, y, w, thickness, col)
  c.fillRect(x, y + h - thickness, w, thickness, col)
  c.fillRect(x, y, thickness, h, col)
  c.fillRect(x + w - thickness, y, thickness, h, col)

proc drawLine*(c: var RgbCanvas, x0, y0, x1, y1: int, col: Rgb,
    clipX0 = 0, clipY0 = 0, clipX1 = -1, clipY1 = -1) =
  ## Draw a clipped Bresenham line segment.
  let
    cx1 = if clipX1 < 0: c.w else: min(c.w, clipX1)
    cy1 = if clipY1 < 0: c.h else: min(c.h, clipY1)
    dx = abs(x1 - x0)
    dy = -abs(y1 - y0)
    sx = if x0 < x1: 1 else: -1
    sy = if y0 < y1: 1 else: -1
  var
    x = x0
    y = y0
    err = dx + dy
  for _ in 0 ..< max(dx, -dy) + 2:
    if x >= clipX0 and x < cx1 and y >= clipY0 and y < cy1:
      c.setPixel(x, y, col)
    if x == x1 and y == y1: break
    let e2 = 2 * err
    if e2 >= dy:
      err += dy
      x += sx
    if e2 <= dx:
      err += dx
      y += sy

proc fillPoly*(c: var RgbCanvas, pts: openArray[Pt2], fill, edge: Rgb,
    clipX0, clipY0, clipX1, clipY1: int) =
  ## Scanline-fill a convex/simple polygon with edge strokes clipped to a viewport.
  if pts.len < 3: return
  var
    minY = float64(clipY1)
    maxY = float64(clipY0)
  for p in pts:
    if p.y < minY: minY = p.y
    if p.y > maxY: maxY = p.y
  let
    yStart = max(clipY0, int(floor(minY)))
    yEnd = min(clipY1 - 1, int(ceil(maxY)))
  if yStart <= yEnd:
    var xs: seq[float64]
    for py in yStart .. yEnd:
      let sy = float64(py) + 0.5
      xs.setLen(0)
      for i in 0 ..< pts.len:
        let
          a = pts[i]
          b = pts[(i + 1) mod pts.len]
        if (a.y <= sy and b.y > sy) or (b.y <= sy and a.y > sy):
          xs.add a.x + (sy - a.y) * (b.x - a.x) / (b.y - a.y)
      if xs.len < 2: continue
      xs.sort()
      var i = 0
      while i + 1 < xs.len:
        let
          x0 = max(clipX0, int(ceil(xs[i] - 0.5)))
          x1 = min(clipX1 - 1, int(floor(xs[i + 1] - 0.5)))
        if x0 <= x1:
          var off = (py * c.w + x0) * 3
          for _ in x0 .. x1:
            c.pixels[off] = fill.r
            c.pixels[off + 1] = fill.g
            c.pixels[off + 2] = fill.b
            off += 3
        i += 2
  for i in 0 ..< pts.len:
    let
      a = pts[i]
      b = pts[(i + 1) mod pts.len]
    c.drawLine(int(round(a.x)), int(round(a.y)), int(round(b.x)), int(round(b.y)),
      edge, clipX0, clipY0, clipX1, clipY1)

proc glyphRows(ch: char): array[7, uint8] =
  ## Look up a 5x7 uppercase glyph bitmap.
  let u = if ch in 'a'..'z': chr(ord(ch) - 32) else: ch
  for (key, rows) in Glyphs:
    if key == u: return rows
  Glyphs[0][1]

proc drawText*(c: var RgbCanvas, x, y: int, text: string, col: Rgb, scale = 1) =
  ## Render ASCII text using the built-in 5x7 bitmap font.
  let s = max(1, scale)
  var cx = x
  for ch in text:
    let rows = glyphRows(ch)
    for ry in 0 ..< 7:
      let bits = rows[ry]
      for rx in 0 ..< 5:
        if (bits and (1'u8 shl (4 - rx))) != 0:
          c.fillRect(cx + rx * s, y + ry * s, s, s, col)
    cx += 6 * s

proc putBe32(dst: var string, v: uint32) =
  ## Append a big-endian 32-bit unsigned integer to a byte string.
  dst.add chr(int((v shr 24) and 0xFF'u32))
  dst.add chr(int((v shr 16) and 0xFF'u32))
  dst.add chr(int((v shr 8) and 0xFF'u32))
  dst.add chr(int(v and 0xFF'u32))

proc appendChunk(dst: var string, tag: string, payload: string) =
  ## Encode one PNG chunk (length, 4-byte tag, payload, CRC32).
  dst.putBe32(uint32(payload.len))
  let crcStart = dst.len
  dst.add tag
  dst.add payload
  let crc = crc32(dst.toOpenArray(crcStart, dst.len - 1))
  dst.putBe32(crc)

proc encodePng*(c: RgbCanvas): string =
  ## Encode an RgbCanvas into a valid 24-bit RGB PNG binary string.
  result = PngSig
  var ihdr = newStringOfCap(13)
  ihdr.putBe32(uint32(c.w))
  ihdr.putBe32(uint32(c.h))
  ihdr.add '\x08' # 8-bit depth
  ihdr.add '\x02' # RGB color type
  ihdr.add '\x00' # deflate
  ihdr.add '\x00' # standard filter
  ihdr.add '\x00' # non-interlaced
  result.appendChunk("IHDR", ihdr)

  let stride = c.w * 3
  var raw = newStringOfCap((stride + 1) * c.h)
  for y in 0 ..< c.h:
    raw.add '\x00' # filter type 0 (None)
    let rowOff = y * stride
    for i in 0 ..< stride:
      raw.add chr(int(c.pixels[rowOff + i]))
  let compressed = compress(raw, BestSpeed, dfZlib)
  result.appendChunk("IDAT", compressed)
  result.appendChunk("IEND", "")
