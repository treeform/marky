## Marky: a small markdown subset parsed into a node tree, then rendered.
##
## Supported: `#` headings, `*` and `-` bullet lists, fenced code,
## paragraphs, `**strong**`, backtick code spans, `[links](url)`,
## `![images](url)`, YouTube embeds via the image syntax, hard breaks and
## backslash escapes. Everything else is plain text. There is no raw HTML.

import std/strutils

const
  MaxInputSize* = 1 shl 20
    ## Largest input in bytes. Longer input raises MarkyError.
  MaxNesting* = 32
    ## Deepest inline nesting of strong, links and images.
  MaxUrlLength* = 2048
    ## Longest URL a link or image may hold. Longer is plain text.

type
  MarkyError* = object of CatchableError
    ## Raised when the input breaks a size or nesting limit.

  NodeKind* = enum
    Document
    Paragraph
    Heading
    BulletList
    ListItem
    CodeBlock
    Text
    Strong
    Code
    Link
    Image
    Embed
    SoftBreak
    HardBreak

  Node* = ref object
    kind*: NodeKind
    level*: int      ## Heading: 1 to 6.
    text*: string    ## Text, Code, CodeBlock.
    info*: string    ## CodeBlock: the language after the opening fence.
    url*: string     ## Link, Image, Embed.
    alt*: string     ## Image.
    children*: seq[Node]

proc newNode(kind: NodeKind): Node =
  Node(kind: kind)

## Inline parsing

type
  Opener = object
    kind: NodeKind   ## Strong, Link or Image.
    index: int       ## Position of the literal opener text in children.
    active: bool     ## Links inside a closed link become literal text.

  InlineParser = object
    text: string
    pos: int
    pending: string
    children: seq[Node]
    openers: seq[Opener]

const
  Escapable = {'\\', '`', '*', '_', '[', ']', '(', ')', '!', '#', '-', '<', '>'}
  Whitespace = {' ', '\t', '\n'}

proc flush(p: var InlineParser) =
  if p.pending.len > 0:
    var node = newNode(Text)
    node.text = p.pending
    p.children.add(node)
    p.pending = ""

proc push(p: var InlineParser, kind: NodeKind, literal: string) =
  ## Records an opener and emits its text in case it never closes.
  p.flush()
  if p.openers.len >= MaxNesting:
    raise newException(MarkyError, "Inline nesting deeper than " & $MaxNesting)
  var node = newNode(Text)
  node.text = literal
  p.openers.add(Opener(kind: kind, index: p.children.len, active: true))
  p.children.add(node)

proc close(p: var InlineParser, openerIndex: int, wrapper: Node) =
  ## Wraps everything after the opener into wrapper and drops openers above.
  p.flush()
  let opener = p.openers[openerIndex]
  wrapper.children = p.children[opener.index + 1 .. ^1]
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

const YoutubePrefixes = [
  "https://www.youtube.com/watch?v=",
  "https://youtube.com/watch?v=",
  "https://youtu.be/",
  "https://www.youtube.com/embed/",
  "https://youtube.com/embed/",
  "http://www.youtube.com/watch?v=",
  "http://youtu.be/",
  "http://www.youtube.com/embed/",
]

proc youtubeId(url: string): string =
  ## Returns the video id if url points at a YouTube video, else "".
  var rest = url
  for prefix in YoutubePrefixes:
    if url.startsWith(prefix):
      rest = url[prefix.len .. ^1]
      var id = ""
      for c in rest:
        if c in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '-', '_'}:
          id.add(c)
        else:
          break
      if id.len == 11:
        return id
      return ""
  ""

proc scanUrl(text: string, start: int): int =
  ## Given text[start] == '(', returns the index of the matching ')' or -1.
  ## Parentheses inside the URL must balance and whitespace ends the scan.
  var depth = 0
  var i = start
  while i < text.len:
    let c = text[i]
    if i - start > MaxUrlLength:
      return -1
    if c in Whitespace or c < ' ':
      return -1
    elif c == '(':
      inc depth
    elif c == ')':
      dec depth
      if depth == 0:
        return i
    inc i
  -1

proc closeLink(p: var InlineParser, openerIndex: int, url: string) =
  let kind = p.openers[openerIndex].kind
  var node = newNode(kind)
  node.url = url
  p.close(openerIndex, node)
  while node.children.len > 0 and node.children[^1].kind == SoftBreak:
    node.children.setLen(node.children.len - 1)
  while node.children.len > 0 and node.children[0].kind == SoftBreak:
    node.children.delete(0)
  if kind == Image:
    node.alt = plainText(node.children)
    node.children = @[]
    let id = youtubeId(url)
    if id.len > 0:
      node.kind = Embed
      node.url = "https://www.youtube.com/embed/" & id
      node.alt = ""
  else:
    for i in 0 ..< p.openers.len:
      if p.openers[i].kind == Link:
        p.openers[i].active = false

