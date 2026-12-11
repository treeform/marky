## Marky: a small markdown subset parsed into a node tree, then rendered.
##
## Supports headings, blockquotes, tables, thematic breaks, lists, code,
## emphasis, links, images, reference definitions, autolinks and escapes.
## Unfinished constructs stay readable as text. There is no raw HTML.

import std/[strutils, tables]
from std/unicode import Rune, runeAt, runeLenAt, toLower, toUTF8, isWhiteSpace

const
  MaxInputSize* = 1 shl 20
    ## Largest input in bytes. Longer input raises MarkyError.
  MaxNesting* = 32
    ## Deepest blockquote or inline nesting accepted by the parser.
  MaxUrlLength* = 2048
    ## Longest URL a link or image may hold. Longer is plain text.
  MaxTableCells* = 65_536
    ## Most table cells in a document after padding. More raises MarkyError.

type
  MarkyError* = object of CatchableError
    ## Raised when the input breaks a size or nesting limit.

  NodeKind* {.pure.} = enum
    Document
    Paragraph
    Heading
    Blockquote
    ThematicBreak
    BulletList
    ListItem
    CodeBlock
    Text
    Strong
    Emphasis
    Strikethrough
    Code
    Link
    Image
    Embed
    SoftBreak
    HardBreak
    Table
    TableRow
    TableCell

  TableAlignment* = enum
    DefaultAlignment, LeftAlignment, CenterAlignment, RightAlignment

  HtmlOptions* = object
    externalLinkRel*: string
      ## Optional rel attribute for http/https links (e.g. "noopener noreferrer").
    externalLinkTarget*: string
      ## Optional target attribute for http/https links (e.g. "_blank").
    useStyleAlignment*: bool
      ## Emit style="text-align:..." instead of align="..." on table cells.
    headingIds*: bool
      ## Emit id="..." slug attributes on headings.
    allowEmbeds*: bool
      ## Render Embed nodes as YouTube iframes (default true).

  Node* = ref object
    depth: int       ## Bounded inline wrapper depth.
    children*: seq[Node]
    case kind*: NodeKind
    of Heading:
      level*: int    ## Heading: 1 to 6.
    of Text, Code, CodeBlock:
      text*: string  ## Text, Code, CodeBlock.
      info*: string  ## CodeBlock: the language after the opening fence.
    of Link, Image, Embed:
      url*: string   ## Link, Image, Embed.
      alt*: string   ## Image.
      title*: string ## Optional Link, Image or Embed title.
    of TableCell:
      alignment*: TableAlignment ## TableCell: the column alignment.
      header*: bool  ## TableCell: whether it belongs to the header row.
    of Document, Paragraph, Blockquote, ThematicBreak, BulletList, ListItem,
       Strong, Emphasis, Strikethrough, SoftBreak, HardBreak, NodeKind.Table,
       TableRow:
      discard

proc defaultHtmlOptions*(): HtmlOptions {.gcsafe, raises: [].} =
  ## Returns the default HTML rendering options.
  HtmlOptions(allowEmbeds: true)

proc newNode(kind: NodeKind): Node =
  ## Creates a node with empty fields.
  Node(kind: kind)

type
  Opener = object
    kind: NodeKind   ## Emphasis, Link or Image.
    index: int       ## Position of the literal opener text in children.
    active: bool     ## Links inside a closed link become literal text.
    marker: char
    count: int
    canClose: bool
    sourcePos: int

  LinkTarget = object
    url: string
    title: string

  References = tables.Table[string, LinkTarget]

  InlineParser = object
    text: string
    pos: int
    pending: string
    children: seq[Node]
    openers: seq[Opener]
    backticksIndexed: bool
    backtickRuns: tables.Table[int, seq[int]]
    backtickCursor: tables.Table[int, int]

  QuoteTail = object
    paragraph: bool
    reference: bool
    fence: int
    fenceDepth: int
    table: bool
    tableHeader: string
    tableDepth: int

const
  Escapable = {'!' .. '/', ':' .. '@', '[' .. '`', '{' .. '~'}
  Whitespace = {' ', '\t', '\n'}

proc flush(p: var InlineParser) =
  ## Commits pending literal text before a structural node.
  if p.pending.len > 0:
    var node = newNode(NodeKind.Text)
    node.text = p.pending
    p.children.add(node)
    p.pending = ""

proc push(p: var InlineParser, kind: NodeKind, literal: string) =
  ## Records an opener and emits its text in case it never closes.
  p.flush()
  if p.openers.len >= MaxNesting:
    raise newException(MarkyError, "Inline nesting deeper than " & $MaxNesting)
  var node = newNode(NodeKind.Text)
  node.text = literal
  p.openers.add(Opener(
    kind: kind, index: p.children.len, active: true, sourcePos: p.pos
  ))
  p.children.add(node)

proc close(p: var InlineParser, openerIndex: int, wrapper: Node) =
  ## Wraps everything after the opener into wrapper and drops openers above.
  p.flush()
  let opener = p.openers[openerIndex]
  wrapper.children = p.children[opener.index + 1 .. ^1]
  for child in wrapper.children:
    wrapper.depth = max(wrapper.depth, child.depth + 1)
  if wrapper.depth > MaxNesting:
    raise newException(MarkyError, "Inline nesting deeper than " & $MaxNesting)
  p.children.setLen(opener.index)
  p.children.add(wrapper)
  p.openers.setLen(openerIndex)

proc findOpener(p: InlineParser, kinds: set[NodeKind]): int =
  ## Nearest active opener of the given kinds, or -1.
  for i in countdown(p.openers.high, 0):
    if p.openers[i].kind in kinds and p.openers[i].active:
      return i
  -1

proc plainText(nodes: seq[Node]): string =
  ## Flattens inline nodes to their text, used for image alt.
  for node in nodes:
    case node.kind
    of Text, Code:
      result.add(node.text)
    of SoftBreak, HardBreak:
      result.add(" ")
    else:
      result.add(plainText(node.children))

