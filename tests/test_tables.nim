import std/[strutils, tables], marky

const
  TableSamples = [
    "| Name | Count |\n| :--- | ---: |\n| Ada | 12 |\n| Grace | 3 |",
    "Name | Count\n--- | ---\nAda | 12\nGrace |",
    "| One | Two |\n| :-: | -: |\n| **bold** | `code` |",
    "| f\\|oo |\n| ------ |\n| b `\\|` az |\n| b **\\|** im |",
    "| Ref |\n| --- |\n| [label][ref] |\n\n[ref]: https://example.com",
    "> | Name | Count |\n> | --- | --- |\n> | Ada | 12 |\nOutside",
    "| café | 世界 |\n| --- | --- |\n| élève | 😊 |"
  ]

var tableCtx = initMarkyContext()

proc checkTable(source, expected: string) =
  ## Compares parsed HTML against an exact table rendering.
  let rendered = markdownToHtml(source)
  doAssert rendered == expected, source & "\n" & rendered
  tableCtx.parse(source)
  let flatRendered = tableCtx.toHtml()
  doAssert flatRendered == expected,
    "MarkyContext mismatch:\n" & source & "\n" & flatRendered

proc testTables*() =
  ## Exercises table nodes, inline contents, bounds, and streamed prefixes.
  echo "Testing table headers and alignment."
  checkTable(
    "| foo | bar |\n| --- | --- |\n| baz | bim |",
    "<table>\n<thead>\n<tr>\n<th>foo</th>\n<th>bar</th>\n" &
      "</tr>\n</thead>\n<tbody>\n<tr>\n<td>baz</td>\n<td>bim</td>\n" &
      "</tr>\n</tbody>\n</table>\n"
  )
  checkTable(
    "| abc | defghi |\n:-: | -----------:\nbar | baz",
    "<table>\n<thead>\n<tr>\n<th align=\"center\">abc</th>\n" &
      "<th align=\"right\">defghi</th>\n</tr>\n</thead>\n<tbody>\n" &
      "<tr>\n<td align=\"center\">bar</td>\n" &
      "<td align=\"right\">baz</td>\n</tr>\n</tbody>\n</table>\n"
  )
  let table = parseMarkdown(
    "plain | left | center | right\n- | :- | :-: | -:\nx | y"
  ).children[0]
  var stdTable: Table[string, int]
  stdTable["ok"] = 1
  doAssert stdTable["ok"] == 1
  doAssert table.kind == NodeKind.Table
  doAssert table.children.len == 2
  for i, alignment in [
    DefaultAlignment, LeftAlignment, CenterAlignment, RightAlignment
  ]:
    for row in table.children:
      doAssert row.kind == TableRow and row.children.len == 4
      doAssert row.children[i].kind == TableCell
      doAssert row.children[i].alignment == alignment
    doAssert table.children[0].children[i].header
    doAssert not table.children[1].children[i].header
  doAssert table.children[1].children[2].children.len == 0
  doAssert table.children[1].children[3].children.len == 0

  echo "Testing table pipes, empty cells, and inline contents."
  checkTable(
    "| f\\|oo |\n| ------ |\n| b `\\|` az |\n| b **\\|** im |",
    "<table>\n<thead>\n<tr>\n<th>f|oo</th>\n</tr>\n</thead>\n" &
      "<tbody>\n<tr>\n<td>b <code>|</code> az</td>\n</tr>\n" &
      "<tr>\n<td>b <strong>|</strong> im</td>\n</tr>\n" &
      "</tbody>\n</table>\n"
  )
  let escaped = parseMarkdown(
    "| A | B |\n| - | - |\n| \\\\| second |\n| \\\\\\| literal | next |"
  ).children[0]
  doAssert escaped.children[1].children[0].children[0].text == "\\"
  doAssert escaped.children[1].children[1].children[0].text == "second"
  doAssert escaped.children[2].children[0].children[0].text == "\\| literal"
  doAssert escaped.children[2].children[1].children[0].text == "next"
  let empty = parseMarkdown("| A | B |\n|-|-|\n||\n| x | y | ignored |").children[0]
  doAssert empty.children.len == 3
  doAssert empty.children[1].children.len == 2
  doAssert empty.children[1].children[0].children.len == 0
  doAssert empty.children[1].children[1].children.len == 0
  doAssert empty.children[2].children.len == 2
  doAssert "ignored" notin empty.toHtml()
  let inlines = markdownToHtml(
    "| Header |\n| --- |\n| [label][ref] **bold** _italic_ ~~gone~~ |\n\n" &
      "[ref]: https://example.com"
  )
  doAssert "<a href=\"https://example.com\">label</a>" in inlines
  doAssert "<strong>bold</strong> <em>italic</em> <del>gone</del>" in inlines
  doAssert "<td>&lt;script&gt;&amp;</td>" in markdownToHtml(
    "| H |\n| - |\n| <script>& |"
  )
  doAssert "<td>bad</td>" in markdownToHtml(
    "| H |\n| - |\n| [bad](javascript:evil) |"
  )

  echo "Testing table boundaries and incomplete syntax."
  for source in [
    "| A | B |\n| --- |\n| row |",
    "| A | B |\n| --- | : |",
    "| A | B |\n| --- | - - |",
    "| A | B |\n| --- | --x |",
    "A \\| B\n---"
  ]:
    doAssert parseMarkdown(source).children[0].kind != NodeKind.Table
  doAssert parseMarkdown("A\n---").children[0].kind == Heading
  doAssert parseMarkdown("A\n|-|").children[0].kind == NodeKind.Table
  doAssert parseMarkdown("| A |\n---").children[0].kind == NodeKind.Table
  doAssert parseMarkdown("||\n|-|").children[0].kind == NodeKind.Table
  for following in ["# Heading", "> Quote", "- List", "---", "```\ncode"]:
    let document = parseMarkdown("| A |\n|-|\n" & following)
    doAssert document.children.len == 2
    doAssert document.children[0].kind == NodeKind.Table
    doAssert document.children[0].children.len == 1
  let ordinary = parseMarkdown("A | B\n- | -\nrow\n\nParagraph")
  doAssert ordinary.children.len == 2
  doAssert ordinary.children[0].children.len == 2
  doAssert ordinary.children[0].children[1].children[0].children[0].text ==
    "row"
  doAssert ordinary.children[1].kind == Paragraph
  let adjacent = parseMarkdown("Paragraph\nA | B\n- | -\nvalue | 1")
  doAssert adjacent.children.len == 2
  doAssert adjacent.children[0].kind == Paragraph
  doAssert adjacent.children[1].kind == NodeKind.Table
  doAssert "<table>" notin markdownToHtml("```\nA | B\n- | -\n```")

  echo "Testing tables inside blockquotes."
  for prefix in ["> ", ">> ", "> > "]:
    let source = prefix & "A | B\n" & prefix & "- | -\n" &
      prefix & "row | value\nOutside"
    let document = parseMarkdown(source)
    doAssert document.children.len == 2
    doAssert document.children[0].kind == Blockquote
    doAssert document.children[1].kind == Paragraph
    doAssert document.toHtml().endsWith("<p>Outside</p>\n")
    let lazyHeader = parseMarkdown(
      prefix & "Lead\nA | B\n" & prefix & "|-|-|\nOutside"
    )
    doAssert lazyHeader.children.len == 2
    doAssert lazyHeader.toHtml().endsWith("<p>Outside</p>\n")
    let interrupted = parseMarkdown(
      prefix & "A | B\nlazy\n" & prefix & "|-|-|\nOutside"
    )
    doAssert interrupted.children.len == 1
    doAssert "<table>" notin interrupted.toHtml()
    doAssert "|-|-|\nOutside</p>" in interrupted.toHtml()
    let lazyDelimiter = parseMarkdown(
      prefix & "A | B\n|-|-|\nOutside"
    )
    doAssert lazyDelimiter.children.len == 2
    doAssert lazyDelimiter.toHtml().endsWith("<p>Outside</p>\n")
  let afterQuote = parseMarkdown(
    "> A | B\n> - | -\n> row | value\n>\n> Paragraph\nlazy continuation"
  )
  doAssert afterQuote.children.len == 1
  doAssert afterQuote.children[0].children.len == 2
  doAssert afterQuote.children[0].children[1].kind == Paragraph
  doAssert "Paragraph\nlazy continuation" in afterQuote.toHtml()

  echo "Testing bounded padded table cells."
  var large = "|" & " H |".repeat(256) & "\n|" & " - |".repeat(256)
  large.add("\nx".repeat(255))
  doAssert parseMarkdown(large).children[0].children.len == 256
  for source in [large & "\nx", large & "\n\n> H |\n> - |"]:
    var rejected = false
    try:
      discard parseMarkdown(source)
    except MarkyError:
      rejected = true
    doAssert rejected, "Padded cells must have a document-wide limit."

  echo "Testing tables while streaming."
  for source in TableSamples:
    for length in 0 .. source.len:
      let
        prefix = source[0 ..< length]
        document = parseMarkdown(prefix)
        rendered = document.toHtml()
      doAssert document.kind == Document
      doAssert rendered == markdownToHtml(prefix)
      doAssert rendered.len <= prefix.len * 25 + 100
  echo "All table tests passed."