proc parseCodeSpan(p: var InlineParser): bool =
  ## Handles a backtick run at p.pos. Returns false if it does not close.
  var n = 0
  while p.pos + n < p.text.len and p.text[p.pos + n] == '`':
    inc n
  var i = p.pos + n
  while i < p.text.len:
    if p.text[i] == '`':
      var m = 0
      while i + m < p.text.len and p.text[i + m] == '`':
        inc m
      if m == n:
        p.flush()
        var node = newNode(Code)
        node.text = p.text[p.pos + n ..< i].replace("\n", " ")
        p.children.add(node)
        p.pos = i + m
        return true
      i += m
    else:
      inc i
  false

proc mergeText(nodes: seq[Node]): seq[Node] =
  ## Joins neighbouring Text nodes left behind by unmatched openers.
  for node in nodes:
    if node.kind == Text and result.len > 0 and result[^1].kind == Text:
      result[^1].text.add(node.text)
    else:
      if node.children.len > 0:
        node.children = mergeText(node.children)
      result.add(node)

proc parseInlines*(text: string): seq[Node] =
  ## Parses inline markdown into a flat list of inline nodes.
  var p = InlineParser(text: text)
  while p.pos < p.text.len:
    let c = p.text[p.pos]
    let next = if p.pos + 1 < p.text.len: p.text[p.pos + 1] else: '\0'
    case c
    of '\\':
      if next in Escapable:
        p.pending.add(next)
        p.pos += 2
      elif next == '\n':
        p.flush()
        p.children.add(newNode(HardBreak))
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
      p.children.add(newNode(if hard: HardBreak else: SoftBreak))
      inc p.pos
    of '*':
      if next == '*':
        let after = if p.pos + 2 < p.text.len: p.text[p.pos + 2] else: '\n'
        let before = if p.pos > 0: p.text[p.pos - 1] else: '\n'
        let opener = p.findOpener({Strong})
        let empty = opener >= 0 and p.pending.len == 0 and
          p.children.len == p.openers[opener].index + 1
        if opener >= 0 and before notin Whitespace and not empty:
          p.close(opener, newNode(Strong))
        elif empty:
          p.openers.setLen(opener)
          p.pending.add("**")
        elif after notin Whitespace:
          p.push(Strong, "**")
        else:
          p.pending.add("**")
        p.pos += 2
      else:
        p.pending.add(c)
        inc p.pos
    of '!':
      if next == '[':
        p.push(Image, "![")
        p.pos += 2
      else:
        p.pending.add(c)
        inc p.pos
    of '[':
      p.push(Link, "[")
      inc p.pos
    of ']':
      let opener = p.findOpener({Link, Image})
      if opener < 0:
        p.pending.add(c)
        inc p.pos
      elif next == '(':
        let closing = scanUrl(p.text, p.pos + 1)
        if closing < 0:
          p.flush()
          p.openers.setLen(opener)
          p.pending.add(c)
          inc p.pos
        else:
          let url = p.text[p.pos + 2 ..< closing]
          p.closeLink(opener, url)
          p.pos = closing + 1
      else:
        p.flush()
        p.openers.setLen(opener)
        p.pending.add(c)
        inc p.pos
    else:
      p.pending.add(c)
      inc p.pos
  p.flush()
  mergeText(p.children)

## Block parsing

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

proc fenceLength(line: string): int =
  ## Number of backticks if the line is a fence, else 0.
  let s = line.strip()
  var n = 0
  while n < s.len and s[n] == '`':
    inc n
  if n >= 3 and '`' notin s[n .. ^1]:
    return n
  0

proc isFenceClose(line: string, n: int): bool =
  let s = line.strip()
  s.len >= n and s.allCharsInSet({'`'})