const
  YoutubeWatchPrefixes = [
    "https://www.youtube.com/watch?",
    "https://youtube.com/watch?",
    "http://www.youtube.com/watch?",
    "http://youtube.com/watch?",
  ]
  YoutubePathPrefixes = [
    "https://youtu.be/",
    "https://www.youtube.com/embed/",
    "https://youtube.com/embed/",
    "http://youtu.be/",
    "http://www.youtube.com/embed/",
    "http://youtube.com/embed/",
  ]

proc extractYoutubeId(url: string, start: int): string =
  ## Reads an 11-character YouTube video id starting at start, else "".
  var i = start
  while i < url.len and
    url[i] in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '-', '_'}:
      inc i
  if i - start == 11:
    return url[start ..< i]
  ""

proc youtubeId(url: string): string =
  ## Returns the video id if url points at a YouTube video, else "".
  for prefix in YoutubePathPrefixes:
    if url.startsWith(prefix):
      return extractYoutubeId(url, prefix.len)
  for prefix in YoutubeWatchPrefixes:
    if url.startsWith(prefix):
      var pos = prefix.len
      while pos < url.len:
        if url.continuesWith("v=", pos):
          return extractYoutubeId(url, pos + 2)
        let amp = url.find('&', pos)
        if amp < 0:
          break
        pos = amp + 1
      return ""
  ""

proc unescape(text: string): string =
  ## Removes backslashes only before ASCII punctuation.
  var i = 0
  while i < text.len:
    if text[i] == '\\' and i + 1 < text.len and
      text[i + 1] in Escapable:
        inc i
    result.add(text[i])
    inc i

proc referenceKey(text: string): string =
  ## Normalizes reference labels by case and collapsed whitespace.
  for word in unescape(text).splitWhitespace():
    if result.len > 0:
      result.add(' ')
    result.add(toLower(word))

proc skipWhitespace(text: string, pos: var int) =
  ## Skips Markdown whitespace while scanning a link target.
  while pos < text.len and text[pos] in Whitespace:
    inc pos

proc scanDestination(text: string, pos: var int, url: var string): bool =
  ## Reads a bounded angle-bracketed or balanced link destination.
  let start = pos
  if pos < text.len and text[pos] == '<':
    inc pos
    let first = pos
    while pos < text.len:
      if pos - first > MaxUrlLength or text[pos] in {'<', '\n', '\r'}:
        return false
      if text[pos] == '>':
        url = unescape(text[first ..< pos])
        inc pos
        return true
      if text[pos] == '\\' and pos + 1 < text.len and
        text[pos + 1] in Escapable:
          inc pos
      inc pos
    return false
  var depth = 0
  while pos < text.len:
    let c = text[pos]
    if pos - start > MaxUrlLength:
      return false
    if c in Whitespace:
      break
    if c < ' ' or c == '\127':
      return false
    if c == '\\' and pos + 1 < text.len and text[pos + 1] in Escapable:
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
  url = unescape(text[start ..< pos])
  true

proc scanTitle(text: string, pos: var int, title: var string): bool =
  ## Reads a quoted title, preserving incomplete titles as literal input.
  if pos >= text.len or text[pos] notin {'"', '\'', '('}:
    return false
  let closing = if text[pos] == '(': ')' else: text[pos]
  inc pos
  let first = pos
  while pos < text.len:
    if text[pos] == '\\' and pos + 1 < text.len and
      text[pos + 1] in Escapable:
        pos += 2
        continue
    if text[pos] == closing:
      title = unescape(text[first ..< pos])
      inc pos
      return true
    if closing == ')' and text[pos] == '(':
      return false
    inc pos
  false

proc scanTarget(text: string, start: int, target: var LinkTarget): int =
  ## Returns the position after a complete inline link target, or -1.
  var pos = start + 1
  skipWhitespace(text, pos)
  if not scanDestination(text, pos, target.url):
    return -1
  let beforeSpace = pos
  skipWhitespace(text, pos)
  if pos < text.len and text[pos] != ')':
    if pos == beforeSpace or not scanTitle(text, pos, target.title):
      return -1
    skipWhitespace(text, pos)
  if pos < text.len and text[pos] == ')':
    return pos + 1
  -1

proc scanLabel(text: string, start: int): int =
  ## Finds an unescaped closing bracket within a bounded reference label.
  var pos = start + 1
  while pos < text.len and pos - start <= 1000:
    if text[pos] == '\\' and pos + 1 < text.len and
      text[pos + 1] in Escapable:
        pos += 2
        continue
    if text[pos] == ']':
      return pos
    if text[pos] == '[':
      return -1
    inc pos
  -1

proc closeLink(
  p: var InlineParser,
  openerIndex: int,
  target: LinkTarget
) =
  ## Closes a link or image and prevents nested active hyperlinks.
  let kind = p.openers[openerIndex].kind
  let embedId = if kind == NodeKind.Image: youtubeId(target.url) else: ""
  var node =
    if embedId.len > 0:
      Node(
        kind: NodeKind.Embed,
        url: "https://www.youtube.com/embed/" & embedId,
        title: target.title
      )
    else:
      let n = newNode(kind)
      n.url = target.url
      n.title = target.title
      n
  p.close(openerIndex, node)
  while node.children.len > 0 and node.children[^1].kind == NodeKind.SoftBreak:
    node.children.setLen(node.children.len - 1)
  var leading = 0
  while leading < node.children.len and node.children[leading].kind == NodeKind.SoftBreak:
    inc leading
  if leading > 0:
    node.children = node.children[leading .. ^1]
  if kind == NodeKind.Image:
    if embedId.len == 0:
      node.alt = plainText(node.children)
    node.children = @[]
  else:
    for i in 0 ..< p.openers.len:
      if p.openers[i].kind == NodeKind.Link:
        p.openers[i].active = false

