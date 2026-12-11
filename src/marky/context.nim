## Reusable flat-arena Markdown parser context for near-zero-allocation
## repeated parsing (e.g. Silky / Runway streaming frames).

type
  TextSpan* = object
    ## Byte range [start, start + len) inside MarkyContext.buf.
    start*: int32
    len*: int32

  FlatNode* = object
    ## Value-type AST node stored in MarkyContext.nodes (no heap pointers).
    kind*: NodeKind
    level*: uint8              ## Heading: 1 to 6.
    alignment*: TableAlignment ## TableCell: column alignment.
    header*: bool              ## TableCell: whether in header row.
    depth: uint8               ## Bounded inline wrapper depth.
    firstChild*: int32         ## First child index in ctx.nodes, or -1.
    lastChild*: int32          ## Last child index in ctx.nodes, or -1.
    nextSibling*: int32        ## Next sibling index in ctx.nodes, or -1.
    text*: TextSpan            ## Text, Code, CodeBlock.
    info*: TextSpan            ## CodeBlock: info string.
    url*: TextSpan             ## Link, Image, Embed.
    alt*: TextSpan             ## Image: plain-text alt.
    title*: TextSpan           ## Link, Image, Embed: optional title.

  FlatOpener = object
    kind: NodeKind
    index: int32
    active: bool
    marker: char
    count: int32
    canClose: bool
    sourcePos: int32

  FlatLinkTarget = object
    url: TextSpan
    title: TextSpan

  FlatQuoteTail = object
    paragraph: bool
    reference: bool
    fence: int32
    fenceDepth: int32
    table: bool
    tableHeader: TextSpan
    tableDepth: int32

  MarkyContext* = object
    ## Reusable parser context. Calling ctx.parse(text) resets lengths and
    ## refills the existing node and text arenas without reallocating.
    nodes*: seq[FlatNode]
    buf*: string
    lines: seq[TextSpan]
    quoteLines: seq[TextSpan]
    paraLines: seq[TextSpan]
    inlineNodes: seq[int32]
    openers: seq[FlatOpener]
    cellSpans: seq[TextSpan]
    alignments: seq[TableAlignment]
    refKeys: seq[TextSpan]
    refTargets: seq[FlatLinkTarget]
    backtickPos: seq[int32]
    backtickLen: seq[int32]
    backtickIndexed: bool
    tableCells: int

proc initMarkyContext*(nodeCap = 256, bufCap = 4096): MarkyContext {.gcsafe, raises: [].} =
  ## Creates a reusable MarkyContext with optional initial capacities.
  result.nodes = newSeqOfCap[FlatNode](nodeCap)
  result.buf = newStringOfCap(bufCap)
  result.lines = newSeqOfCap[TextSpan](64)
  result.inlineNodes = newSeqOfCap[int32](64)
  result.openers = newSeqOfCap[FlatOpener](MaxNesting)

template spanView*(ctx: MarkyContext, span: TextSpan): openArray[char] =
  ## Zero-copy view of a TextSpan inside ctx.buf.
  if span.len > 0:
    ctx.buf.toOpenArray(span.start.int, span.start.int + span.len.int - 1)
  else:
    ctx.buf.toOpenArray(0, -1)

proc spanText*(ctx: MarkyContext, span: TextSpan): string {.gcsafe, raises: [].} =
  ## Copies a TextSpan out of ctx.buf as an owned string.
  if span.len <= 0:
    return ""
  result = newString(span.len.int)
  copyMem(addr result[0], unsafeAddr ctx.buf[span.start.int], span.len.int)

iterator children*(ctx: MarkyContext, nodeIdx: int32): int32 {.inline.} =
  ## Iterates child node indices of nodeIdx without allocating.
  var cur = ctx.nodes[nodeIdx].firstChild
  while cur >= 0:
    yield cur
    cur = ctx.nodes[cur].nextSibling

proc childCount*(ctx: MarkyContext, nodeIdx: int32): int {.gcsafe, raises: [].} =
  ## Counts direct children of nodeIdx.
  var cur = ctx.nodes[nodeIdx].firstChild
  while cur >= 0:
    inc result
    cur = ctx.nodes[cur].nextSibling

proc addFlatNode(ctx: var MarkyContext, kind: NodeKind): int32 {.inline.} =
  result = ctx.nodes.len.int32
  ctx.nodes.add(FlatNode(
    kind: kind,
    firstChild: -1,
    lastChild: -1,
    nextSibling: -1
  ))

proc appendFlatChild(ctx: var MarkyContext, parent, child: int32) {.inline.} =
  ctx.nodes[child].nextSibling = -1
  let last = ctx.nodes[parent].lastChild
  if last < 0:
    ctx.nodes[parent].firstChild = child
  else:
    ctx.nodes[last].nextSibling = child
  ctx.nodes[parent].lastChild = child

proc appendBufSlice(ctx: var MarkyContext, s, e: int) {.inline.} =
  let n = e - s
  if n <= 0:
    return
  let oldLen = ctx.buf.len
  ctx.buf.setLen(oldLen + n)
  copyMem(addr ctx.buf[oldLen], unsafeAddr ctx.buf[s], n)

proc appendBufStr(ctx: var MarkyContext, s: string) {.inline.} =
  if s.len > 0:
    let oldLen = ctx.buf.len
    ctx.buf.setLen(oldLen + s.len)
    copyMem(addr ctx.buf[oldLen], unsafeAddr s[0], s.len)

proc trimSpan(buf: string, s: TextSpan, leading = true, trailing = true): TextSpan {.inline.} =
  var a = s.start.int
  var b = a + s.len.int
  if leading:
    while a < b and buf[a] in {' ', '\t', '\n', '\r'}:
      inc a
  if trailing:
    while b > a and buf[b - 1] in {' ', '\t', '\n', '\r'}:
      dec b
  TextSpan(start: a.int32, len: (b - a).int32)

proc isBlankSpan(buf: string, s: TextSpan): bool {.inline.} =
  let b = s.start.int + s.len.int
  for i in s.start.int ..< b:
    if buf[i] notin {' ', '\t', '\n', '\r'}:
      return false
  true

proc spanEquals(buf: string, a, b: TextSpan): bool {.inline.} =
  if a.len != b.len:
    return false
  if a.len == 0:
    return true
  equalMem(unsafeAddr buf[a.start.int], unsafeAddr buf[b.start.int], a.len.int)

proc spanStartsWith(buf: string, s: int, e: int, prefix: string): bool {.inline.} =
  if e - s < prefix.len:
    return false
  for i in 0 ..< prefix.len:
    if buf[s + i] != prefix[i]:
      return false
  true

proc spanStartsWithAsciiLower(buf: string, s: int, e: int, prefix: string): bool {.inline.} =
  if e - s < prefix.len:
    return false
  for i in 0 ..< prefix.len:
    var c = buf[s + i]
    if c in {'A' .. 'Z'}:
      c = chr(c.ord + 32)
    if c != prefix[i]:
      return false
  true

proc isSafeUrlSpan(buf: string, span: TextSpan): bool {.gcsafe, raises: [].} =
  let s = span.start.int
  let e = s + span.len.int
  for i in s ..< e:
    let c = buf[i]
    if c < ' ' or c == '\127':
      return false
  if spanStartsWithAsciiLower(buf, s, e, "http://") or
      spanStartsWithAsciiLower(buf, s, e, "https://") or
      spanStartsWithAsciiLower(buf, s, e, "mailto:"):
    return true
  for i in s ..< e:
    let c = buf[i]
    if c == ':':
      return false
    if c in {'/', '?', '#'}:
      return true
  true

proc isExternalUrlSpan(buf: string, span: TextSpan): bool {.inline.} =
  let s = span.start.int
  let e = s + span.len.int
  spanStartsWithAsciiLower(buf, s, e, "http://") or
    spanStartsWithAsciiLower(buf, s, e, "https://")

proc unescapeSpan(ctx: var MarkyContext, s, e: int): TextSpan =
  ## Returns [s, e) zero-copy if no escapable backslash exists, else appends to ctx.buf.
  var hasEscape = false
  var i = s
  while i < e:
    if ctx.buf[i] == '\\' and i + 1 < e and ctx.buf[i + 1] in Escapable:
      hasEscape = true
      break
    inc i
  if not hasEscape:
    return TextSpan(start: s.int32, len: (e - s).int32)
  let outStart = ctx.buf.len.int32
  i = s
  while i < e:
    if ctx.buf[i] == '\\' and i + 1 < e and ctx.buf[i + 1] in Escapable:
      inc i
    ctx.buf.add(ctx.buf[i])
    inc i
  TextSpan(start: outStart, len: ctx.buf.len.int32 - outStart)

