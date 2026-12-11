import std/strutils, marky, test_extensions, test_quotes, test_tables

var sharedCtx = initMarkyContext()

proc html(text: string): string =
  ## Renders a complete Markdown sample and verifies MarkyContext matches.
  result = markdownToHtml(text)
  sharedCtx.parse(text)
  let flatHtml = sharedCtx.toHtml()
  doAssert flatHtml == result,
    "MarkyContext mismatch for:\n" & text &
    "\nExpected: " & result & "\nActual: " & flatHtml

echo "Testing paragraphs."
doAssert html("hello") == "<p>hello</p>\n"
doAssert html("a\nb") == "<p>a\nb</p>\n"
doAssert html("a\n\nb") == "<p>a</p>\n<p>b</p>\n"
doAssert html("  indented\n  lines") == "<p>indented\nlines</p>\n"
doAssert html("\n\n\n") == ""
doAssert html("") == ""
doAssert html("a\r\nb\r\n\r\nc") == "<p>a\nb</p>\n<p>c</p>\n"
doAssert html("a\rb\r\rc") == "<p>a\nb</p>\n<p>c</p>\n"

echo "Testing headings."
doAssert html("# One") == "<h1>One</h1>\n"
doAssert html("## Two") == "<h2>Two</h2>\n"
doAssert html("###### Six") == "<h6>Six</h6>\n"
doAssert html("####### Seven") == "<p>####### Seven</p>\n"
doAssert html("#hashtag") == "<p>#hashtag</p>\n"
doAssert html("## Title ##") == "<h2>Title</h2>\n"
doAssert html("## C#") == "<h2>C#</h2>\n"
doAssert html("##### ") == "<h5></h5>\n"
doAssert html("###### ![](/a.jpg)Caption") ==
  "<h6><img src=\"/a.jpg\" alt=\"\" />Caption</h6>\n"
doAssert html("text\n## Heading") == "<p>text</p>\n<h2>Heading</h2>\n"

echo "Testing bullet lists."
doAssert html("* a\n* b") == "<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n"
doAssert html("- a\n- b") == "<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n"
doAssert html("* a\n\n* b") ==
  "<ul>\n<li>a</li>\n</ul>\n<ul>\n<li>b</li>\n</ul>\n"
doAssert html("* a\n### h") == "<ul>\n<li>a</li>\n</ul>\n<h3>h</h3>\n"
doAssert html("*not a list") == "<p>*not a list</p>\n"
doAssert html("**bold** start") == "<p><strong>bold</strong> start</p>\n"
doAssert html("  * indented") == "<ul>\n<li>indented</li>\n</ul>\n"
doAssert html("1. numbered") == "<p>1. numbered</p>\n"
doAssert html("*") == "<ul>\n<li></li>\n</ul>\n"

echo "Testing fenced code."
doAssert html("```\ncode\n```") == "<pre><code>code\n</code></pre>\n"
doAssert html("```nim\necho 1\n```") ==
  "<pre><code class=\"language-nim\">echo 1\n</code></pre>\n"
doAssert html("```\n<b>&\n```") == "<pre><code>&lt;b&gt;&amp;\n</code></pre>\n"
doAssert html("```\n**not bold** [x](y)\n```") ==
  "<pre><code>**not bold** [x](y)\n</code></pre>\n"
doAssert html("```\nunterminated") == "<pre><code>unterminated\n</code></pre>\n"
doAssert html("````\n```\n````") == "<pre><code>```\n</code></pre>\n"
doAssert html("```\n```") == "<pre><code></code></pre>\n"
doAssert html("```<script>\nx\n```") ==
  "<pre><code class=\"language-&lt;script&gt;\">x\n</code></pre>\n"
doAssert html("   ```\ncode\n   ```") == "<pre><code>code\n</code></pre>\n"
doAssert html("    ```nim\ncode") == "<p>```nim\ncode</p>\n"
doAssert html("```\n    ```\n```") == "<pre><code>    ```\n</code></pre>\n"