proc indexBackticks(p: var InlineParser) =
  ## Indexes all backtick runs from p.pos onward once so code spans stay O(N).
  p.backticksIndexed = true
  var i = p.pos
  while i < p.text.len:
    if p.text[i] == '`':
      let start = i
      while i < p.text.len and p.text[i] == '`':
        inc i
      p.backtickRuns.mgetOrPut(i - start, @[]).add(start)
    else:
      inc i

proc parseCodeSpan(p: var InlineParser): bool =
  ## Handles a backtick run at p.pos. Returns false if it does not close.
  var n = 0
  while p.pos + n < p.text.len and p.text[p.pos + n] == '`':
    inc n
  if not p.backticksIndexed:
    p.indexBackticks()
  let runs = p.backtickRuns.getOrDefault(n)
  if runs.len == 0:
    return false
  var cursor = p.backtickCursor.getOrDefault(n)
  while cursor < runs.len and runs[cursor] <= p.pos:
    inc cursor
  if cursor >= runs.len:
    p.backtickCursor[n] = cursor
    return false
  let closing = runs[cursor]
  p.backtickCursor[n] = cursor + 1
  p.flush()
  var node = newNode(NodeKind.Code)
  var content = p.text[p.pos + n ..< closing].replace("\n", " ")
  if content.len >= 2 and content[0] == ' ' and content[^1] == ' ' and
    not content.allCharsInSet({' '}):
      content = content[1 .. ^2]
  node.text = content
  p.children.add(node)
  p.pos = closing + n
  true

proc mergeText(nodes: seq[Node]): seq[Node] =
  ## Joins neighbouring Text nodes left behind by unmatched openers.
  for node in nodes:
    if node.kind == NodeKind.Text and result.len > 0 and result[^1].kind == NodeKind.Text:
      result[^1].text.add(node.text)
    else:
      if node.children.len > 0:
        node.children = mergeText(node.children)
      result.add(node)

proc adjacentRune(text: string, pos: int, before: bool): Rune =
  ## Reads a neighboring rune without splitting UTF-8 delimiter boundaries.
  var index = pos
  if before:
    dec index
    while index > 0 and (text[index].ord and 0xC0) == 0x80:
      dec index
  if index < 0 or index >= text.len:
    return Rune(32)
  runeAt(text, index)

proc punctuation(rune: Rune): bool =
  ## Recognizes ASCII and common Unicode punctuation around delimiters.
  let value = rune.int
  (value < 128 and value.char in Escapable) or
    value in 0x2000 .. 0x206F or value in 0x2E00 .. 0x2E7F or
    value in 0x3000 .. 0x303F or value in 0xFF01 .. 0xFF0F or
    value in 0xFF1A .. 0xFF20 or value in 0xFF3B .. 0xFF40 or
    value in 0xFF5B .. 0xFF65

proc delimiters(p: var InlineParser) =
  ## Matches flanking delimiter runs without consuming unmatched markers.
  let
    marker = p.text[p.pos]
    start = p.pos
  while p.pos < p.text.len and p.text[p.pos] == marker:
    inc p.pos
  let
    count = p.pos - start
    before = adjacentRune(p.text, start, true)
    after = adjacentRune(p.text, p.pos, false)
    left = not after.isWhiteSpace and
      (not after.punctuation or before.isWhiteSpace or before.punctuation)
    right = not before.isWhiteSpace and
      (not before.punctuation or after.isWhiteSpace or after.punctuation)
    canOpen = left and (marker != '_' or not right or before.punctuation)
    canClose = right and (marker != '_' or not left or after.punctuation)
  var remaining = count
  if marker == '~' and count != 2:
    p.pending.add(repeat(marker, count))
    return
  if canClose:
    while remaining > 0:
      var found = -1
      for i in countdown(p.openers.high, 0):
        let opener = p.openers[i]
        if opener.kind in {NodeKind.Link, NodeKind.Image}:
          break
        if opener.marker != marker:
          continue
        if marker != '~' and (opener.canClose or canOpen) and
          (opener.count + remaining) mod 3 == 0 and
          (opener.count mod 3 != 0 or remaining mod 3 != 0):
            continue
        found = i
        break
      if found < 0:
        break
      p.flush()
      let
        opener = p.openers[found]
        used = if opener.count >= 2 and remaining >= 2: 2 else: 1
        kind =
          if marker == '~': NodeKind.Strikethrough
          elif used == 2: NodeKind.Strong
          else: NodeKind.Emphasis
        node = newNode(kind)
      node.children = p.children[opener.index + 1 .. ^1]
      for child in node.children:
        node.depth = max(node.depth, child.depth + 1)
      if node.depth > MaxNesting:
        raise newException(
          MarkyError,
          "Inline nesting deeper than " & $MaxNesting
        )
      let leftover = opener.count - used
      if leftover > 0:
        p.children.setLen(opener.index + 1)
        p.children[opener.index].text = repeat(marker, leftover)
        p.openers.setLen(found + 1)
        p.openers[found].count = leftover
      else:
        p.children.setLen(opener.index)
        p.openers.setLen(found)
      p.children.add(node)
      remaining -= used
  if remaining > 0:
    if canOpen:
      p.push(NodeKind.Emphasis, repeat(marker, remaining))
      p.openers[^1].marker = marker
      p.openers[^1].count = remaining
      p.openers[^1].canClose = canClose
    else:
      p.pending.add(repeat(marker, remaining))

proc addAutolink(p: var InlineParser, label, url: string) =
  ## Appends a generated hyperlink while retaining ordinary text children.
  p.flush()
  p.children.add(Node(
    kind: NodeKind.Link, url: url, children: @[Node(kind: NodeKind.Text, text: label)], depth: 1
  ))