proc referenceKeySpan(ctx: var MarkyContext, s, e: int): TextSpan =
  ## Normalizes a reference label into ctx.buf (lowercased, collapsed whitespace).
  let outStart = ctx.buf.len.int32
  var i = s
  var inSpace = true
  while i < e:
    var c = ctx.buf[i]
    if c == '\\' and i + 1 < e and ctx.buf[i + 1] in Escapable:
      inc i
      c = ctx.buf[i]
    if c in {' ', '\t', '\n', '\r', '\v', '\f'}:
      inSpace = true
      inc i
      continue
    if inSpace and ctx.buf.len.int32 > outStart:
      ctx.buf.add(' ')
    inSpace = false
    if c in {'A' .. 'Z'}:
      ctx.buf.add(chr(c.ord + 32))
      inc i
    elif c.ord < 128:
      ctx.buf.add(c)
      inc i
    else:
      let r = runeAt(ctx.buf, i)
      let step = runeLenAt(ctx.buf, i)
      let lowered = toLower(r)
      if lowered.int32 == r.int32:
        ctx.appendBufSlice(i, i + step)
      else:
        ctx.appendBufStr(toUTF8(lowered))
      i += step
  TextSpan(start: outStart, len: ctx.buf.len.int32 - outStart)

proc findRef(ctx: MarkyContext, key: TextSpan): int {.inline.} =
  for i in 0 ..< ctx.refKeys.len:
    if spanEquals(ctx.buf, ctx.refKeys[i], key):
      return i
  -1

proc skipWsSpan(buf: string, pos: var int, e: int) {.inline.} =
  while pos < e and buf[pos] in Whitespace:
    inc pos

proc scanDestinationSpan(
  ctx: var MarkyContext,
  pos: var int,
  e: int,
  url: var TextSpan
): bool =
  let start = pos
  if pos < e and ctx.buf[pos] == '<':
    inc pos
    let first = pos
    while pos < e:
      if pos - first > MaxUrlLength or ctx.buf[pos] in {'<', '\n', '\r'}:
        return false
      if ctx.buf[pos] == '>':
        url = ctx.unescapeSpan(first, pos)
        inc pos
        return true
      if ctx.buf[pos] == '\\' and pos + 1 < e and ctx.buf[pos + 1] in Escapable:
        inc pos
      inc pos
    return false
  var depth = 0
  while pos < e:
    let c = ctx.buf[pos]
    if pos - start > MaxUrlLength:
      return false
    if c in Whitespace:
      break
    if c < ' ' or c == '\127':
      return false
    if c == '\\' and pos + 1 < e and ctx.buf[pos + 1] in Escapable:
      pos += 2
      continue
    if c == '(':
      inc depth
    elif c == ')':
      if depth == 0:
        break
      dec depth
    inc pos
  if depth != 0 or pos - start > MaxUrlLength:
    return false
  url = ctx.unescapeSpan(start, pos)
  true

proc scanTitleSpan(
  ctx: var MarkyContext,
  pos: var int,
  e: int,
  title: var TextSpan
): bool =
  if pos >= e or ctx.buf[pos] notin {'"', '\'', '('}:
    return false
  let closing = if ctx.buf[pos] == '(': ')' else: ctx.buf[pos]
  inc pos
  let first = pos
  while pos < e:
    if ctx.buf[pos] == '\\' and pos + 1 < e and ctx.buf[pos + 1] in Escapable:
      pos += 2
      continue
    if ctx.buf[pos] == closing:
      title = ctx.unescapeSpan(first, pos)
      inc pos
      return true
    if closing == ')' and ctx.buf[pos] == '(':
      return false
    inc pos
  false

proc scanTargetSpan(
  ctx: var MarkyContext,
  start: int,
  e: int,
  target: var FlatLinkTarget
): int =
  var pos = start + 1
  skipWsSpan(ctx.buf, pos, e)
  if not ctx.scanDestinationSpan(pos, e, target.url):
    return -1
  let beforeSpace = pos
  skipWsSpan(ctx.buf, pos, e)
  if pos < e and ctx.buf[pos] != ')':
    if pos == beforeSpace or not ctx.scanTitleSpan(pos, e, target.title):
      return -1
    skipWsSpan(ctx.buf, pos, e)
  if pos < e and ctx.buf[pos] == ')':
    return pos + 1
  -1

proc scanLabelSpan(buf: string, start: int, e: int): int =
  var pos = start + 1
  let limit = min(e, start + 1001)
  while pos < limit:
    if buf[pos] == '\\' and pos + 1 < e and buf[pos + 1] in Escapable:
      pos += 2
      continue
    if buf[pos] == ']':
      return pos
    if buf[pos] == '[':
      return -1
    inc pos
  -1

proc extractYoutubeIdSpan(buf: string, start: int, e: int): TextSpan =
  var i = start
  while i < e and buf[i] in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '-', '_'}:
    inc i
  if i - start == 11:
    return TextSpan(start: start.int32, len: 11)
  TextSpan()

proc youtubeIdSpan(buf: string, span: TextSpan): TextSpan =
  let s = span.start.int
  let e = s + span.len.int
  for prefix in YoutubePathPrefixes:
    if spanStartsWith(buf, s, e, prefix):
      return extractYoutubeIdSpan(buf, s + prefix.len, e)
  for prefix in YoutubeWatchPrefixes:
    if spanStartsWith(buf, s, e, prefix):
      var pos = s + prefix.len
      while pos < e:
        if spanStartsWith(buf, pos, e, "v="):
          return extractYoutubeIdSpan(buf, pos + 2, e)
        var amp = -1
        for k in pos ..< e:
          if buf[k] == '&':
            amp = k
            break
        if amp < 0:
          break
        pos = amp + 1
      return TextSpan()
  TextSpan()

proc appendPlainTextFlat(ctx: var MarkyContext, nodeIdx: int32) =
  var cur = ctx.nodes[nodeIdx].firstChild
  while cur >= 0:
    case ctx.nodes[cur].kind
    of NodeKind.Text, NodeKind.Code:
      let t = ctx.nodes[cur].text
      ctx.appendBufSlice(t.start.int, t.start.int + t.len.int)
    of NodeKind.SoftBreak, NodeKind.HardBreak:
      ctx.buf.add(' ')
    else:
      ctx.appendPlainTextFlat(cur)
    cur = ctx.nodes[cur].nextSibling

proc plainTextSpanFlat(ctx: var MarkyContext, nodeIdx: int32): TextSpan =
  let outStart = ctx.buf.len.int32
  ctx.appendPlainTextFlat(nodeIdx)
  TextSpan(start: outStart, len: ctx.buf.len.int32 - outStart)

proc adjacentRuneSpan(buf: string, s, e, pos: int, before: bool): Rune {.inline.} =
  var index = pos
  if before:
    dec index
    while index > s and (buf[index].ord and 0xC0) == 0x80:
      dec index
  if index < s or index >= e:
    return Rune(32)
  if buf[index].ord < 128:
    return Rune(buf[index].ord)
  runeAt(buf, index)

proc isWhitespaceRuneFast(r: Rune): bool {.inline.} =
  let v = r.int
  if v < 128:
    return v.char in {' ', '\t', '\n', '\r', '\v', '\f'}
  isWhiteSpace(r)

proc isPunctuationRuneFast(r: Rune): bool {.inline.} =
  let v = r.int
  if v < 128:
    return v.char in Escapable
  v in 0x2000 .. 0x206F or v in 0x2E00 .. 0x2E7F or
    v in 0x3000 .. 0x303F or v in 0xFF01 .. 0xFF0F or
    v in 0xFF1A .. 0xFF20 or v in 0xFF3B .. 0xFF40 or
    v in 0xFF5B .. 0xFF65

proc flushFlatLiteral(
  ctx: var MarkyContext,
  litStart: var int,
  litEnd: int,
  pendingStart: var int32
) {.inline.} =
  if pendingStart >= 0:
    if litStart < litEnd:
      ctx.appendBufSlice(litStart, litEnd)
    let len = ctx.buf.len.int32 - pendingStart
    if len > 0:
      let nodeIdx = ctx.addFlatNode(NodeKind.Text)
      ctx.nodes[nodeIdx].text = TextSpan(start: pendingStart, len: len)
      ctx.inlineNodes.add(nodeIdx)
    pendingStart = -1
    litStart = litEnd
  elif litStart < litEnd:
    let nodeIdx = ctx.addFlatNode(NodeKind.Text)
    ctx.nodes[nodeIdx].text = TextSpan(start: litStart.int32, len: (litEnd - litStart).int32)
    ctx.inlineNodes.add(nodeIdx)
    litStart = litEnd

proc pushFlatPendingChar(
  ctx: var MarkyContext,
  litStart: var int,
  litEnd: int,
  pendingStart: var int32,
  c: char
) {.inline.} =
  if pendingStart < 0:
    pendingStart = ctx.buf.len.int32
    if litStart < litEnd:
      ctx.appendBufSlice(litStart, litEnd)
  elif litStart < litEnd:
    ctx.appendBufSlice(litStart, litEnd)
  litStart = litEnd
  ctx.buf.add(c)

proc pushFlatOpener(
  ctx: var MarkyContext,
  kind: NodeKind,
  literalSpan: TextSpan,
  sourcePos: int
) =
  if ctx.openers.len >= MaxNesting:
    raise newException(MarkyError, "Inline nesting deeper than " & $MaxNesting)
  let nodeIdx = ctx.addFlatNode(NodeKind.Text)
  ctx.nodes[nodeIdx].text = literalSpan
  ctx.openers.add(FlatOpener(
    kind: kind,
    index: ctx.inlineNodes.len.int32,
    active: true,
    sourcePos: sourcePos.int32
  ))
  ctx.inlineNodes.add(nodeIdx)