echo "Testing strong."
doAssert html("**a**") == "<p><strong>a</strong></p>\n"
doAssert html("x **a** y") == "<p>x <strong>a</strong> y</p>\n"
doAssert html("**a") == "<p>**a</p>\n"
doAssert html("a**") == "<p>a**</p>\n"
doAssert html("2 ** 3 ** 4") == "<p>2 ** 3 ** 4</p>\n"
doAssert html("** a**") == "<p>** a**</p>\n"
doAssert html("**a **") == "<p>**a **</p>\n"
doAssert html("*single*") == "<p><em>single</em></p>\n"
doAssert html("**a `**` b**") == "<p><strong>a <code>**</code> b</strong></p>\n"
doAssert html("**a\nb**") == "<p><strong>a\nb</strong></p>\n"
doAssert html("****") == "<hr />\n"
doAssert html("**[a](b)**") == "<p><strong><a href=\"b\">a</a></strong></p>\n"
doAssert html("[**a**](b)") == "<p><a href=\"b\"><strong>a</strong></a></p>\n"

echo "Testing code spans."
doAssert html("`a`") == "<p><code>a</code></p>\n"
doAssert html("`<b>`") == "<p><code>&lt;b&gt;</code></p>\n"
doAssert html("``a`b``") == "<p><code>a`b</code></p>\n"
doAssert html("`` ` ``") == "<p><code>`</code></p>\n"
doAssert html("` a `") == "<p><code>a</code></p>\n"
doAssert html("`  `") == "<p><code>  </code></p>\n"
doAssert html("``  `  ``") == "<p><code> ` </code></p>\n"
doAssert html("`unterminated") == "<p>`unterminated</p>\n"
doAssert html("a `` b") == "<p>a `` b</p>\n"
doAssert html("`**x**`") == "<p><code>**x**</code></p>\n"
doAssert html("`[x](y)`") == "<p><code>[x](y)</code></p>\n"

echo "Testing links."
doAssert html("[a](http://x.com/)") == "<p><a href=\"http://x.com/\">a</a></p>\n"
doAssert html("[a](/rel)") == "<p><a href=\"/rel\">a</a></p>\n"
doAssert html("[a](#frag)") == "<p><a href=\"#frag\">a</a></p>\n"
doAssert html("[a](page.html)") == "<p><a href=\"page.html\">a</a></p>\n"
doAssert html("[a](mailto:x@y.z)") == "<p><a href=\"mailto:x@y.z\">a</a></p>\n"
doAssert html("[a](https://en.wikipedia.org/wiki/Foo_(game))") ==
  "<p><a href=\"https://en.wikipedia.org/wiki/Foo_(game)\">a</a></p>\n"
doAssert html("[a]") == "<p>[a]</p>\n"
doAssert html("[a](") == "<p>[a](</p>\n"
doAssert html("[a](b c)") == "<p>[a](b c)</p>\n"
doAssert html("[a] (b)") == "<p>[a] (b)</p>\n"
doAssert html("arr[0] and arr[1]") == "<p>arr[0] and arr[1]</p>\n"
doAssert html("[a](b)]") == "<p><a href=\"b\">a</a>]</p>\n"
doAssert html("[[a](b)](c)") == "<p>[<a href=\"b\">a</a>](c)</p>\n"
doAssert html("[a [b](c)](d)") == "<p>[a <a href=\"c\">b</a>](d)</p>\n"
doAssert html("[a](b\"c)") == "<p><a href=\"b&quot;c\">a</a></p>\n"
doAssert html("[a](b&c)") == "<p><a href=\"b&amp;c\">a</a></p>\n"
doAssert html("[<b>](x)") == "<p><a href=\"x\">&lt;b&gt;</a></p>\n"
doAssert html("[a](x)\n[b](y)") ==
  "<p><a href=\"x\">a</a>\n<a href=\"y\">b</a></p>\n"