proc angleAutolink(p: var InlineParser): bool =
  ## Recognizes bracketed URI and email autolinks without accepting HTML.
  if p.findOpener({NodeKind.Link, NodeKind.Image}) >= 0:
    return false
  let start = p.pos + 1
  var finish = start
  while finish < p.text.len and finish - start <= MaxUrlLength:
    let c = p.text[finish]
    if c in Whitespace or c < ' ' or c == '<':
      return false
    if c == '>':
      break
    inc finish
  if finish >= p.text.len or finish - start > MaxUrlLength or
    p.text[finish] != '>':
      return false
  let
    label = p.text[start ..< finish]
    colon = label.find(':')
  var valid = colon in 2 .. 32 and label[0] in Letters
  if valid:
    for i in 1 ..< colon:
      if label[i] notin Letters + Digits + {'+', '-', '.'}:
        valid = false
        break
  var url = label
  if not valid:
    let at = label.find('@')
    valid = at > 0 and at + 1 < label.len and label.find('@', at + 1) < 0
    if valid:
      for c in label:
        if c notin Letters + Digits + {'!', '#', '$', '%', '&', '\'', '*',
          '+', '-', '/', '=', '?', '^', '_', '`', '{', '|', '}', '~', '.', '@'}:
            valid = false
            break
      url = "mailto:" & label
  if not valid or url.len > MaxUrlLength:
    return false
  p.addAutolink(label, url)
  p.pos = finish + 1
  true

proc bareAutolink(p: var InlineParser): bool =
  ## Recognizes bare web URLs and leaves sentence punctuation outside them.
  if p.findOpener({NodeKind.Link, NodeKind.Image}) >= 0:
    return false
  if p.pos > 0 and
    p.text[p.pos - 1] notin Whitespace + {'(', '[', '*', '_', '~', '"', '\''}:
      return false
  if p.pos > 1 and p.text[p.pos - 2 ..< p.pos] == "](":
    return false
  var prefix = 0
  for candidate in ["https://", "http://", "www."]:
    if p.text.continuesWith(candidate, p.pos):
      prefix = candidate.len
      break
  if prefix == 0:
    return false
  var finish = p.pos + prefix
  while finish < p.text.len and p.text[finish] notin Whitespace + {'<', '>'}:
    if p.text[finish] < ' ' or finish - p.pos > MaxUrlLength:
      return false
    inc finish
  var
    opens = 0
    closes = 0
  for i in p.pos ..< finish:
    if p.text[i] == '(':
      inc opens
    elif p.text[i] == ')':
      inc closes
  while finish > p.pos + prefix:
    let c = p.text[finish - 1]
    if c in {'?', '!', '.', ',', ':', ';', '*', '_', '~', '"', '\'', ']'}:
      dec finish
    elif c == ')' and closes > opens:
      dec finish
      dec closes
    else:
      break
  if finish <= p.pos + prefix or finish - p.pos > MaxUrlLength:
    return false
  let
    label = p.text[p.pos ..< finish]
    url = if prefix == 4: "https://" & label else: label
  if '.' notin label[prefix .. ^1] and prefix == 4:
    return false
  if url.len > MaxUrlLength:
    return false
  p.addAutolink(label, url)
  p.pos = finish
  true

proc parseInlines(text: string, references: References): seq[Node] =
  ## Parses inline Markdown with document-wide reference destinations.
  if text.len > MaxInputSize:
    raise newException(
      MarkyError,
      "Input larger than " & $MaxInputSize & " bytes"
    )
  var p = InlineParser(text: text)
  while p.pos < p.text.len:
    let c = p.text[p.pos]
    let next = if p.pos + 1 < p.text.len: p.text[p.pos + 1] else: '\0'
    if c in {'h', 'w'} and p.bareAutolink():
      continue
    case c
    of '\\':
      if next in Escapable:
        p.pending.add(next)
        p.pos += 2
      elif next == '\n':
        p.flush()
        p.children.add(newNode(NodeKind.HardBreak))
        p.pos += 2
      else:
        p.pending.add(c)
        inc p.pos
    of '`':
      if not p.parseCodeSpan():
        while p.pos < p.text.len and p.text[p.pos] == '`':
          p.pending.add('`')
          inc p.pos
    of '\n':
      let hard = p.pending.endsWith("  ")
      p.pending = p.pending.strip(leading = false)
      p.flush()
      p.children.add(newNode(if hard: NodeKind.HardBreak else: NodeKind.SoftBreak))
      inc p.pos
    of '*', '_', '~':
      p.delimiters()
    of '!':
      if next == '[':
        p.push(NodeKind.Image, "![")
        p.pos += 2
      else:
        p.pending.add(c)
        inc p.pos
    of '[':
      p.push(NodeKind.Link, "[")
      inc p.pos
    of ']':
      let opener = p.findOpener({NodeKind.Link, NodeKind.Image})
      var
        target: LinkTarget
        finish = -1
      if opener >= 0:
        if next == '(':
          finish = scanTarget(p.text, p.pos + 1, target)
        if finish < 0:
          let
            opening = p.openers[opener]
            labelStart = opening.sourcePos +
              (if opening.kind == NodeKind.Image: 2 else: 1)
          var label = p.text[labelStart ..< p.pos]
          var after = p.pos + 1
          if next == '[':
            let closing = scanLabel(p.text, after)
            if closing >= 0:
              if closing > after + 1:
                label = p.text[after + 1 ..< closing]
              after = closing + 1
            else:
              label = ""
          let key = referenceKey(label)
          if key.len > 0 and key in references:
            target = references.getOrDefault(key)
            finish = after
      if finish >= 0:
        p.closeLink(opener, target)
        p.pos = finish
      else:
        p.flush()
        if opener >= 0:
          p.openers.delete(opener)
        p.pending.add(c)
        inc p.pos
    of '<':
      if not p.angleAutolink():
        p.pending.add(c)
        inc p.pos
    else:
      p.pending.add(c)
      inc p.pos
  p.flush()
  mergeText(p.children)

proc parseInlines*(text: string): seq[Node] {.gcsafe, raises: [MarkyError].} =
  ## Parses standalone inlines, leaving unresolved references literal.
  parseInlines(text, default(References))