proc findFlatOpener(ctx: MarkyContext, kinds: set[NodeKind]): int {.inline.} =
  for i in countdown(ctx.openers.high, 0):
    if ctx.openers[i].kind in kinds and ctx.openers[i].active:
      return i
  -1

proc wrapFlatChildren(
  ctx: var MarkyContext,
  wrapperIdx: int32,
  fromIdx: int
) =
  var maxDepth: uint8 = 0
  for i in fromIdx ..< ctx.inlineNodes.len:
    let childIdx = ctx.inlineNodes[i]
    let d = ctx.nodes[childIdx].depth + 1
    if d > maxDepth:
      maxDepth = d
    ctx.appendFlatChild(wrapperIdx, childIdx)
  if maxDepth.int > MaxNesting:
    raise newException(MarkyError, "Inline nesting deeper than " & $MaxNesting)
  ctx.nodes[wrapperIdx].depth = maxDepth

proc closeFlatLink(
  ctx: var MarkyContext,
  openerIndex: int,
  target: FlatLinkTarget
) =
  let opener = ctx.openers[openerIndex]
  let kind = opener.kind
  let embedId =
    if kind == NodeKind.Image:
      youtubeIdSpan(ctx.buf, target.url)
    else:
      TextSpan()
  var wrapperIdx: int32
  if embedId.len > 0:
    wrapperIdx = ctx.addFlatNode(NodeKind.Embed)
    let urlStart = ctx.buf.len.int32
    ctx.appendBufStr("https://www.youtube.com/embed/")
    ctx.appendBufSlice(embedId.start.int, embedId.start.int + embedId.len.int)
    ctx.nodes[wrapperIdx].url = TextSpan(start: urlStart, len: ctx.buf.len.int32 - urlStart)
    ctx.nodes[wrapperIdx].title = target.title
  else:
    wrapperIdx = ctx.addFlatNode(kind)
    ctx.nodes[wrapperIdx].url = target.url
    ctx.nodes[wrapperIdx].title = target.title
  var first = opener.index.int + 1
  var last = ctx.inlineNodes.len
  while last > first and ctx.nodes[ctx.inlineNodes[last - 1]].kind == NodeKind.SoftBreak:
    dec last
  while first < last and ctx.nodes[ctx.inlineNodes[first]].kind == NodeKind.SoftBreak:
    inc first
  var maxDepth: uint8 = 0
  for i in first ..< last:
    let childIdx = ctx.inlineNodes[i]
    let d = ctx.nodes[childIdx].depth + 1
    if d > maxDepth:
      maxDepth = d
    ctx.appendFlatChild(wrapperIdx, childIdx)
  if maxDepth.int > MaxNesting:
    raise newException(MarkyError, "Inline nesting deeper than " & $MaxNesting)
  ctx.nodes[wrapperIdx].depth = maxDepth
  ctx.inlineNodes.setLen(opener.index.int)
  ctx.inlineNodes.add(wrapperIdx)
  ctx.openers.setLen(openerIndex)
  if kind == NodeKind.Image:
    if embedId.len == 0:
      ctx.nodes[wrapperIdx].alt = ctx.plainTextSpanFlat(wrapperIdx)
    ctx.nodes[wrapperIdx].firstChild = -1
    ctx.nodes[wrapperIdx].lastChild = -1
  else:
    for i in 0 ..< ctx.openers.len:
      if ctx.openers[i].kind == NodeKind.Link:
        ctx.openers[i].active = false

proc indexFlatBackticks(ctx: var MarkyContext, pos, e: int) =
  ctx.backtickIndexed = true
  ctx.backtickPos.setLen(0)
  ctx.backtickLen.setLen(0)
  var i = pos
  while i < e:
    if ctx.buf[i] == '`':
      let start = i
      while i < e and ctx.buf[i] == '`':
        inc i
      ctx.backtickPos.add(start.int32)
      ctx.backtickLen.add((i - start).int32)
    else:
      inc i

proc parseFlatCodeSpan(
  ctx: var MarkyContext,
  pos: var int,
  e: int,
  litStart: var int,
  pendingStart: var int32
): bool =
  var n = 0
  while pos + n < e and ctx.buf[pos + n] == '`':
    inc n
  if not ctx.backtickIndexed:
    ctx.indexFlatBackticks(pos, e)
  # Binary search first backtick run after pos
  var lo = 0
  var hi = ctx.backtickPos.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    if ctx.backtickPos[mid].int <= pos:
      lo = mid + 1
    else:
      hi = mid
  var closing = -1
  for idx in lo ..< ctx.backtickPos.len:
    if ctx.backtickLen[idx].int == n:
      closing = ctx.backtickPos[idx].int
      break
  if closing < 0:
    return false
  ctx.flushFlatLiteral(litStart, pos, pendingStart)
  let rawStart = pos + n
  let rawEnd = closing
  var hasNewline = false
  for k in rawStart ..< rawEnd:
    if ctx.buf[k] == '\n':
      hasNewline = true
      break
  var span: TextSpan
  if not hasNewline:
    var a = rawStart
    var b = rawEnd
    if b - a >= 2 and ctx.buf[a] == ' ' and ctx.buf[b - 1] == ' ':
      var allSpaces = true
      for k in a ..< b:
        if ctx.buf[k] != ' ':
          allSpaces = false
          break
      if not allSpaces:
        inc a
        dec b
    span = TextSpan(start: a.int32, len: (b - a).int32)
  else:
    let outStart = ctx.buf.len.int32
    for k in rawStart ..< rawEnd:
      let ch = ctx.buf[k]
      ctx.buf.add(if ch == '\n': ' ' else: ch)
    var a = outStart.int
    var b = ctx.buf.len
    if b - a >= 2 and ctx.buf[a] == ' ' and ctx.buf[b - 1] == ' ':
      var allSpaces = true
      for k in a ..< b:
        if ctx.buf[k] != ' ':
          allSpaces = false
          break
      if not allSpaces:
        inc a
        dec b
    span = TextSpan(start: a.int32, len: (b - a).int32)
  let nodeIdx = ctx.addFlatNode(NodeKind.Code)
  ctx.nodes[nodeIdx].text = span
  ctx.inlineNodes.add(nodeIdx)
  pos = closing + n
  litStart = pos
  true

proc parseFlatDelimiters(
  ctx: var MarkyContext,
  s, e: int,
  pos: var int,
  litStart: var int,
  pendingStart: var int32
) =
  let
    marker = ctx.buf[pos]
    start = pos
  while pos < e and ctx.buf[pos] == marker:
    inc pos
  let
    count = pos - start
    before = adjacentRuneSpan(ctx.buf, s, e, start, true)
    after = adjacentRuneSpan(ctx.buf, s, e, pos, false)
    beforeWs = isWhitespaceRuneFast(before)
    afterWs = isWhitespaceRuneFast(after)
    beforePunct = isPunctuationRuneFast(before)
    afterPunct = isPunctuationRuneFast(after)
    left = not afterWs and (not afterPunct or beforeWs or beforePunct)
    right = not beforeWs and (not beforePunct or afterWs or afterPunct)
    canOpen = left and (marker != '_' or not right or beforePunct)
    canClose = right and (marker != '_' or not left or afterPunct)
  var remaining = count
  if marker == '~' and count != 2:
    return
  if canClose:
    while remaining > 0:
      var found = -1
      for i in countdown(ctx.openers.high, 0):
        let opener = ctx.openers[i]
        if opener.kind in {NodeKind.Link, NodeKind.Image}:
          break
        if opener.marker != marker:
          continue
        if marker != '~' and (opener.canClose or canOpen) and
          (opener.count.int + remaining) mod 3 == 0 and
          (opener.count.int mod 3 != 0 or remaining mod 3 != 0):
            continue
        found = i
        break
      if found < 0:
        break
      ctx.flushFlatLiteral(litStart, start, pendingStart)
      let
        opener = ctx.openers[found]
        used = if opener.count >= 2 and remaining >= 2: 2 else: 1
        kind =
          if marker == '~': NodeKind.Strikethrough
          elif used == 2: NodeKind.Strong
          else: NodeKind.Emphasis
        wrapperIdx = ctx.addFlatNode(kind)
      ctx.wrapFlatChildren(wrapperIdx, opener.index.int + 1)
      let leftover = opener.count.int - used
      if leftover > 0:
        ctx.inlineNodes.setLen(opener.index.int + 1)
        let openerNodeIdx = ctx.inlineNodes[opener.index.int]
        ctx.nodes[openerNodeIdx].text.len = leftover.int32
        ctx.openers.setLen(found + 1)
        ctx.openers[found].count = leftover.int32
      else:
        ctx.inlineNodes.setLen(opener.index.int)
        ctx.openers.setLen(found)
      ctx.inlineNodes.add(wrapperIdx)
      remaining -= used
      litStart = pos
  if remaining > 0:
    if canOpen:
      ctx.flushFlatLiteral(litStart, start, pendingStart)
      ctx.pushFlatOpener(
        NodeKind.Emphasis,
        TextSpan(start: (pos - remaining).int32, len: remaining.int32),
        pos - remaining
      )
      ctx.openers[^1].marker = marker
      ctx.openers[^1].count = remaining.int32
      ctx.openers[^1].canClose = canClose
      litStart = pos
    elif litStart == pos:
      # Some delimiters were consumed by closing; emit remaining as literal
      let remSpan = TextSpan(start: (pos - remaining).int32, len: remaining.int32)
      let nodeIdx = ctx.addFlatNode(NodeKind.Text)
      ctx.nodes[nodeIdx].text = remSpan
      ctx.inlineNodes.add(nodeIdx)