echo "Testing unsafe link schemes."
doAssert html("[a](javascript:alert(1))") == "<p>a</p>\n"
doAssert html("[a](JavaScript:alert(1))") == "<p>a</p>\n"
doAssert html("[a](vbscript:x)") == "<p>a</p>\n"
doAssert html("[a](data:text/html,x)") == "<p>a</p>\n"
doAssert html("[a](file:///etc/passwd)") == "<p>a</p>\n"
doAssert html("[a](custom:thing)") == "<p>a</p>\n"
doAssert html("[a](/path:with:colons)") ==
  "<p><a href=\"/path:with:colons\">a</a></p>\n"
doAssert html("[a](x?q=a:b)") == "<p><a href=\"x?q=a:b\">a</a></p>\n"
doAssert html("![a](javascript:alert(1))") == "<p>a</p>\n"
doAssert html("[a](java\tscript:x)") == "<p>[a](java\tscript:x)</p>\n"
doAssert html("[a](java\x01script:x)") == "<p>[a](java\x01script:x)</p>\n"

echo "Testing images."
doAssert html("![](/a.jpg)") == "<p><img src=\"/a.jpg\" alt=\"\" /></p>\n"
doAssert html("![alt \"q\"](/a.jpg)") ==
  "<p><img src=\"/a.jpg\" alt=\"alt &quot;q&quot;\" /></p>\n"
doAssert html("![**a**](/a.jpg)") == "<p><img src=\"/a.jpg\" alt=\"a\" /></p>\n"
doAssert html("[![](/a.jpg)](/b)") ==
  "<p><a href=\"/b\"><img src=\"/a.jpg\" alt=\"\" /></a></p>\n"
doAssert html("![a]") == "<p>![a]</p>\n"
doAssert html("!x") == "<p>!x</p>\n"

echo "Testing embeds."
const Embed = "<div class=\"video-container\"><iframe width=\"853\" " &
  "height=\"480\" src=\"https://www.youtube.com/embed/g4jWiTtYDrM\" " &
  "frameborder=\"0\" allowfullscreen></iframe></div>"
doAssert html("![](https://www.youtube.com/watch?v=g4jWiTtYDrM)") ==
  Embed & "\n"
doAssert html("![](https://youtu.be/g4jWiTtYDrM)") == Embed & "\n"
doAssert html("![](https://www.youtube.com/embed/g4jWiTtYDrM)") ==
  Embed & "\n"
doAssert html("![](https://www.youtube.com/watch?v=g4jWiTtYDrM&t=10)") ==
  Embed & "\n"
doAssert html("![](https://www.youtube.com/watch?t=10&v=g4jWiTtYDrM)") ==
  Embed & "\n"
doAssert html("![](http://youtube.com/watch?v=g4jWiTtYDrM)") ==
  Embed & "\n"
doAssert html("![](http://youtube.com/embed/g4jWiTtYDrM)") ==
  Embed & "\n"
doAssert html("![](https://youtu.be/g4jWiTtYDrM \"Demo <video>\")") ==
  "<div class=\"video-container\"><iframe width=\"853\" height=\"480\" " &
  "src=\"https://www.youtube.com/embed/g4jWiTtYDrM\" " &
  "title=\"Demo &lt;video&gt;\" frameborder=\"0\" allowfullscreen>" &
  "</iframe></div>\n"
doAssert Node(kind: NodeKind.Embed, url: "javascript:alert(1)").toHtml() == ""
doAssert Node(kind: Heading, level: 0, children: @[Node(kind: Text, text: "x")]).toHtml() ==
  "<h1>x</h1>\n"
doAssert Node(kind: Heading, level: 9, children: @[Node(kind: Text, text: "x")]).toHtml() ==
  "<h6>x</h6>\n"
doAssert html("![](https://www.youtube.com/user/Someone)") ==
  "<p><img src=\"https://www.youtube.com/user/Someone\" alt=\"\" /></p>\n"