proc headingLevel(line: string): int =
  ## Returns 1 to 6 for a heading line, else 0.
  var n = 0
  while n < line.len and line[n] == '#':
    inc n
  if n in 1 .. 6 and (n == line.len or line[n] == ' '):
    return n
  0

proc bulletStart(line: string): int =
  ## Returns the index where bullet content starts, or -1.
  var i = 0
  while i < line.len and i < 3 and line[i] == ' ':
    inc i
  if i < line.len and line[i] in {'*', '-'}:
    if i + 1 == line.len:
      return i + 1
    if line[i + 1] == ' ':
      return i + 2
  -1

proc isThematicBreak(line: string): bool =
  ## Recognizes three matching rule markers with optional spaces or tabs.
  var first = 0
  while first < line.len and line[first] == ' ':
    inc first
  if first > 3 or first >= line.len or line[first] notin {'-', '*', '_'}:
    return false
  let marker = line[first]
  var count = 0
  for i in first ..< line.len:
    if line[i] == marker:
      inc count
    elif line[i] notin {' ', '\t'}:
      return false
  count >= 3

proc fenceLength(line: string): int =
  ## Number of backticks if the line is a fence after up to 3 spaces, else 0.
  var first = 0
  while first < line.len and line[first] == ' ':
    inc first
  if first > 3 or first >= line.len:
    return 0
  let s = line[first .. ^1].strip(leading = false)
  var n = 0
  while n < s.len and s[n] == '`':
    inc n
  if n >= 3 and '`' notin s[n .. ^1]:
    return n
  0

proc isFenceClose(line: string, n: int): bool =
  ## Tests whether a line closes the current backtick fence.
  var first = 0
  while first < line.len and line[first] == ' ':
    inc first
  if first > 3 or first >= line.len:
    return false
  let s = line[first .. ^1].strip(leading = false)
  s.len >= n and s.allCharsInSet({'`'})

proc setextLevel(line: string): int =
  ## Recognizes a Setext underline with at most three leading spaces.
  var first = 0
  while first < line.len and line[first] == ' ':
    inc first
  if first > 3:
    return 0
  let content = line[first .. ^1].strip(leading = false)
  if content.len == 0:
    return 0
  if content.allCharsInSet({'='}):
    return 1
  if content.allCharsInSet({'-'}):
    return 2

proc parseReferenceLine(
  line: string,
  key: var string,
  target: var LinkTarget,
  hasTitle: var bool
): bool =
  ## Parses a single-line reference definition without allocating a table.
  var first = 0
  while first < line.len and line[first] == ' ':
    inc first
  if first > 3 or first >= line.len or line[first] != '[':
    return false
  let closing = scanLabel(line, first)
  if closing < 0 or closing + 1 >= line.len or line[closing + 1] != ':':
    return false
  key = referenceKey(line[first + 1 ..< closing])
  if key.len == 0:
    return false
  var pos = closing + 2
  skipWhitespace(line, pos)
  let destinationStart = pos
  if not scanDestination(line, pos, target.url) or pos == destinationStart:
    return false
  let beforeSpace = pos
  skipWhitespace(line, pos)
  hasTitle = false
  if pos < line.len:
    if pos == beforeSpace or not scanTitle(line, pos, target.title):
      return false
    skipWhitespace(line, pos)
    if pos != line.len:
      return false
    hasTitle = true
  true

proc referenceDefinition(
  lines: seq[string],
  index: int,
  references: var References
): int =
  ## Consumes a complete definition at a block boundary, keeping the first.
  var
    key = ""
    target: LinkTarget
    hasTitle = false
  if not parseReferenceLine(lines[index], key, target, hasTitle):
    return 0
  result = 1
  if not hasTitle and index + 1 < lines.len:
    let next = lines[index + 1]
    var titlePos = 0
    skipWhitespace(next, titlePos)
    var title = ""
    if scanTitle(next, titlePos, title):
      skipWhitespace(next, titlePos)
      if titlePos == next.len:
        target.title = title
        result = 2
  if key notin references:
    references[key] = target

proc quoteStart(line: string): int =
  ## Returns the content start after one optional-space blockquote marker.
  var first = 0
  while first < line.len and line[first] == ' ':
    inc first
  if first > 3 or first >= line.len or line[first] != '>':
    return -1
  inc first
  if first < line.len and line[first] in {' ', '\t'}:
    inc first
  first

proc splitTableRow(line: string): tuple[cells: seq[string], pipes: bool] =
  ## Splits structural pipes, unescaping literal pipes before inline parsing.
  let content = line.strip()
  var
    cell = ""
    pos = 0
    trailing = false
  while pos < content.len:
    trailing = false
    if content[pos] == '\\' and pos + 1 < content.len:
      if content[pos + 1] != '|':
        cell.add('\\')
      cell.add(content[pos + 1])
      pos += 2
    elif content[pos] == '|':
      result.cells.add(cell.strip())
      cell = ""
      result.pipes = true
      trailing = true
      inc pos
    else:
      cell.add(content[pos])
      inc pos
  result.cells.add(cell.strip())
  if content.len > 0 and content[0] == '|':
    result.cells.delete(0)
  if trailing and result.cells.len > 0:
    result.cells.setLen(result.cells.len - 1)

proc tableColumns(header, delimiter: string): seq[TableAlignment] =
  ## Recognizes matching header and delimiter cells with column alignments.
  var hasDash = false
  for c in delimiter:
    if c == '-':
      hasDash = true
    elif c notin {':', '|', ' ', '\t', '\r'}:
      return
  if not hasDash:
    return
  let
    head = splitTableRow(header)
    rule = splitTableRow(delimiter)
  if not (head.pipes or rule.pipes) or head.cells.len == 0 or
    head.cells.len != rule.cells.len:
      return
  for cell in rule.cells:
    var
      first = 0
      finish = cell.len
    let
      left = cell.startsWith(":")
      right = cell.endsWith(":")
    if left:
      inc first
    if right:
      dec finish
    if finish <= first:
      return @[]
    for i in first ..< finish:
      if cell[i] != '-':
        return @[]
    let alignment =
      if left and right:
        CenterAlignment
      elif left:
        LeftAlignment
      elif right:
        RightAlignment
      else:
        DefaultAlignment
    result.add(alignment)