proc parseMarkdown*(text: string): Node =
  ## Parses markdown into a Document node.
  if text.len > MaxInputSize:
    raise newException(MarkyError, "Input larger than " & $MaxInputSize & " bytes")
  result = newNode(Document)
  let lines = text.replace("\r\n", "\n").replace("\r", "\n").split('\n')
  var i = 0
  while i < lines.len:
    let line = lines[i]
    let fence = fenceLength(line)
    if fence > 0:
      var node = newNode(CodeBlock)
      node.info = line.strip()[fence .. ^1].strip()
      inc i
      var body: seq[string]
      while i < lines.len and not isFenceClose(lines[i], fence):
        body.add(lines[i])
        inc i
      inc i
      if body.len > 0:
        node.text = body.join("\n") & "\n"
      result.children.add(node)
      continue
    if line.strip().len == 0:
      inc i
      continue
    let level = headingLevel(line)
    if level > 0:
      var node = newNode(Heading)
      node.level = level
      var content = line[level .. ^1].strip()
      var trailing = content.len
      while trailing > 0 and content[trailing - 1] == '#':
        dec trailing
      if trailing < content.len and (trailing == 0 or content[trailing - 1] == ' '):
        content = content[0 ..< trailing].strip()
      node.children = parseInlines(content)
      result.children.add(node)
      inc i
      continue
    if bulletStart(line) >= 0:
      var list = newNode(BulletList)
      while i < lines.len:
        let start = bulletStart(lines[i])
        if start < 0:
          break
        var item = newNode(ListItem)
        item.children = parseInlines(lines[i][start .. ^1].strip())
        list.children.add(item)
        inc i
      result.children.add(list)
      continue
    var paragraph: seq[string]
    while i < lines.len:
      let l = lines[i]
      if l.strip().len == 0 or headingLevel(l) > 0 or
          bulletStart(l) >= 0 or fenceLength(l) > 0:
        break
      paragraph.add(l.strip(trailing = false))
      inc i
    var node = newNode(Paragraph)
    node.children = parseInlines(paragraph.join("\n").strip(leading = false))
    result.children.add(node)

## HTML rendering

proc escapeHtml*(text: string): string =
  ## Escapes text for use in HTML content or a double quoted attribute.
  result = newStringOfCap(text.len)
  for c in text:
    case c
    of '&': result.add("&amp;")
    of '<': result.add("&lt;")
    of '>': result.add("&gt;")
    of '"': result.add("&quot;")
    else: result.add(c)

proc isSafeUrl*(url: string): bool =
  ## Allows http, https, mailto and relative URLs. Any other scheme is
  ## rejected, as is anything holding control characters.
  for c in url:
    if c < ' ' or c == '\127':
      return false
  let lower = url.toLowerAscii()
  if lower.startsWith("http://") or lower.startsWith("https://") or
      lower.startsWith("mailto:"):
    return true
  for c in lower:
    if c == ':':
      return false
    if c in {'/', '?', '#'}:
      return true
  true

proc toHtml*(node: Node): string {.gcsafe.}

proc childrenHtml(node: Node): string {.gcsafe.} =
  for child in node.children:
    result.add(toHtml(child))

proc toHtml*(node: Node): string {.gcsafe.} =
  ## Renders a node tree as HTML. All text and URLs are escaped and links
  ## with unsafe schemes are rendered as their text only.
  case node.kind
  of Document:
    childrenHtml(node)
  of Paragraph:
    if node.children.len == 1 and node.children[0].kind == Embed:
      childrenHtml(node) & "\n"
    else:
      "<p>" & childrenHtml(node) & "</p>\n"
  of Heading:
    "<h" & $node.level & ">" & childrenHtml(node) & "</h" & $node.level & ">\n"
  of BulletList:
    "<ul>\n" & childrenHtml(node) & "</ul>\n"
  of ListItem:
    "<li>" & childrenHtml(node) & "</li>\n"
  of CodeBlock:
    if node.info.len > 0:
      "<pre><code class=\"language-" & escapeHtml(node.info) & "\">" &
        escapeHtml(node.text) & "</code></pre>\n"
    else:
      "<pre><code>" & escapeHtml(node.text) & "</code></pre>\n"
  of Text:
    escapeHtml(node.text)
  of Strong:
    "<strong>" & childrenHtml(node) & "</strong>"
  of Code:
    "<code>" & escapeHtml(node.text) & "</code>"
  of Link:
    if isSafeUrl(node.url):
      "<a href=\"" & escapeHtml(node.url) & "\">" & childrenHtml(node) & "</a>"
    else:
      childrenHtml(node)
  of Image:
    if isSafeUrl(node.url):
      "<img src=\"" & escapeHtml(node.url) & "\" alt=\"" &
        escapeHtml(node.alt) & "\" />"
    else:
      escapeHtml(node.alt)
  of Embed:
    "<div class=\"video-container\"><iframe width=\"853\" height=\"480\" src=\"" &
      escapeHtml(node.url) &
      "\" frameborder=\"0\" allowfullscreen></iframe></div>"
  of SoftBreak:
    "\n"
  of HardBreak:
    "<br />\n"

proc markdownToHtml*(text: string): string =
  ## Parses markdown and renders it as HTML in one call.
  parseMarkdown(text).toHtml()