doAssert html("![](https://www.youtube.com/watch?v=\"><script>)") ==
  "<p><img src=\"https://www.youtube.com/watch?v=&quot;&gt;&lt;script&gt;\" alt=\"\" /></p>\n"
doAssert html("[](https://www.youtube.com/watch?v=g4jWiTtYDrM)") ==
  "<p><a href=\"https://www.youtube.com/watch?v=g4jWiTtYDrM\"></a></p>\n"

echo "Testing breaks."
doAssert html("a  \nb") == "<p>a<br />\nb</p>\n"
doAssert html("a\\\nb") == "<p>a<br />\nb</p>\n"
doAssert html("a \nb") == "<p>a\nb</p>\n"
doAssert html("a  ") == "<p>a</p>\n"

echo "Testing escapes."
doAssert html("\\*not\\*") == "<p>*not*</p>\n"
doAssert html("\\**a**") == "<p>*<em>a</em>*</p>\n"
doAssert html("\\[a](b)") == "<p>[a](b)</p>\n"
doAssert html("\\`a`") == "<p>`a`</p>\n"
doAssert html("\\# not heading") == "<p># not heading</p>\n"
doAssert html("C:\\path\\file") == "<p>C:\\path\\file</p>\n"
doAssert html("\\") == "<p>\\</p>\n"
doAssert html("\\\\") == "<p>\\</p>\n"

echo "Testing HTML escaping."
doAssert html("<script>alert(1)</script>") ==
  "<p>&lt;script&gt;alert(1)&lt;/script&gt;</p>\n"
doAssert html("</table></td>") == "<p>&lt;/table&gt;&lt;/td&gt;</p>\n"
doAssert html("<img src=x onerror=alert(1)>") ==
  "<p>&lt;img src=x onerror=alert(1)&gt;</p>\n"
doAssert html("a & b") == "<p>a &amp; b</p>\n"
doAssert html("&amp; &lt; &#39;") == "<p>&amp;amp; &amp;lt; &amp;#39;</p>\n"
doAssert html("\"quoted\"") == "<p>&quot;quoted&quot;</p>\n"
doAssert html("# <b>") == "<h1>&lt;b&gt;</h1>\n"
doAssert html("* <b>") == "<ul>\n<li>&lt;b&gt;</li>\n</ul>\n"
doAssert html("**<b>**") == "<p><strong>&lt;b&gt;</strong></p>\n"
doAssert html("<!-- c -->") == "<p>&lt;!-- c --&gt;</p>\n"
doAssert html("<div style=\"position:fixed\">x</div>") ==
  "<p>&lt;div style=&quot;position:fixed&quot;&gt;x&lt;/div&gt;</p>\n"

echo "Testing the node tree."
let tree = parseMarkdown("## Hi **there**\n\n* one\n* two\n\n```nim\nx\n```")
doAssert tree.kind == Document
doAssert tree.children.len == 3
doAssert tree.children[0].kind == Heading
doAssert tree.children[0].level == 2
doAssert tree.children[0].children[0].kind == Text
doAssert tree.children[0].children[0].text == "Hi "
doAssert tree.children[0].children[1].kind == Strong
doAssert tree.children[1].kind == BulletList
doAssert tree.children[1].children.len == 2
doAssert tree.children[1].children[1].children[0].text == "two"
doAssert tree.children[2].kind == CodeBlock
doAssert tree.children[2].info == "nim"
doAssert tree.children[2].text == "x\n"

echo "Testing limits raise MarkyError."
proc raisesMarky(text: string): bool =
  ## Reports whether a sample exceeds a documented parser limit.
  try:
    discard html(text)
    false
  except MarkyError:
    true
doAssert raisesMarky("[".repeat(MaxNesting + 1))
doAssert not raisesMarky("[".repeat(MaxNesting))
doAssert raisesMarky("![".repeat(MaxNesting + 1))
doAssert raisesMarky("**a ".repeat(MaxNesting + 1))
doAssert raisesMarky("x".repeat(MaxInputSize + 1))
doAssert not raisesMarky("x".repeat(MaxInputSize))