proc addFlatAutolink(
  ctx: var MarkyContext,
  labelSpan: TextSpan,
  urlSpan: TextSpan
) =
  let linkIdx = ctx.addFlatNode(NodeKind.Link)
  ctx.nodes[linkIdx].url = urlSpan
  ctx.nodes[linkIdx].depth = 1
  let textIdx = ctx.addFlatNode(NodeKind.Text)
  ctx.nodes[textIdx].text = labelSpan
  ctx.appendFlatChild(linkIdx, textIdx)
  ctx.inlineNodes.add(linkIdx)

proc flatAngleAutolink(
  ctx: var MarkyContext,
  e: int,
  pos: var int,
  litStart: var int,
  pendingStart: var int32
): bool =
  if ctx.findFlatOpener({NodeKind.Link, NodeKind.Image}) >= 0:
    return false
  let start = pos + 1
  var finish = start
  while finish < e and finish - start <= MaxUrlLength:
    let c = ctx.buf[finish]
    if c in Whitespace or c < ' ' or c == '<':
      return false
    if c == '>':
      break
    inc finish
  if finish >= e or finish - start > MaxUrlLength or ctx.buf[finish] != '>':
    return false
  var colon = -1
  for k in start ..< finish:
    if ctx.buf[k] == ':':
      colon = k - start
      break
  var valid = colon in 2 .. 32 and ctx.buf[start] in Letters
  if valid:
    for i in 1 ..< colon:
      if ctx.buf[start + i] notin Letters + Digits + {'+', '-', '.'}:
        valid = false
        break
  let labelSpan = TextSpan(start: start.int32, len: (finish - start).int32)
  var urlSpan = labelSpan
  if not valid:
    var at = -1
    var secondAt = false
    for k in start ..< finish:
      if ctx.buf[k] == '@':
        if at < 0:
          at = k - start
        else:
          secondAt = true
          break
    valid = at > 0 and at + 1 < finish - start and not secondAt
    if valid:
      for k in start ..< finish:
        let c = ctx.buf[k]
        if c notin Letters + Digits + {'!', '#', '$', '%', '&', '\'', '*',
          '+', '-', '/', '=', '?', '^', '_', '`', '{', '|', '}', '~', '.', '@'}:
            valid = false
            break
      if valid:
        if 7 + (finish - start) > MaxUrlLength:
          return false
  if not valid or urlSpan.len > MaxUrlLength:
    return false
  ctx.flushFlatLiteral(litStart, pos, pendingStart)
  if urlSpan.len == labelSpan.len and colon notin 2 .. 32:
    let outStart = ctx.buf.len.int32
    ctx.appendBufStr("mailto:")
    ctx.appendBufSlice(start, finish)
    urlSpan = TextSpan(start: outStart, len: ctx.buf.len.int32 - outStart)
  ctx.addFlatAutolink(labelSpan, urlSpan)
  pos = finish + 1
  litStart = pos
  true

proc flatBareAutolink(
  ctx: var MarkyContext,
  s, e: int,
  pos: var int,
  litStart: var int,
  pendingStart: var int32
): bool =
  if ctx.findFlatOpener({NodeKind.Link, NodeKind.Image}) >= 0:
    return false
  if pos > s and
    ctx.buf[pos - 1] notin Whitespace + {'(', '[', '*', '_', '~', '"', '\''}:
      return false
  if pos > s + 1 and ctx.buf[pos - 2] == ']' and ctx.buf[pos - 1] == '(':
    return false
  var prefix = 0
  if spanStartsWith(ctx.buf, pos, e, "https://"):
    prefix = 8
  elif spanStartsWith(ctx.buf, pos, e, "http://"):
    prefix = 7
  elif spanStartsWith(ctx.buf, pos, e, "www."):
    prefix = 4
  else:
    return false
  var finish = pos + prefix
  while finish < e and ctx.buf[finish] notin Whitespace + {'<', '>'}:
    if ctx.buf[finish] < ' ' or finish - pos > MaxUrlLength:
      return false
    inc finish
  var
    opens = 0
    closes = 0
  for i in pos ..< finish:
    if ctx.buf[i] == '(':
      inc opens
    elif ctx.buf[i] == ')':
      inc closes
  while finish > pos + prefix:
    let c = ctx.buf[finish - 1]
    if c in {'?', '!', '.', ',', ':', ';', '*', '_', '~', '"', '\'', ']'}:
      dec finish
    elif c == ')' and closes > opens:
      dec finish
      dec closes
    else:
      break
  if finish <= pos + prefix or finish - pos > MaxUrlLength:
    return false
  if prefix == 4:
    var hasDot = false
    for k in pos + 4 ..< finish:
      if ctx.buf[k] == '.':
        hasDot = true
        break
    if not hasDot:
      return false
  let labelSpan = TextSpan(start: pos.int32, len: (finish - pos).int32)
  if prefix == 4 and 8 + (finish - pos) > MaxUrlLength:
    return false
  ctx.flushFlatLiteral(litStart, pos, pendingStart)
  var urlSpan = labelSpan
  if prefix == 4:
    let outStart = ctx.buf.len.int32
    ctx.appendBufStr("https://")
    ctx.appendBufSlice(pos, finish)
    urlSpan = TextSpan(start: outStart, len: ctx.buf.len.int32 - outStart)
  ctx.addFlatAutolink(labelSpan, urlSpan)
  pos = finish
  litStart = pos
  true

proc mergeFlatTextChildren(ctx: var MarkyContext, parentIdx: int32) =
  ## Merges neighbouring Text nodes in-place along the child linked list.
  var cur = ctx.nodes[parentIdx].firstChild
  while cur >= 0:
    let next = ctx.nodes[cur].nextSibling
    if ctx.nodes[cur].kind == NodeKind.Text and next >= 0 and
      ctx.nodes[next].kind == NodeKind.Text:
        let a = ctx.nodes[cur].text
        let b = ctx.nodes[next].text
        if a.start + a.len == b.start:
          ctx.nodes[cur].text.len += b.len
        else:
          let outStart = ctx.buf.len.int32
          ctx.appendBufSlice(a.start.int, a.start.int + a.len.int)
          ctx.appendBufSlice(b.start.int, b.start.int + b.len.int)
          ctx.nodes[cur].text = TextSpan(
            start: outStart,
            len: ctx.buf.len.int32 - outStart
          )
        let afterNext = ctx.nodes[next].nextSibling
        ctx.nodes[cur].nextSibling = afterNext
        if afterNext < 0:
          ctx.nodes[parentIdx].lastChild = cur
        continue
    if ctx.nodes[cur].firstChild >= 0:
      ctx.mergeFlatTextChildren(cur)
    cur = next

const
  InlineSpecial = block:
    var t: array[char, bool]
    for c in {'\\', '`', '\n', '*', '_', '~', '!', '[', ']', '<', 'h', 'w'}:
      t[c] = true
    t