proc tableContinuation(line: string): bool =
  ## Ends table rows at blank lines or another supported block structure.
  line.strip().len > 0 and headingLevel(line) == 0 and
    bulletStart(line) < 0 and fenceLength(line) == 0 and
    not isThematicBreak(line) and quoteStart(line) < 0

proc setRawInlineText(node: Node, text: string) =
  ## Stores unparsed inline source as a temporary Text child until resolveInlines.
  if text.len > 0:
    node.children = @[Node(kind: NodeKind.Text, text: text)]

proc tableRow(
  line: string,
  alignments: seq[TableAlignment],
  header = false
): Node =
  ## Creates a row with one cell per header, padding or ignoring extras.
  result = newNode(NodeKind.TableRow)
  let cells = splitTableRow(line).cells
  for i, alignment in alignments:
    let cell = newNode(NodeKind.TableCell)
    cell.alignment = alignment
    cell.header = header
    if i < cells.len:
      cell.setRawInlineText(cells[i])
    result.children.add(cell)

proc paragraphContinuation(line: string): bool =
  ## Allows lazy quote text only when it does not start another block.
  line.strip().len > 0 and headingLevel(line) == 0 and
    bulletStart(line) < 0 and fenceLength(line) == 0 and
    not isThematicBreak(line) and setextLevel(line) == 0 and
    quoteStart(line) < 0

proc updateQuoteTail(tail: var QuoteTail, content: string, depth: int) =
  ## Tracks the quoted leaf so only paragraph text can omit its marker.
  var
    line = content
    nested = 0
  while true:
    if tail.fence > 0 and nested == tail.fenceDepth:
      if isFenceClose(line, tail.fence):
        tail.fence = 0
      tail.paragraph = false
      return
    let start = quoteStart(line)
    if start < 0:
      break
    inc nested
    if depth + nested > MaxNesting:
      raise newException(
        MarkyError,
        "Blockquote nesting deeper than " & $MaxNesting
      )
    line = line[start .. ^1]
  tail.fence = 0
  if tail.table and nested == tail.tableDepth and tableContinuation(line):
    tail.paragraph = false
    return
  tail.table = false
  if tail.paragraph and nested == tail.tableDepth and
    tableColumns(tail.tableHeader, line).len > 0:
      tail.table = true
      tail.paragraph = false
      tail.tableHeader = ""
      return
  tail.tableHeader = ""
  if tail.reference:
    var
      pos = 0
      title = ""
    skipWhitespace(line, pos)
    if scanTitle(line, pos, title):
      skipWhitespace(line, pos)
      if pos == line.len:
        tail.reference = false
        tail.paragraph = false
        return
  tail.reference = false
  let fence = fenceLength(line)
  if fence > 0:
    tail.fence = fence
    tail.fenceDepth = nested
    tail.paragraph = false
  elif line.strip().len == 0 or headingLevel(line) > 0 or
    bulletStart(line) >= 0 or isThematicBreak(line) or
    (tail.paragraph and setextLevel(line) > 0):
      tail.paragraph = false
  else:
    if not tail.paragraph:
      var
        key = ""
        target: LinkTarget
        hasTitle = false
      if parseReferenceLine(line, key, target, hasTitle):
        tail.reference = not hasTitle
        return
    tail.paragraph = true
    tail.tableHeader = line
    tail.tableDepth = nested

proc parseBlocks(
  lines: seq[string],
  references: var References,
  depth: int,
  tableCells: var int
): seq[Node] =
  ## Parses bounded block containers while collecting shared references.
  var i = 0
  while i < lines.len:
    let
      line = lines[i]
      fence = fenceLength(line)
    if fence > 0:
      let node = newNode(NodeKind.CodeBlock)
      node.info = line.strip()[fence .. ^1].strip()
      inc i
      var body: seq[string]
      while i < lines.len and not isFenceClose(lines[i], fence):
        body.add(lines[i])
        inc i
      inc i
      if body.len > 0:
        node.text = body.join("\n") & "\n"
      result.add(node)
      continue
    if line.strip().len == 0:
      inc i
      continue
    if quoteStart(line) >= 0:
      if depth >= MaxNesting:
        raise newException(
          MarkyError,
          "Blockquote nesting deeper than " & $MaxNesting
        )
      var
        quoted: seq[string]
        tail: QuoteTail
      while i < lines.len:
        let current = lines[i]
        let start = quoteStart(current)
        if start >= 0:
          let content = current[start .. ^1]
          quoted.add(content)
          tail.updateQuoteTail(content, depth + 1)
        elif tail.paragraph and paragraphContinuation(current):
          quoted.add(current)
          if tableColumns(tail.tableHeader, current).len > 0:
            tail.table = true
            tail.paragraph = false
            tail.tableHeader = ""
          else:
            tail.tableHeader = current
        else:
          break
        inc i
      let node = newNode(NodeKind.Blockquote)
      node.children = parseBlocks(quoted, references, depth + 1, tableCells)
      result.add(node)
      continue
    if isThematicBreak(line):
      result.add(newNode(NodeKind.ThematicBreak))
      inc i
      continue
    let consumed = referenceDefinition(lines, i, references)
    if consumed > 0:
      i += consumed
      continue
    let level = headingLevel(line)
    if level > 0:
      let node = newNode(NodeKind.Heading)
      node.level = level
      var
        content = line[level .. ^1].strip()
        trailing = content.len
      while trailing > 0 and content[trailing - 1] == '#':
        dec trailing
      if trailing < content.len and
        (trailing == 0 or content[trailing - 1] == ' '):
          content = content[0 ..< trailing].strip()
      node.setRawInlineText(content)
      result.add(node)
      inc i
      continue
    if bulletStart(line) >= 0:
      let list = newNode(NodeKind.BulletList)
      while i < lines.len:
        let start = bulletStart(lines[i])
        if start < 0 or isThematicBreak(lines[i]):
          break
        let item = newNode(NodeKind.ListItem)
        item.setRawInlineText(lines[i][start .. ^1].strip())
        list.children.add(item)
        inc i
      result.add(list)
      continue
    let alignments =
      if i + 1 < lines.len:
        tableColumns(line, lines[i + 1])
      else:
        @[]
    if alignments.len > 0:
      if alignments.len > MaxTableCells - tableCells:
        raise newException(
          MarkyError,
          "Document has more than " & $MaxTableCells & " table cells"
        )
      let node = newNode(NodeKind.Table)
      node.children.add(tableRow(line, alignments, true))
      tableCells += alignments.len
      i += 2
      while i < lines.len and tableContinuation(lines[i]):
        if alignments.len > MaxTableCells - tableCells:
          raise newException(
            MarkyError,
            "Document has more than " & $MaxTableCells & " table cells"
          )
        node.children.add(tableRow(lines[i], alignments))
        tableCells += alignments.len
        inc i
      result.add(node)
      continue
    var
      paragraph: seq[string]
      headingLevelFound = 0
    while i < lines.len:
      let
        current = lines[i]
        underline = setextLevel(current)
      if paragraph.len > 0 and underline > 0:
        headingLevelFound = underline
        inc i
        break
      if current.strip().len == 0 or headingLevel(current) > 0 or
        bulletStart(current) >= 0 or fenceLength(current) > 0 or
        isThematicBreak(current) or quoteStart(current) >= 0:
          break
      if paragraph.len > 0 and i + 1 < lines.len and
        tableColumns(current, lines[i + 1]).len > 0:
          break
      paragraph.add(current.strip(trailing = false))
      inc i
    let node =
      if headingLevelFound > 0:
        Node(kind: NodeKind.Heading, level: headingLevelFound)
      else:
        newNode(NodeKind.Paragraph)
    node.setRawInlineText(paragraph.join("\n").strip(leading = false))
    result.add(node)

