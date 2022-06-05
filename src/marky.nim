import jsony, json, strutils

type
  TokenKind = enum
    Characters
    NewLine
    Tab
    Star
    Underline
    Dash

  Token = object
    kind*: TokenKind
    location*: int
    text*: string

  NodeKind = enum
    Document
    Text
    Peragraph
    Emph
    Strong
    CodeBlock
    # Headering1
    # Heading2
    # Link
    OrderedList
    UnorderedList

  Node = ref object
    kind: NodeKind
    text: string
    nodes: seq[Node]

proc isSpaes(s: string): bool =
  # Checks to see if current string is all spaces
  for c in s:
    if c != ' ':
      return false
  return true

proc hasPrefix(s, prefix: string): bool =
  # Checks to see if current string starts with 4 spaces
  if s.len < prefix.len:
    return false
  for i in 0 ..< prefix.len:
    if s[i] != prefix[i]:
      return false
  return true

proc newToken(kind: TokenKind, location: int, text: string): Token =
  Token(kind: kind, location: location, text: text)

proc parseTokens*(text: string): seq[Token] =
  var 
    i = 0
    run = ""
    
  template finishRun() =
    if run.len != 0: 
      result.add newToken(Characters, i, run)
      run = ""
  
  template eat(c: char): bool =
    if i < text.len and text[i] == c:
      inc i
      true
    else:
      false

  while i < text.len:
    if eat '*':
      finishRun()
      var count = "*"
      if eat '*':
        count.add "*"
      if eat '*':
        count.add "*"
      result.add newToken(Star, i, count)
    elif eat '_':
      finishRun()
      var count = "_"
      if eat '_':
        count.add "_"
      if eat '_':
        count.add "_"
      result.add newToken(Underline, i, count)
    elif eat '\n':
      finishRun()
      result.add newToken(NewLine, i, "\n")
    elif eat '\t':
      finishRun()
      result.add newToken(Tab, i, "\t")
    elif eat '-':  
      finishRun()
      result.add newToken(Dash, i, "-")
    else:
      run.add(text[i])
      inc i
  finishRun()

proc parseNode(tokens: seq[Token], i: var int): Node =
  while i < tokens.len:
    let t = tokens[i]
    inc i
    if t.kind == Star or t.kind == Underline:
      var nodes: seq[Node]
      while i < tokens.len:
        if tokens[i].text == t.text:
          inc i
          break
        nodes.add tokens.parseNode(i)
      case t.text.len:
        of 1:
          return Node(kind: Emph, nodes: nodes)
        of 2:
          return Node(kind: Strong, nodes: nodes)
        of 3:
          return Node(kind: Emph, nodes: @[
            Node(kind: Strong, nodes: nodes)
          ])
        else: 
          raise newException(ValueError, "invalid")
        
    else:
      return Node(kind: Text, text: t.text)  

proc parsePeragraph(tokens: seq[Token], i: var int): Node =
  var nodes: seq[Node]
  while i < tokens.len:
    #echo "tokens[", i, "]=", tokens[i]
    if i + 1 < tokens.len and tokens[i].kind == NewLine and tokens[i+1].kind == NewLine:
      i += 2
      break
    # elif tokens[i].kind == NewLine:
    #   inc i
    else:
      nodes.add tokens.parseNode(i)
  
  # strop spaces in front of the peragraph
  while nodes.len > 0 and nodes[0].text.isSpaes:
    nodes = nodes[1..^1]
    
  if nodes.len > 0 and nodes[0].text == "\t":
    # Its a cobe block if it starts with \t
    nodes = nodes[1..^1]
    return Node(kind: CodeBlock, nodes: nodes)  

  if nodes.len > 0 and nodes[0].text.hasPrefix("    "):
    # Its a cobe block if it starts with "    "
    nodes[0].text.removePrefix("    ")
    for j in 0 ..< nodes.len:
      if nodes[j].text == "\n":
        if j + 1 < nodes.len and nodes[j+1].text.hasPrefix("    "):
          nodes[j+1].text.removePrefix("    ")

    return Node(kind: CodeBlock, nodes: nodes)  
  if nodes.len > 0 and nodes[0].text == "-":
    # Its a bullet point list
    # nodes[0].text.removePrefix("    ")
    # for j in 0 ..< nodes.len:
    #   if nodes[j].text == "\n":
    #     if j + 1 < nodes.len and nodes[j+1].text.hasPrefix("    "):
    #       nodes[j+1].text.removePrefix("    ")

    nodes = nodes[1..^1]
    return Node(kind: UnorderedList, nodes: nodes)  

  else:
    # Peragraph
    return Node(kind: Peragraph, nodes: nodes)  

proc parse*(text: string): Node =
  let tokens = parseTokens(text)
  var i = 0
  result = Node(kind: Document)
  while i < tokens.len:
    result.nodes.add parsePeragraph(tokens, i)

proc toXml(node: Node, xml: var string) =
  xml.add("<")
  xml.add(($node.kind).toLowerAscii)
  xml.add(">")

  xml.add(node.text.toJson()[1..^2])

  for n in node.nodes:
    n.toXml(xml)

  xml.add("</")
  xml.add(($node.kind).toLowerAscii)
  xml.add(">")

proc toXml(node: Node): string =
#   result = """<?xml version="1.0" encoding="UTF-8"?>
# <!DOCTYPE document SYSTEM "CommonMark.dtd">

# """
  node.toXml(result)


proc toHtml(node: Node, html: var string) =
  case node.kind:
    of Document, Text:
      discard
    of Peragraph:
      html.add("<p>")
    of Emph:
      html.add("<em>")
    of Strong:
      html.add("<strong>")
    of CodeBlock:
      html.add("<pre><code>")
    of OrderedList:
      html.add("<ol>")
    of UnorderedList:
      html.add("<ul>\n")
      
  html.add(node.text)

  for n in node.nodes:
    n.toHtml(html)

  case node.kind:
    of Document, Text:
      discard
    of Peragraph:
      html.add("</p>\n")
    of Emph:
      html.add("</em>")
    of Strong:
      html.add("</strong>")
    of CodeBlock:
      html.add("</code></pre>\n")
    of OrderedList:
      html.add("</ol>")
    of UnorderedList:
      html.add("</ul>")
    

proc toHtml*(node: Node): string =
  result = ""
  node.toHtml(result)

when isMainModule:
  let text = """
  hi ***there***!
  """

  for t in parseTokens(text):
    echo t.kind, ":", t.text.toJson()

  echo parse(text).toHtml()