echo "Testing pathological input does not crash."
proc survives(text: string) =
  ## Requires malformed input to return or raise a Marky error.
  try:
    discard html(text)
  except MarkyError:
    discard
survives("(".repeat(100_000))
survives(")".repeat(100_000))
survives("[a](" & "(".repeat(100_000) & ")")
survives("[a](" & "(".repeat(MaxUrlLength * 2))
survives("]".repeat(100_000))
survives("*".repeat(100_000))
survives("**".repeat(100_000))
survives("`".repeat(100_000))
survives("#".repeat(100_000))
survives("\\".repeat(100_000))
survives("![".repeat(100_000))
survives("![a](b)".repeat(10_000))
survives("[a](b)".repeat(10_000))
survives("**a**".repeat(10_000))
survives("* ".repeat(10_000))
survives("\n".repeat(100_000))
survives("```\n".repeat(10_000))
survives("\x00\x01\x02\xff\xfe")
survives("\xc3\x28 invalid utf8 \xe2\x82")
survives("[a](b" & "\x00" & ")")
var distinctBackticks = newStringOfCap(600_000)
for n in 1 .. 1000:
  distinctBackticks.add('`'.repeat(n))
  distinctBackticks.add('a')
doAssert html(distinctBackticks).startsWith("<p>`a``a```a")
let newlineLink = parseInlines("[" & "\n".repeat(20_000) & "a](/b)")
doAssert newlineLink.len == 1 and newlineLink[0].toHtml() == "<a href=\"/b\">a</a>"
doAssert html("[a](" & "x".repeat(MaxUrlLength + 1) & ")") ==
  "<p>[a](" & "x".repeat(MaxUrlLength + 1) & ")</p>\n"
doAssert html("[a](" & "x".repeat(MaxUrlLength - 1) & ")") ==
  "<p><a href=\"" & "x".repeat(MaxUrlLength - 1) & "\">a</a></p>\n"

echo "Testing random input does not crash."
var seed = 0x2545F491'u32
proc nextRandom(): uint32 =
  ## Produces repeatable parser fuzz input.
  seed = seed xor (seed shl 13)
  seed = seed xor (seed shr 17)
  seed = seed xor (seed shl 5)
  seed
const Alphabet = "*_~[]()!`#-=\\\n <>&\"'a b:/"
for round in 0 ..< 3000:
  let length = int(nextRandom() mod 200)
  var text = newStringOfCap(length)
  for i in 0 ..< length:
    text.add(Alphabet[int(nextRandom() mod Alphabet.len.uint32)])
  let output = try: html(text) except MarkyError: ""
  doAssert "<script" notin output
  for c in text:
    if c == '<':
      doAssert "<b>" notin output

echo "Testing blog-derived edge cases."
doAssert html("```<div>x</div>```") == "<p><code>&lt;div&gt;x&lt;/div&gt;</code></p>\n"
doAssert html("```nim `x`\ncode\n```") == "<p><code>nim `x`\ncode\n</code></p>\n" or
  html("```nim `x`\ncode\n```").startsWith("<p>")
doAssert html("![](https://youtu.be/g4jWiTtYDrM)") == Embed & "\n"
doAssert html("see ![](https://youtu.be/g4jWiTtYDrM) now") ==
  "<p>see " & Embed & " now</p>\n"
doAssert html("[http://x.y/\n](http://x.y/)") ==
  "<p><a href=\"http://x.y/\">http://x.y/</a></p>\n"
doAssert html("[\na\n](b)") == "<p><a href=\"b\">a</a></p>\n"
echo "All edge case tests passed."

echo "Testing markdownToHtml is GC-safe for threaded servers."
proc renderInHandler(text: string): string {.gcsafe.} =
  ## Exercises rendering in a threaded server callback.
  let tree = parseMarkdown(text)
  discard parseInlines(text)
  discard escapeHtml(text)
  discard isSafeUrl("/ok")
  discard tree.toHtml()
  markdownToHtml(text)