proc resolveInlines(nodes: seq[Node], references: References) =
  ## Resolves inline syntax after every blockquote's definitions are known.
  for node in nodes:
    if node.kind in {
      NodeKind.Paragraph, NodeKind.Heading, NodeKind.ListItem, NodeKind.TableCell
    }:
      if node.children.len == 1 and node.children[0].kind == NodeKind.Text:
        node.children = parseInlines(node.children[0].text, references)
    elif node.kind in {
      NodeKind.Blockquote, NodeKind.BulletList, NodeKind.Table, NodeKind.TableRow
    }:
      resolveInlines(node.children, references)

proc splitLinesNormalized(text: string): seq[string] =
  ## Splits text on LF, CRLF, or CR without copying LF-only inputs.
  var start = 0
  var i = 0
  while i < text.len:
    if text[i] == '\n':
      result.add(text[start ..< i])
      inc i
      start = i
    elif text[i] == '\r':
      result.add(text[start ..< i])
      inc i
      if i < text.len and text[i] == '\n':
        inc i
      start = i
    else:
      inc i
  result.add(text[start ..< text.len])

proc parseMarkdown*(text: string): Node {.gcsafe, raises: [MarkyError].} =
  ## Parses blocks before inlines so later definitions can resolve links.
  if text.len > MaxInputSize:
    raise newException(
      MarkyError,
      "Input larger than " & $MaxInputSize & " bytes"
    )
  let lines = splitLinesNormalized(text)
  var
    references: References
    tableCells = 0
  result = newNode(NodeKind.Document)
  result.children = parseBlocks(lines, references, 0, tableCells)
  resolveInlines(result.children, references)

proc appendEscapedHtml(result: var string, text: string) {.gcsafe, raises: [].} =
  ## Appends HTML-escaped text to result.
  for c in text:
    case c
    of '&': result.add("&amp;")
    of '<': result.add("&lt;")
    of '>': result.add("&gt;")
    of '"': result.add("&quot;")
    else: result.add(c)

proc escapeHtml*(text: string): string {.gcsafe, raises: [].} =
  ## Escapes text for use in HTML content or a double quoted attribute.
  result = newStringOfCap(text.len)
  result.appendEscapedHtml(text)

proc startsWithAsciiLower(text, prefix: string): bool {.inline.} =
  if text.len < prefix.len:
    return false
  for i in 0 ..< prefix.len:
    var c = text[i]
    if c in {'A' .. 'Z'}:
      c = chr(c.ord + 32)
    if c != prefix[i]:
      return false
  true

proc isSafeUrl*(url: string): bool {.gcsafe, raises: [].} =
  ## Allows http, https, mailto and relative URLs. Any other scheme is
  ## rejected, as is anything holding control characters.
  for c in url:
    if c < ' ' or c == '\127':
      return false
  if startsWithAsciiLower(url, "http://") or
      startsWithAsciiLower(url, "https://") or
      startsWithAsciiLower(url, "mailto:"):
    return true
  for c in url:
    if c == ':':
      return false
    if c in {'/', '?', '#'}:
      return true
  true

proc isExternalUrl(url: string): bool {.gcsafe, raises: [].} =
  ## Reports whether url uses an http or https scheme.
  startsWithAsciiLower(url, "http://") or startsWithAsciiLower(url, "https://")

proc headingSlug(node: Node): string {.gcsafe, raises: [].} =
  ## Builds a lowercase ASCII slug from a heading's plain text.
  let text = plainText(node.children)
  var pendingDash = false
  for c in text:
    if c in {'a' .. 'z', '0' .. '9'}:
      if pendingDash and result.len > 0:
        result.add('-')
      pendingDash = false
      result.add(c)
    elif c in {'A' .. 'Z'}:
      if pendingDash and result.len > 0:
        result.add('-')
      pendingDash = false
      result.add(chr(c.ord + 32))
    else:
      pendingDash = true