proc parseFlatInlines(ctx: var MarkyContext, parentIdx: int32, span: TextSpan) =
  if span.len <= 0:
    return
  let
    s = span.start.int
    e = s + span.len.int
  ctx.inlineNodes.setLen(0)
  ctx.openers.setLen(0)
  ctx.backtickIndexed = false
  var
    pos = s
    litStart = s
    pendingStart: int32 = -1
  while pos < e:
    while pos < e and not InlineSpecial[ctx.buf[pos]]:
      inc pos
    if pos >= e:
      break
    let c = ctx.buf[pos]
    let next = if pos + 1 < e: ctx.buf[pos + 1] else: '\0'
    if c in {'h', 'w'}:
      if ctx.flatBareAutolink(s, e, pos, litStart, pendingStart):
        continue
      inc pos
      continue
    case c
    of '\\':
      if next in Escapable:
        ctx.pushFlatPendingChar(litStart, pos, pendingStart, next)
        pos += 2
        litStart = pos
      elif next == '\n':
        ctx.flushFlatLiteral(litStart, pos, pendingStart)
        ctx.inlineNodes.add(ctx.addFlatNode(NodeKind.HardBreak))
        pos += 2
        litStart = pos
      else:
        inc pos
    of '`':
      if not ctx.parseFlatCodeSpan(pos, e, litStart, pendingStart):
        while pos < e and ctx.buf[pos] == '`':
          inc pos
    of '\n':
      # Check trailing spaces before \n
      var hard = false
      if pendingStart >= 0:
        if litStart < pos:
          ctx.appendBufSlice(litStart, pos)
        litStart = pos
        let pLen = ctx.buf.len - pendingStart.int
        if pLen >= 2 and ctx.buf[ctx.buf.len - 1] == ' ' and ctx.buf[ctx.buf.len - 2] == ' ':
          hard = true
        while ctx.buf.len > pendingStart.int and
          ctx.buf[ctx.buf.len - 1] in {' ', '\t', '\r'}:
            ctx.buf.setLen(ctx.buf.len - 1)
        ctx.flushFlatLiteral(litStart, pos, pendingStart)
      else:
        let rLen = pos - litStart
        if rLen >= 2 and ctx.buf[pos - 1] == ' ' and ctx.buf[pos - 2] == ' ':
          hard = true
        var trimmedEnd = pos
        while trimmedEnd > litStart and ctx.buf[trimmedEnd - 1] in {' ', '\t', '\r'}:
          dec trimmedEnd
        ctx.flushFlatLiteral(litStart, trimmedEnd, pendingStart)
      ctx.inlineNodes.add(ctx.addFlatNode(
        if hard: NodeKind.HardBreak else: NodeKind.SoftBreak
      ))
      inc pos
      litStart = pos
    of '*', '_', '~':
      ctx.parseFlatDelimiters(s, e, pos, litStart, pendingStart)
    of '!':
      if next == '[':
        ctx.flushFlatLiteral(litStart, pos, pendingStart)
        ctx.pushFlatOpener(NodeKind.Image, TextSpan(start: pos.int32, len: 2), pos)
        pos += 2
        litStart = pos
      else:
        inc pos
    of '[':
      ctx.flushFlatLiteral(litStart, pos, pendingStart)
      ctx.pushFlatOpener(NodeKind.Link, TextSpan(start: pos.int32, len: 1), pos)
      inc pos
      litStart = pos
    of ']':
      ctx.flushFlatLiteral(litStart, pos, pendingStart)
      let opener = ctx.findFlatOpener({NodeKind.Link, NodeKind.Image})
      var
        target: FlatLinkTarget
        finish = -1
      if opener >= 0:
        if next == '(':
          finish = ctx.scanTargetSpan(pos + 1, e, target)
        if finish < 0 and ctx.refKeys.len > 0:
          let
            opening = ctx.openers[opener]
            labelStart = opening.sourcePos.int +
              (if opening.kind == NodeKind.Image: 2 else: 1)
          var
            lblS = labelStart
            lblE = pos
            after = pos + 1
            validLabel = true
          if next == '[':
            let closing = scanLabelSpan(ctx.buf, after, e)
            if closing >= 0:
              if closing > after + 1:
                lblS = after + 1
                lblE = closing
              after = closing + 1
            else:
              validLabel = false
          if validLabel:
            let key = ctx.referenceKeySpan(lblS, lblE)
            if key.len > 0:
              let refIdx = ctx.findRef(key)
              if refIdx >= 0:
                target = ctx.refTargets[refIdx]
                finish = after
      if finish >= 0:
        ctx.closeFlatLink(opener, target)
        pos = finish
        litStart = pos
      else:
        if opener >= 0:
          ctx.openers.delete(opener)
        litStart = pos
        inc pos
    of '<':
      if not ctx.flatAngleAutolink(e, pos, litStart, pendingStart):
        inc pos
    else:
      inc pos
  ctx.flushFlatLiteral(litStart, e, pendingStart)
  for idx in ctx.inlineNodes:
    ctx.appendFlatChild(parentIdx, idx)
  ctx.mergeFlatTextChildren(parentIdx)