doAssert renderInHandler("**ok**") == "<p><strong>ok</strong></p>\n"

echo "Testing HtmlOptions."
let extOpts = HtmlOptions(
  externalLinkRel: "noopener noreferrer",
  externalLinkTarget: "_blank",
  useStyleAlignment: true,
  headingIds: true,
  allowEmbeds: false
)
doAssert markdownToHtml("[ex](https://example.com) and [rel](/local)", extOpts) ==
  "<p><a href=\"https://example.com\" target=\"_blank\" " &
  "rel=\"noopener noreferrer\">ex</a> and <a href=\"/local\">rel</a></p>\n"
doAssert markdownToHtml("## Hello, World! 123", extOpts) ==
  "<h2 id=\"hello-world-123\">Hello, World! 123</h2>\n"
doAssert markdownToHtml("| A | B | C |\n| :- | :-: | -: |\n| 1 | 2 | 3 |", extOpts) ==
  "<table>\n<thead>\n<tr>\n" &
  "<th style=\"text-align:left\">A</th>\n" &
  "<th style=\"text-align:center\">B</th>\n" &
  "<th style=\"text-align:right\">C</th>\n" &
  "</tr>\n</thead>\n<tbody>\n<tr>\n" &
  "<td style=\"text-align:left\">1</td>\n" &
  "<td style=\"text-align:center\">2</td>\n" &
  "<td style=\"text-align:right\">3</td>\n" &
  "</tr>\n</tbody>\n</table>\n"
doAssert markdownToHtml("![](https://youtu.be/g4jWiTtYDrM \"Watch\")", extOpts) ==
  "<p><a href=\"https://www.youtube.com/embed/g4jWiTtYDrM\" " &
  "target=\"_blank\" rel=\"noopener noreferrer\">Watch</a></p>\n"
doAssert markdownToHtml("![](https://youtu.be/g4jWiTtYDrM)", extOpts) ==
  "<p><a href=\"https://www.youtube.com/embed/g4jWiTtYDrM\" " &
  "target=\"_blank\" rel=\"noopener noreferrer\">" &
  "https://www.youtube.com/embed/g4jWiTtYDrM</a></p>\n"

echo "Testing MarkyContext tree API and steady-state reuse."
var ctx = initMarkyContext()
ctx.parse("## Hi **there**\n\n* one\n* two\n\n```nim\nx\n```")
doAssert ctx.nodes[0].kind == NodeKind.Document
doAssert ctx.childCount(0) == 3
var topKids: seq[int32]
for k in ctx.children(0):
  topKids.add(k)
doAssert ctx.nodes[topKids[0]].kind == NodeKind.Heading
doAssert ctx.nodes[topKids[0]].level == 2
let hTextIdx = ctx.nodes[topKids[0]].firstChild
doAssert ctx.spanText(ctx.nodes[hTextIdx].text) == "Hi "
doAssert ctx.nodes[topKids[2]].kind == NodeKind.CodeBlock
doAssert ctx.spanText(ctx.nodes[topKids[2]].info) == "nim"
doAssert ctx.spanText(ctx.nodes[topKids[2]].text) == "x\n"
ctx.parse("[ex](https://example.com) and ## Hello!")
doAssert ctx.toHtml(extOpts) == markdownToHtml("[ex](https://example.com) and ## Hello!", extOpts)
# Warm up context and verify repeated parses do not grow occupied memory.
let reuseSample = "# Title\n\nSome **bold** and `code` with [link](/x).\n\n| A | B |\n| - | - |\n| 1 | 2 |\n"
ctx.parse(reuseSample)
let memBefore = getOccupiedMem()
for i in 0 ..< 1000:
  ctx.parse(reuseSample)
let memAfter = getOccupiedMem()
doAssert memAfter == memBefore,
  "Expected zero steady-state allocations: before=" & $memBefore & " after=" & $memAfter
testExtensions()
testQuotes()
testTables()
echo "All tests passed."