proc renderHtml(
  node: Node,
  options: HtmlOptions,
  result: var string
) {.gcsafe, raises: [].}

proc renderChildrenHtml(
  node: Node,
  options: HtmlOptions,
  result: var string
) {.gcsafe, raises: [].} =
  ## Appends rendered HTML for all children of a bounded node tree.
  for child in node.children:
    renderHtml(child, options, result)

proc renderHtml(
  node: Node,
  options: HtmlOptions,
  result: var string
) {.gcsafe, raises: [].} =
  ## Appends rendered HTML for a node into a single output buffer.
  case node.kind
  of Document:
    renderChildrenHtml(node, options, result)
  of Paragraph:
    if options.allowEmbeds and node.children.len == 1 and
      node.children[0].kind == NodeKind.Embed:
        renderChildrenHtml(node, options, result)
        result.add('\n')
    else:
      result.add("<p>")
      renderChildrenHtml(node, options, result)
      result.add("</p>\n")
  of Heading:
    let level = clamp(node.level, 1, 6)
    result.add("<h")
    result.add($level)
    if options.headingIds:
      let slug = headingSlug(node)
      if slug.len > 0:
        result.add(" id=\"")
        result.appendEscapedHtml(slug)
        result.add('"')
    result.add('>')
    renderChildrenHtml(node, options, result)
    result.add("</h")
    result.add($level)
    result.add(">\n")
  of Blockquote:
    result.add("<blockquote>\n")
    renderChildrenHtml(node, options, result)
    result.add("</blockquote>\n")
  of ThematicBreak:
    result.add("<hr />\n")
  of BulletList:
    result.add("<ul>\n")
    renderChildrenHtml(node, options, result)
    result.add("</ul>\n")
  of ListItem:
    result.add("<li>")
    renderChildrenHtml(node, options, result)
    result.add("</li>\n")
  of NodeKind.Table:
    result.add("<table>\n")
    if node.children.len > 0:
      result.add("<thead>\n")
      renderHtml(node.children[0], options, result)
      result.add("</thead>\n")
      if node.children.len > 1:
        result.add("<tbody>\n")
        for i in 1 ..< node.children.len:
          renderHtml(node.children[i], options, result)
        result.add("</tbody>\n")
    result.add("</table>\n")
  of TableRow:
    result.add("<tr>\n")
    renderChildrenHtml(node, options, result)
    result.add("</tr>\n")
  of TableCell:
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
    renderChildrenHtml(node, options, result)
    result.add("</")
    result.add(tag)
    result.add(">\n")
  of CodeBlock:
    if node.info.len > 0:
      result.add("<pre><code class=\"language-")
      result.appendEscapedHtml(node.info)
      result.add("\">")
    else:
      result.add("<pre><code>")
    result.appendEscapedHtml(node.text)
    result.add("</code></pre>\n")
  of Text:
    result.appendEscapedHtml(node.text)
  of Strong:
    result.add("<strong>")
    renderChildrenHtml(node, options, result)
    result.add("</strong>")
  of Emphasis:
    result.add("<em>")
    renderChildrenHtml(node, options, result)
    result.add("</em>")
  of Strikethrough:
    result.add("<del>")
    renderChildrenHtml(node, options, result)
    result.add("</del>")
  of Code:
    result.add("<code>")
    result.appendEscapedHtml(node.text)
    result.add("</code>")
  of Link:
    if isSafeUrl(node.url):
      result.add("<a href=\"")
      result.appendEscapedHtml(node.url)
      result.add('"')
      if node.title.len > 0:
        result.add(" title=\"")
        result.appendEscapedHtml(node.title)
        result.add('"')
      if isExternalUrl(node.url):
        if options.externalLinkTarget.len > 0:
          result.add(" target=\"")
          result.appendEscapedHtml(options.externalLinkTarget)
          result.add('"')
        if options.externalLinkRel.len > 0:
          result.add(" rel=\"")
          result.appendEscapedHtml(options.externalLinkRel)
          result.add('"')
      result.add('>')
      renderChildrenHtml(node, options, result)
      result.add("</a>")
    else:
      renderChildrenHtml(node, options, result)
  of Image:
    if isSafeUrl(node.url):
      result.add("<img src=\"")
      result.appendEscapedHtml(node.url)
      result.add("\" alt=\"")
      result.appendEscapedHtml(node.alt)
      result.add('"')
      if node.title.len > 0:
        result.add(" title=\"")
        result.appendEscapedHtml(node.title)
        result.add('"')
      result.add(" />")
    else:
      result.appendEscapedHtml(node.alt)
  of Embed:
    if isSafeUrl(node.url):
      if options.allowEmbeds:
        result.add("<div class=\"video-container\"><iframe width=\"853\" height=\"480\" src=\"")
        result.appendEscapedHtml(node.url)
        result.add('"')
        if node.title.len > 0:
          result.add(" title=\"")
          result.appendEscapedHtml(node.title)
          result.add('"')
        result.add(" frameborder=\"0\" allowfullscreen></iframe></div>")
      else:
        result.add("<a href=\"")
        result.appendEscapedHtml(node.url)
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
        result.appendEscapedHtml(
          if node.title.len > 0: node.title else: node.url
        )
        result.add("</a>")
  of SoftBreak:
    result.add('\n')
  of HardBreak:
    result.add("<br />\n")

proc toHtml*(
  node: Node,
  options = defaultHtmlOptions()
): string {.gcsafe, raises: [].} =
  ## Renders a node tree as HTML. All text and URLs are escaped and links
  ## with unsafe schemes are rendered as their text only.
  renderHtml(node, options, result)

proc markdownToHtml*(
  text: string,
  options = defaultHtmlOptions()
): string {.gcsafe, raises: [MarkyError].} =
  ## Parses markdown and renders it as HTML in one call.
  parseMarkdown(text).toHtml(options)

include marky/context