proc flatHeadingLevel(buf: string, s: TextSpan): int {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var n = 0
  while a + n < b and buf[a + n] == '#':
    inc n
  if n in 1 .. 6 and (a + n == b or buf[a + n] == ' '):
    return n
  0

proc flatBulletStart(buf: string, s: TextSpan): int {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var i = 0
  while a + i < b and i < 3 and buf[a + i] == ' ':
    inc i
  if a + i < b and buf[a + i] in {'*', '-'}:
    if a + i + 1 == b:
      return i + 1
    if buf[a + i + 1] == ' ':
      return i + 2
  -1

proc flatIsThematicBreak(buf: string, s: TextSpan): bool {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var first = a
  while first < b and buf[first] == ' ':
    inc first
  if first - a > 3 or first >= b or buf[first] notin {'-', '*', '_'}:
    return false
  let marker = buf[first]
  var count = 0
  for i in first ..< b:
    if buf[i] == marker:
      inc count
    elif buf[i] notin {' ', '\t'}:
      return false
  count >= 3

proc flatFenceLength(buf: string, s: TextSpan): int {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var first = a
  while first < b and buf[first] == ' ':
    inc first
  if first - a > 3 or first >= b or buf[first] != '`':
    return 0
  var last = b
  while last > first and buf[last - 1] in {' ', '\t', '\r', '\n'}:
    dec last
  var n = 0
  while first + n < last and buf[first + n] == '`':
    inc n
  if n >= 3:
    for i in first + n ..< last:
      if buf[i] == '`':
        return 0
    return n
  0

proc flatIsFenceClose(buf: string, s: TextSpan, n: int): bool {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var first = a
  while first < b and buf[first] == ' ':
    inc first
  if first - a > 3 or first >= b or buf[first] != '`':
    return false
  var last = b
  while last > first and buf[last - 1] in {' ', '\t', '\r', '\n'}:
    dec last
  if last - first < n:
    return false
  for i in first ..< last:
    if buf[i] != '`':
      return false
  true

proc flatSetextLevel(buf: string, s: TextSpan): int {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var first = a
  while first < b and buf[first] == ' ':
    inc first
  if first - a > 3:
    return 0
  var last = b
  while last > first and buf[last - 1] in {' ', '\t', '\r', '\n'}:
    dec last
  if last == first:
    return 0
  let ch = buf[first]
  if ch notin {'=', '-'}:
    return 0
  for i in first + 1 ..< last:
    if buf[i] != ch:
      return 0
  if ch == '=': 1 else: 2

proc flatQuoteStart(buf: string, s: TextSpan): int {.inline.} =
  let
    a = s.start.int
    b = a + s.len.int
  var first = a
  while first < b and buf[first] == ' ':
    inc first
  if first - a > 3 or first >= b or buf[first] != '>':
    return -1
  inc first
  if first < b and buf[first] in {' ', '\t'}:
    inc first
  first - a

proc flatParseReferenceLine(
  ctx: var MarkyContext,
  line: TextSpan,
  key: var TextSpan,
  target: var FlatLinkTarget,
  hasTitle: var bool
): bool =
  let
    a = line.start.int
    b = a + line.len.int
  var first = a
  while first < b and ctx.buf[first] == ' ':
    inc first
  if first - a > 3 or first >= b or ctx.buf[first] != '[':
    return false
  let closing = scanLabelSpan(ctx.buf, first, b)
  if closing < 0 or closing + 1 >= b or ctx.buf[closing + 1] != ':':
    return false
  key = ctx.referenceKeySpan(first + 1, closing)
  if key.len == 0:
    return false
  var pos = closing + 2
  skipWsSpan(ctx.buf, pos, b)
  let destStart = pos
  if not ctx.scanDestinationSpan(pos, b, target.url) or pos == destStart:
    return false
  let beforeSpace = pos
  skipWsSpan(ctx.buf, pos, b)
  hasTitle = false
  if pos < b:
    if pos == beforeSpace or not ctx.scanTitleSpan(pos, b, target.title):
      return false
    skipWsSpan(ctx.buf, pos, b)
    if pos != b:
      return false
    hasTitle = true
  true

proc flatReferenceDefinition(
  ctx: var MarkyContext,
  lineBase, lineEnd, index: int
): int =
  let line =
    if lineBase < 0: ctx.lines[index]
    else: ctx.quoteLines[lineBase + index]
  var
    key: TextSpan
    target: FlatLinkTarget
    hasTitle = false
  if not ctx.flatParseReferenceLine(line, key, target, hasTitle):
    return 0
  result = 1
  if not hasTitle and index + 1 < lineEnd:
    let next =
      if lineBase < 0: ctx.lines[index + 1]
      else: ctx.quoteLines[lineBase + index + 1]
    var titlePos = next.start.int
    let nextEnd = titlePos + next.len.int
    skipWsSpan(ctx.buf, titlePos, nextEnd)
    var title: TextSpan
    if ctx.scanTitleSpan(titlePos, nextEnd, title):
      skipWsSpan(ctx.buf, titlePos, nextEnd)
      if titlePos == nextEnd:
        target.title = title
        result = 2
  if ctx.findRef(key) < 0:
    ctx.refKeys.add(key)
    ctx.refTargets.add(target)

proc flatSplitTableRow(ctx: var MarkyContext, line: TextSpan): bool =
  ## Splits line into ctx.cellSpans. Returns true if structural pipe was seen.
  ctx.cellSpans.setLen(0)
  let content = trimSpan(ctx.buf, line)
  let
    a = content.start.int
    b = a + content.len.int
  var
    pos = a
    cellStart = a
    hasEscPipe = false
    trailing = false
    pipes = false
  if pos < b and ctx.buf[pos] == '|':
    pipes = true
    inc pos
    cellStart = pos
    if pos == b:
      return true
  while pos < b:
    trailing = false
    if ctx.buf[pos] == '\\' and pos + 1 < b:
      if ctx.buf[pos + 1] == '|':
        hasEscPipe = true
      pos += 2
    elif ctx.buf[pos] == '|':
      if not hasEscPipe:
        ctx.cellSpans.add(trimSpan(ctx.buf, TextSpan(
          start: cellStart.int32, len: (pos - cellStart).int32
        )))
      else:
        let outStart = ctx.buf.len.int32
        var k = cellStart
        while k < pos:
          if ctx.buf[k] == '\\' and k + 1 < pos:
            if ctx.buf[k + 1] != '|':
              ctx.buf.add('\\')
            ctx.buf.add(ctx.buf[k + 1])
            k += 2
          else:
            ctx.buf.add(ctx.buf[k])
            inc k
        ctx.cellSpans.add(trimSpan(ctx.buf, TextSpan(
          start: outStart, len: ctx.buf.len.int32 - outStart
        )))
      pipes = true
      trailing = true
      inc pos
      cellStart = pos
      hasEscPipe = false
    else:
      inc pos
  if not trailing:
    if not hasEscPipe:
      ctx.cellSpans.add(trimSpan(ctx.buf, TextSpan(
        start: cellStart.int32, len: (b - cellStart).int32
      )))
    else:
      let outStart = ctx.buf.len.int32
      var k = cellStart
      while k < b:
        if ctx.buf[k] == '\\' and k + 1 < b:
          if ctx.buf[k + 1] != '|':
            ctx.buf.add('\\')
          ctx.buf.add(ctx.buf[k + 1])
          k += 2
        else:
          ctx.buf.add(ctx.buf[k])
          inc k
      ctx.cellSpans.add(trimSpan(ctx.buf, TextSpan(
        start: outStart, len: ctx.buf.len.int32 - outStart
      )))
  pipes

proc couldBeTableDelimiter(buf: string, s: TextSpan): bool {.inline.} =
  ## Fast pre-filter: delimiter rows only contain '-', ':', '|', and whitespace.
  let
    a = s.start.int
    b = a + s.len.int
  var hasDash = false
  for i in a ..< b:
    let c = buf[i]
    if c == '-':
      hasDash = true
    elif c notin {':', '|', ' ', '\t', '\r'}:
      return false
  hasDash

proc flatTableColumns(ctx: var MarkyContext, header, delimiter: TextSpan): bool =
  ## Fills ctx.alignments if header + delimiter form a valid table.
  ctx.alignments.setLen(0)
  if not couldBeTableDelimiter(ctx.buf, delimiter):
    return false
  let headPipes = ctx.flatSplitTableRow(header)
  let headCount = ctx.cellSpans.len
  if headCount == 0:
    return false
  let rulePipes = ctx.flatSplitTableRow(delimiter)
  if not (headPipes or rulePipes) or ctx.cellSpans.len != headCount:
    return false
  for cell in ctx.cellSpans:
    let
      a = cell.start.int
      b = a + cell.len.int
    if a == b:
      ctx.alignments.setLen(0)
      return false
    var
      first = a
      finish = b
    let
      left = ctx.buf[first] == ':'
      right = ctx.buf[finish - 1] == ':'
    if left: inc first
    if right: dec finish
    if finish <= first:
      ctx.alignments.setLen(0)
      return false
    for i in first ..< finish:
      if ctx.buf[i] != '-':
        ctx.alignments.setLen(0)
        return false
    ctx.alignments.add(
      if left and right: CenterAlignment
      elif left: LeftAlignment
      elif right: RightAlignment
      else: DefaultAlignment
    )
  true

proc flatTableContinuation(buf: string, line: TextSpan): bool {.inline.} =
  not isBlankSpan(buf, line) and flatHeadingLevel(buf, line) == 0 and
    flatBulletStart(buf, line) < 0 and flatFenceLength(buf, line) == 0 and
    not flatIsThematicBreak(buf, line) and flatQuoteStart(buf, line) < 0

proc flatParagraphContinuation(buf: string, line: TextSpan): bool {.inline.} =
  not isBlankSpan(buf, line) and flatHeadingLevel(buf, line) == 0 and
    flatBulletStart(buf, line) < 0 and flatFenceLength(buf, line) == 0 and
    not flatIsThematicBreak(buf, line) and flatSetextLevel(buf, line) == 0 and
    flatQuoteStart(buf, line) < 0

proc flatTableRow(
  ctx: var MarkyContext,
  line: TextSpan,
  alignStart, alignCount: int,
  header = false
): int32 =
  result = ctx.addFlatNode(NodeKind.TableRow)
  discard ctx.flatSplitTableRow(line)
  for i in 0 ..< alignCount:
    let cellIdx = ctx.addFlatNode(NodeKind.TableCell)
    ctx.nodes[cellIdx].alignment = ctx.alignments[alignStart + i]
    ctx.nodes[cellIdx].header = header
    if i < ctx.cellSpans.len:
      ctx.nodes[cellIdx].text = ctx.cellSpans[i]
    ctx.appendFlatChild(result, cellIdx)

proc updateFlatQuoteTail(
  ctx: var MarkyContext,
  tail: var FlatQuoteTail,
  content: TextSpan,
  depth: int
) =
  var
    line = content
    nested = 0
  while true:
    if tail.fence > 0 and nested == tail.fenceDepth.int:
      if flatIsFenceClose(ctx.buf, line, tail.fence.int):
        tail.fence = 0
      tail.paragraph = false
      return
    let start = flatQuoteStart(ctx.buf, line)
    if start < 0:
      break
    inc nested
    if depth + nested > MaxNesting:
      raise newException(
        MarkyError,
        "Blockquote nesting deeper than " & $MaxNesting
      )
    line = TextSpan(start: line.start + start.int32, len: line.len - start.int32)
  tail.fence = 0
  if tail.table and nested == tail.tableDepth.int and
    flatTableContinuation(ctx.buf, line):
      tail.paragraph = false
      return
  tail.table = false
  if tail.paragraph and nested == tail.tableDepth.int and
    ctx.flatTableColumns(tail.tableHeader, line):
      tail.table = true
      tail.paragraph = false
      tail.tableHeader = TextSpan()
      return
  tail.tableHeader = TextSpan()
  if tail.reference:
    var pos = line.start.int
    let e = pos + line.len.int
    skipWsSpan(ctx.buf, pos, e)
    var title: TextSpan
    if ctx.scanTitleSpan(pos, e, title):
      skipWsSpan(ctx.buf, pos, e)
      if pos == e:
        tail.reference = false
        tail.paragraph = false
        return
  tail.reference = false
  let fence = flatFenceLength(ctx.buf, line)
  if fence > 0:
    tail.fence = fence.int32
    tail.fenceDepth = nested.int32
    tail.paragraph = false
  elif isBlankSpan(ctx.buf, line) or flatHeadingLevel(ctx.buf, line) > 0 or
    flatBulletStart(ctx.buf, line) >= 0 or flatIsThematicBreak(ctx.buf, line) or
    (tail.paragraph and flatSetextLevel(ctx.buf, line) > 0):
      tail.paragraph = false
  else:
    if not tail.paragraph:
      var
        key: TextSpan
        target: FlatLinkTarget
        hasTitle = false
      if ctx.flatParseReferenceLine(line, key, target, hasTitle):
        tail.reference = not hasTitle
        return
    tail.paragraph = true
    tail.tableHeader = line
    tail.tableDepth = nested.int32

proc getLine(ctx: MarkyContext, lineBase, index: int): TextSpan {.inline.} =
  if lineBase < 0: ctx.lines[index]
  else: ctx.quoteLines[lineBase + index]

proc parseFlatBlocks(
  ctx: var MarkyContext,
  parentIdx: int32,
  lineBase, lineCount: int,
  depth: int
) =
  var i = 0
  while i < lineCount:
    let line = ctx.getLine(lineBase, i)
    let
      a = line.start.int
      b = a + line.len.int
    var first = a
    while first < b and ctx.buf[first] in {' ', '\t', '\r'}:
      inc first
    if first == b:
      inc i
      continue
    let leadChar = ctx.buf[first]
    if leadChar == '`':
      let fence = flatFenceLength(ctx.buf, line)
      if fence > 0:
        let nodeIdx = ctx.addFlatNode(NodeKind.CodeBlock)
        let trimmed = trimSpan(ctx.buf, line)
        let infoSpan = trimSpan(ctx.buf, TextSpan(
          start: trimmed.start + fence.int32,
          len: trimmed.len - fence.int32
        ))
        ctx.nodes[nodeIdx].info = infoSpan
        inc i
        let bodyStart = ctx.buf.len.int32
        var hasBody = false
        while i < lineCount and
          not flatIsFenceClose(ctx.buf, ctx.getLine(lineBase, i), fence):
            let bl = ctx.getLine(lineBase, i)
            ctx.appendBufSlice(bl.start.int, bl.start.int + bl.len.int)
            ctx.buf.add('\n')
            hasBody = true
            inc i
        inc i
        if hasBody:
          ctx.nodes[nodeIdx].text = TextSpan(
            start: bodyStart, len: ctx.buf.len.int32 - bodyStart
          )
        ctx.appendFlatChild(parentIdx, nodeIdx)
        continue
    if leadChar == '>' and flatQuoteStart(ctx.buf, line) >= 0:
      if depth >= MaxNesting:
        raise newException(
          MarkyError,
          "Blockquote nesting deeper than " & $MaxNesting
        )
      let qBase = ctx.quoteLines.len
      var tail: FlatQuoteTail
      while i < lineCount:
        let current = ctx.getLine(lineBase, i)
        let start = flatQuoteStart(ctx.buf, current)
        if start >= 0:
          let content = TextSpan(
            start: current.start + start.int32,
            len: current.len - start.int32
          )
          ctx.quoteLines.add(content)
          ctx.updateFlatQuoteTail(tail, content, depth + 1)
        elif tail.paragraph and flatParagraphContinuation(ctx.buf, current):
          ctx.quoteLines.add(current)
          if ctx.flatTableColumns(tail.tableHeader, current):
            tail.table = true
            tail.paragraph = false
            tail.tableHeader = TextSpan()
          else:
            tail.tableHeader = current
        else:
          break
        inc i
      let qCount = ctx.quoteLines.len - qBase
      let nodeIdx = ctx.addFlatNode(NodeKind.Blockquote)
      ctx.parseFlatBlocks(nodeIdx, qBase, qCount, depth + 1)
      ctx.quoteLines.setLen(qBase)
      ctx.appendFlatChild(parentIdx, nodeIdx)
      continue
    if leadChar in {'-', '*', '_'} and flatIsThematicBreak(ctx.buf, line):
      ctx.appendFlatChild(parentIdx, ctx.addFlatNode(NodeKind.ThematicBreak))
      inc i
      continue
    if leadChar == '[':
      let consumed = ctx.flatReferenceDefinition(lineBase, lineCount, i)
      if consumed > 0:
        i += consumed
        continue
    if leadChar == '#':
      let level = flatHeadingLevel(ctx.buf, line)
      if level > 0:
        let nodeIdx = ctx.addFlatNode(NodeKind.Heading)
        ctx.nodes[nodeIdx].level = level.uint8
        var content = trimSpan(ctx.buf, TextSpan(
          start: line.start + level.int32,
          len: line.len - level.int32
        ))
        var trailing = content.start.int + content.len.int
        let cStart = content.start.int
        while trailing > cStart and ctx.buf[trailing - 1] == '#':
          dec trailing
        if trailing < cStart + content.len.int and
          (trailing == cStart or ctx.buf[trailing - 1] == ' '):
            content = trimSpan(ctx.buf, TextSpan(
              start: cStart.int32,
              len: (trailing - cStart).int32
            ))
        ctx.nodes[nodeIdx].text = content
        ctx.appendFlatChild(parentIdx, nodeIdx)
        inc i
        continue
    if leadChar in {'*', '-'} and flatBulletStart(ctx.buf, line) >= 0:
      let listIdx = ctx.addFlatNode(NodeKind.BulletList)
      while i < lineCount:
        let curLine = ctx.getLine(lineBase, i)
        let start = flatBulletStart(ctx.buf, curLine)
        if start < 0 or flatIsThematicBreak(ctx.buf, curLine):
          break
        let itemIdx = ctx.addFlatNode(NodeKind.ListItem)
        ctx.nodes[itemIdx].text = trimSpan(ctx.buf, TextSpan(
          start: curLine.start + start.int32,
          len: curLine.len - start.int32
        ))
        ctx.appendFlatChild(listIdx, itemIdx)
        inc i
      ctx.appendFlatChild(parentIdx, listIdx)
      continue
    if i + 1 < lineCount and
      ctx.flatTableColumns(line, ctx.getLine(lineBase, i + 1)):
        let colCount = ctx.alignments.len
        if colCount > MaxTableCells - ctx.tableCells:
          raise newException(
            MarkyError,
            "Document has more than " & $MaxTableCells & " table cells"
          )
        let tableIdx = ctx.addFlatNode(NodeKind.Table)
        ctx.appendFlatChild(tableIdx, ctx.flatTableRow(line, 0, colCount, true))
        ctx.tableCells += colCount
        i += 2
        while i < lineCount and
          flatTableContinuation(ctx.buf, ctx.getLine(lineBase, i)):
            if colCount > MaxTableCells - ctx.tableCells:
              raise newException(
                MarkyError,
                "Document has more than " & $MaxTableCells & " table cells"
              )
            ctx.appendFlatChild(
              tableIdx,
              ctx.flatTableRow(ctx.getLine(lineBase, i), 0, colCount)
            )
            ctx.tableCells += colCount
            inc i
        ctx.appendFlatChild(parentIdx, tableIdx)
        continue
    let pBase = ctx.paraLines.len
    var headingLevelFound = 0
    while i < lineCount:
      let
        current = ctx.getLine(lineBase, i)
        underline = flatSetextLevel(ctx.buf, current)
      if ctx.paraLines.len > pBase and underline > 0:
        headingLevelFound = underline
        inc i
        break
      if isBlankSpan(ctx.buf, current) or flatHeadingLevel(ctx.buf, current) > 0 or
        flatBulletStart(ctx.buf, current) >= 0 or
        flatFenceLength(ctx.buf, current) > 0 or
        flatIsThematicBreak(ctx.buf, current) or
        flatQuoteStart(ctx.buf, current) >= 0:
          break
      if ctx.paraLines.len > pBase and i + 1 < lineCount and
        ctx.flatTableColumns(current, ctx.getLine(lineBase, i + 1)):
          break
      ctx.paraLines.add(trimSpan(ctx.buf, current, leading = true, trailing = false))
      inc i
    let pCount = ctx.paraLines.len - pBase
    let nodeIdx =
      if headingLevelFound > 0:
        let idx = ctx.addFlatNode(NodeKind.Heading)
        ctx.nodes[idx].level = headingLevelFound.uint8
        idx
      else:
        ctx.addFlatNode(NodeKind.Paragraph)
    if pCount == 1:
      ctx.nodes[nodeIdx].text = trimSpan(
        ctx.buf, ctx.paraLines[pBase], leading = false, trailing = true
      )
    elif pCount > 1:
      let outStart = ctx.buf.len.int32
      for k in 0 ..< pCount:
        if k > 0:
          ctx.buf.add('\n')
        let pl = ctx.paraLines[pBase + k]
        ctx.appendBufSlice(pl.start.int, pl.start.int + pl.len.int)
      ctx.nodes[nodeIdx].text = trimSpan(
        ctx.buf,
        TextSpan(start: outStart, len: ctx.buf.len.int32 - outStart),
        leading = false,
        trailing = true
      )
    ctx.paraLines.setLen(pBase)
    ctx.appendFlatChild(parentIdx, nodeIdx)

proc resolveFlatInlines(ctx: var MarkyContext, nodeIdx: int32) =
  var cur = ctx.nodes[nodeIdx].firstChild
  while cur >= 0:
    case ctx.nodes[cur].kind
    of NodeKind.Paragraph, NodeKind.Heading, NodeKind.ListItem, NodeKind.TableCell:
      let raw = ctx.nodes[cur].text
      ctx.nodes[cur].text = TextSpan()
      ctx.parseFlatInlines(cur, raw)
    of NodeKind.Blockquote, NodeKind.BulletList, NodeKind.Table, NodeKind.TableRow:
      ctx.resolveFlatInlines(cur)
    else:
      discard
    cur = ctx.nodes[cur].nextSibling

proc parse*(ctx: var MarkyContext, text: string) {.gcsafe, raises: [MarkyError].} =
  ## Parses Markdown into ctx.nodes (root at index 0), reusing all buffers.
  if text.len > MaxInputSize:
    raise newException(
      MarkyError,
      "Input larger than " & $MaxInputSize & " bytes"
    )
  ctx.nodes.setLen(0)
  ctx.buf.setLen(0)
  ctx.lines.setLen(0)
  ctx.quoteLines.setLen(0)
  ctx.paraLines.setLen(0)
  ctx.refKeys.setLen(0)
  ctx.refTargets.setLen(0)
  ctx.tableCells = 0
  # Copy input into ctx.buf and split lines in a single pass for LF-only inputs
  if text.len > 0:
    ctx.buf.setLen(text.len)
    copyMem(addr ctx.buf[0], unsafeAddr text[0], text.len)
  var start = 0
  var hasCr = false
  for i in 0 ..< text.len:
    let c = ctx.buf[i]
    if c == '\n':
      ctx.lines.add(TextSpan(start: start.int32, len: (i - start).int32))
      start = i + 1
    elif c == '\r':
      hasCr = true
      break
  if not hasCr:
    ctx.lines.add(TextSpan(start: start.int32, len: (text.len - start).int32))
  else:
    ctx.buf.setLen(0)
    ctx.lines.setLen(0)
    var lineStart = 0
    var i = 0
    while i < text.len:
      let c = text[i]
      if c == '\n':
        ctx.lines.add(TextSpan(
          start: lineStart.int32, len: (ctx.buf.len - lineStart).int32
        ))
        ctx.buf.add('\n')
        lineStart = ctx.buf.len
        inc i
      elif c == '\r':
        ctx.lines.add(TextSpan(
          start: lineStart.int32, len: (ctx.buf.len - lineStart).int32
        ))
        ctx.buf.add('\n')
        lineStart = ctx.buf.len
        inc i
        if i < text.len and text[i] == '\n':
          inc i
      else:
        ctx.buf.add(c)
        inc i
    ctx.lines.add(TextSpan(
      start: lineStart.int32, len: (ctx.buf.len - lineStart).int32
    ))
  let rootIdx = ctx.addFlatNode(NodeKind.Document)
  ctx.parseFlatBlocks(rootIdx, -1, ctx.lines.len, 0)
  ctx.resolveFlatInlines(rootIdx)

proc appendEscapedSpan(result: var string, buf: string, span: TextSpan) {.gcsafe, raises: [].} =
  let
    s = span.start.int
    e = s + span.len.int
  for i in s ..< e:
    let c = buf[i]
    case c
    of '&': result.add("&amp;")
    of '<': result.add("&lt;")
    of '>': result.add("&gt;")
    of '"': result.add("&quot;")
    else: result.add(c)

proc headingSlugFlat(ctx: MarkyContext, nodeIdx: int32, result: var string) {.gcsafe, raises: [].} =
  var pendingDash = false
  let startLen = result.len
  proc walk(ctx: MarkyContext, idx: int32, res: var string, pending: var bool, baseLen: int) {.gcsafe, raises: [].} =
    var cur = ctx.nodes[idx].firstChild
    while cur >= 0:
      case ctx.nodes[cur].kind
      of NodeKind.Text, NodeKind.Code:
        let t = ctx.nodes[cur].text
        for i in t.start.int ..< t.start.int + t.len.int:
          let c = ctx.buf[i]
          if c in {'a' .. 'z', '0' .. '9'}:
            if pending and res.len > baseLen:
              res.add('-')
            pending = false
            res.add(c)
          elif c in {'A' .. 'Z'}:
            if pending and res.len > baseLen:
              res.add('-')
            pending = false
            res.add(chr(c.ord + 32))
          else:
            pending = true
      of NodeKind.SoftBreak, NodeKind.HardBreak:
        pending = true
      else:
        walk(ctx, cur, res, pending, baseLen)
      cur = ctx.nodes[cur].nextSibling
  walk(ctx, nodeIdx, result, pendingDash, startLen)

proc renderFlatHtml*(
  ctx: MarkyContext,
  nodeIdx: int32,
  options: HtmlOptions,
  result: var string
) {.gcsafe, raises: [].}

proc renderFlatChildrenHtml(
  ctx: MarkyContext,
  nodeIdx: int32,
  options: HtmlOptions,
  result: var string
) {.gcsafe, raises: [].} =
  var cur = ctx.nodes[nodeIdx].firstChild
  while cur >= 0:
    renderFlatHtml(ctx, cur, options, result)
    cur = ctx.nodes[cur].nextSibling

proc renderFlatHtml*(
  ctx: MarkyContext,
  nodeIdx: int32,
  options: HtmlOptions,
  result: var string
) {.gcsafe, raises: [].} =
  ## Appends rendered HTML for nodeIdx in ctx into result.
  let node = ctx.nodes[nodeIdx]
  case node.kind
  of NodeKind.Document:
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
  of NodeKind.Paragraph:
    if options.allowEmbeds and node.firstChild >= 0 and
      node.firstChild == node.lastChild and
      ctx.nodes[node.firstChild].kind == NodeKind.Embed:
        renderFlatChildrenHtml(ctx, nodeIdx, options, result)
        result.add('\n')
    else:
      result.add("<p>")
      renderFlatChildrenHtml(ctx, nodeIdx, options, result)
      result.add("</p>\n")
  of NodeKind.Heading:
    let level = clamp(node.level.int, 1, 6)
    result.add("<h")
    result.add($level)
    if options.headingIds:
      let beforeId = result.len
      result.add(" id=\"")
      let slugStart = result.len
      headingSlugFlat(ctx, nodeIdx, result)
      if result.len == slugStart:
        result.setLen(beforeId)
      else:
        result.add('"')
    result.add('>')
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</h")
    result.add($level)
    result.add(">\n")
  of NodeKind.Blockquote:
    result.add("<blockquote>\n")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</blockquote>\n")
  of NodeKind.ThematicBreak:
    result.add("<hr />\n")
  of NodeKind.BulletList:
    result.add("<ul>\n")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</ul>\n")
  of NodeKind.ListItem:
    result.add("<li>")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</li>\n")
  of NodeKind.Table:
    result.add("<table>\n")
    let headRow = node.firstChild
    if headRow >= 0:
      result.add("<thead>\n")
      renderFlatHtml(ctx, headRow, options, result)
      result.add("</thead>\n")
      var bodyRow = ctx.nodes[headRow].nextSibling
      if bodyRow >= 0:
        result.add("<tbody>\n")
        while bodyRow >= 0:
          renderFlatHtml(ctx, bodyRow, options, result)
          bodyRow = ctx.nodes[bodyRow].nextSibling
        result.add("</tbody>\n")
    result.add("</table>\n")
  of NodeKind.TableRow:
    result.add("<tr>\n")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</tr>\n")
  of NodeKind.TableCell:
    let tag = if node.header: "th" else: "td"
    result.add('<')
    result.add(tag)
    if options.useStyleAlignment:
      case node.alignment
      of DefaultAlignment: discard
      of LeftAlignment: result.add(" style=\"text-align:left\"")
      of CenterAlignment: result.add(" style=\"text-align:center\"")
      of RightAlignment: result.add(" style=\"text-align:right\"")
    else:
      case node.alignment
      of DefaultAlignment: discard
      of LeftAlignment: result.add(" align=\"left\"")
      of CenterAlignment: result.add(" align=\"center\"")
      of RightAlignment: result.add(" align=\"right\"")
    result.add('>')
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</")
    result.add(tag)
    result.add(">\n")
  of NodeKind.CodeBlock:
    if node.info.len > 0:
      result.add("<pre><code class=\"language-")
      result.appendEscapedSpan(ctx.buf, node.info)
      result.add("\">")
    else:
      result.add("<pre><code>")
    result.appendEscapedSpan(ctx.buf, node.text)
    result.add("</code></pre>\n")
  of NodeKind.Text:
    result.appendEscapedSpan(ctx.buf, node.text)
  of NodeKind.Strong:
    result.add("<strong>")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</strong>")
  of NodeKind.Emphasis:
    result.add("<em>")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</em>")
  of NodeKind.Strikethrough:
    result.add("<del>")
    renderFlatChildrenHtml(ctx, nodeIdx, options, result)
    result.add("</del>")
  of NodeKind.Code:
    result.add("<code>")
    result.appendEscapedSpan(ctx.buf, node.text)
    result.add("</code>")
  of NodeKind.Link:
    if isSafeUrlSpan(ctx.buf, node.url):
      result.add("<a href=\"")
      result.appendEscapedSpan(ctx.buf, node.url)
      result.add('"')
      if node.title.len > 0:
        result.add(" title=\"")
        result.appendEscapedSpan(ctx.buf, node.title)
        result.add('"')
      if isExternalUrlSpan(ctx.buf, node.url):
        if options.externalLinkTarget.len > 0:
          result.add(" target=\"")
          result.appendEscapedHtml(options.externalLinkTarget)
          result.add('"')
        if options.externalLinkRel.len > 0:
          result.add(" rel=\"")
          result.appendEscapedHtml(options.externalLinkRel)
          result.add('"')
      result.add('>')
      renderFlatChildrenHtml(ctx, nodeIdx, options, result)
      result.add("</a>")
    else:
      renderFlatChildrenHtml(ctx, nodeIdx, options, result)
  of NodeKind.Image:
    if isSafeUrlSpan(ctx.buf, node.url):
      result.add("<img src=\"")
      result.appendEscapedSpan(ctx.buf, node.url)
      result.add("\" alt=\"")
      result.appendEscapedSpan(ctx.buf, node.alt)
      result.add('"')
      if node.title.len > 0:
        result.add(" title=\"")
        result.appendEscapedSpan(ctx.buf, node.title)
        result.add('"')
      result.add(" />")
    else:
      result.appendEscapedSpan(ctx.buf, node.alt)
  of NodeKind.Embed:
    if isSafeUrlSpan(ctx.buf, node.url):
      if options.allowEmbeds:
        result.add("<div class=\"video-container\"><iframe width=\"853\" height=\"480\" src=\"")
        result.appendEscapedSpan(ctx.buf, node.url)
        result.add('"')
        if node.title.len > 0:
          result.add(" title=\"")
          result.appendEscapedSpan(ctx.buf, node.title)
          result.add('"')
        result.add(" frameborder=\"0\" allowfullscreen></iframe></div>")
      else:
        result.add("<a href=\"")
        result.appendEscapedSpan(ctx.buf, node.url)
        result.add('"')
        if options.externalLinkTarget.len > 0:
          result.add(" target=\"")
          result.appendEscapedHtml(options.externalLinkTarget)
          result.add('"')
        if options.externalLinkRel.len > 0:
          result.add(" rel=\"")
          result.appendEscapedHtml(options.externalLinkRel)
          result.add('"')
        result.add('>')
        result.appendEscapedSpan(
          ctx.buf,
          if node.title.len > 0: node.title else: node.url
        )
        result.add("</a>")
  of NodeKind.SoftBreak:
    result.add('\n')
  of NodeKind.HardBreak:
    result.add("<br />\n")

proc toHtml*(
  ctx: MarkyContext,
  options = defaultHtmlOptions()
): string {.gcsafe, raises: [].} =
  ## Renders the parsed document in ctx as HTML.
  if ctx.nodes.len == 0:
    return ""
  result = newStringOfCap(ctx.buf.len + ctx.buf.len shr 2)
  renderFlatHtml(ctx, 0, options, result)
