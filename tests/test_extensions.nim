import
  std/strutils,
  marky

const StreamSamples = [
  "Setext H1\n=========\n\nSetext H2\n---------",
  "Before\n\n---\n\nBetween\n***\nAfter\n\n_ _ _",
  "- first\n- - -\n- second",
  "*italic*, _also italic_, __bold__, ***both***, ___both___, ~~gone~~.",
  "**bold with _italic_ inside**, *italic with **bold** inside*.",
  "[Link with title](https://example.com \"Example title\")",
  "![Alt text](https://example.com/image.png \"Image title\")",
  "[Reference][ref-one] and [another][ref-two].\n\n" &
    "[ref-one]: https://example.com/one\n" &
    "[ref-two]: https://example.com/two \"Second reference\"",
  "[Same][] and [same].\n\n[same]: /target 'Title'",
  "Autolink: <https://example.com> and https://example.com/path?query=1.",
  "Escaped: \\*not italic\\*, \\# not heading, " &
    "\\[not a link], 1\\. not a list.",
  "`*not italic*` and ``code with a ` backtick inside``.",
  "```markdown\n[ref]: /literal\n**literal**\n```"
]

var extCtx = initMarkyContext()

proc check(source, expected: string) =
  ## Compares rendered syntax and reports the original failing sample.
  let actual = markdownToHtml(source)
  doAssert actual == expected,
    source & "\nExpected: " & expected & "\nActual: " & actual
  extCtx.parse(source)
  let flatActual = extCtx.toHtml()
  doAssert flatActual == expected,
    "MarkyContext mismatch:\n" & source &
    "\nExpected: " & expected & "\nActual: " & flatActual

proc testExtensions*() =
  ## Checks chat Markdown syntax and every prefix received while streaming.
  echo "Testing Setext headings."
  check("Setext H1\n=========", "<h1>Setext H1</h1>\n")
  check("Setext H2\n---------", "<h2>Setext H2</h2>\n")
  check("Title *with emphasis*\n===",
    "<h1>Title <em>with emphasis</em></h1>\n")
  check("First line\nSecond line\n---",
    "<h2>First line\nSecond line</h2>\n")
  check("Title\n\n===", "<p>Title</p>\n<p>===</p>\n")
  check("Title\n== ==", "<p>Title\n== ==</p>\n")
  let heading = parseMarkdown("Title\n===").children[0]
  doAssert heading.kind == Heading and heading.level == 1

  echo "Testing thematic breaks and block precedence."
  for marker in ['-', '*', '_']:
    for indent in 0 .. 3:
      for separator in ["", " ", "\t", "  \t "]:
        let source = repeat(' ', indent) & $marker & separator &
          $marker & separator & $marker & " \t"
        check(source, "<hr />\n")
        let rule = parseMarkdown(source).children[0]
        doAssert rule.kind == ThematicBreak
        doAssert rule.children.len == 0
    check(repeat(marker, 100), "<hr />\n")
    check("    " & repeat(marker, 3),
      "<p>" & repeat(marker, 3) & "</p>\n")
    check("\\" & $marker & "\\" & $marker & "\\" & $marker,
      "<p>" & repeat(marker, 3) & "</p>\n")
  for source in ["--", "**", "__", "--*", "_--", "--- text"]:
    check(source, "<p>" & source & "</p>\n")
  check("_-_", "<p><em>-</em></p>\n")
  check("Before\n\n---\n\nAfter",
    "<p>Before</p>\n<hr />\n<p>After</p>\n")
  check("Before\n***\nAfter",
    "<p>Before</p>\n<hr />\n<p>After</p>\n")
  check("Before\n- - -\nAfter",
    "<p>Before</p>\n<hr />\n<p>After</p>\n")
  check("Title\n---\nAfter", "<h2>Title</h2>\n<p>After</p>\n")
  check("---\n***\n___", "<hr />\n<hr />\n<hr />\n")
  for rule in ["---", "***", "___", "- - -", "* * *"]:
    check("- first\n" & rule & "\n- second",
      "<ul>\n<li>first</li>\n</ul>\n<hr />\n" &
      "<ul>\n<li>second</li>\n</ul>\n")
  check("```markdown\n---\n***\n___\n```",
    "<pre><code class=\"language-markdown\">---\n***\n___\n</code></pre>\n")
  check("`---` and `***` and `___`",
    "<p><code>---</code> and <code>***</code> and <code>___</code></p>\n")

  echo "Testing emphasis, strong emphasis, and strikethrough."
  check("*asterisks* and _underscores_",
    "<p><em>asterisks</em> and <em>underscores</em></p>\n")
  check("**asterisks** and __underscores__",
    "<p><strong>asterisks</strong> and <strong>underscores</strong></p>\n")
  for delimiter in ["***", "___"]:
    check(delimiter & "both" & delimiter,
      "<p><em><strong>both</strong></em></p>\n")
  check("**bold with _italic_ inside**",
    "<p><strong>bold with <em>italic</em> inside</strong></p>\n")
  check("*italic with **bold** inside*",
    "<p><em>italic with <strong>bold</strong> inside</em></p>\n")
  check("file_name_here and file__name__here",
    "<p>file_name_here and file__name__here</p>\n")
  check("a*b*c", "<p>a<em>b</em>c</p>\n")
  check("Text * open* and _open _", "<p>Text * open* and _open _</p>\n")
  check("~~gone~~ and ~~**bold**~~",
    "<p><del>gone</del> and <del><strong>bold</strong></del></p>\n")
  check("~~unfinished", "<p>~~unfinished</p>\n")
  check("[a *b] c*", "<p>[a <em>b] c</em></p>\n")
  check("[*a [b] c*](/x)", "<p><a href=\"/x\"><em>a [b] c</em></a></p>\n")
  check("[[a *b] c*](/x)", "<p><a href=\"/x\">[a <em>b] c</em></a></p>\n")
  check("`*literal* _literal_ ~~literal~~`",
    "<p><code>*literal* _literal_ ~~literal~~</code></p>\n")
  doAssert parseInlines("*x*")[0].kind == Emphasis
  doAssert parseInlines("~~x~~")[0].kind == Strikethrough

  echo "Testing link and image titles."
  for title in ["\"Example title\"", "'Example title'", "(Example title)"]:
    check("[Link](https://example.com " & title & ")",
      "<p><a href=\"https://example.com\" title=\"Example title\">" &
      "Link</a></p>\n")
  check("![Alt](https://example.com/image.png \"Image title\")",
    "<p><img src=\"https://example.com/image.png\" alt=\"Alt\" " &
    "title=\"Image title\" /></p>\n")
  check("[Link](https://example.com 'A \"quote\" & <tag>')",
    "<p><a href=\"https://example.com\" " &
    "title=\"A &quot;quote&quot; &amp; &lt;tag&gt;\">Link</a></p>\n")
  check("[Link](https://example.com \"An \\\"escaped\\\" title\")",
    "<p><a href=\"https://example.com\" " &
    "title=\"An &quot;escaped&quot; title\">Link</a></p>\n")
  check("[Link](<https://example.com/path_(part)> \"Title\")",
    "<p><a href=\"https://example.com/path_(part)\" " &
    "title=\"Title\">Link</a></p>\n")
  check("[Link](https://example.com \"unfinished)",
    "<p>[Link](https://example.com &quot;unfinished)</p>\n")
  let link = parseInlines("[Link](/target \"Title\")")[0]
  doAssert link.kind == Link and link.url == "/target"
  doAssert link.title == "Title"

  echo "Testing reference links and definitions."
  check("[Reference][ref-one] and [another][ref-two].\n\n" &
    "[ref-one]: https://example.com/one\n" &
    "[ref-two]: https://example.com/two \"Second reference\"",
    "<p><a href=\"https://example.com/one\">Reference</a> and " &
    "<a href=\"https://example.com/two\" title=\"Second reference\">" &
    "another</a>.</p>\n")
  check("[Same][] and [same].\n\n[same]: /target 'Title'",
    "<p><a href=\"/target\" title=\"Title\">Same</a> and " &
    "<a href=\"/target\" title=\"Title\">same</a>.</p>\n")
  check("[label][ MIXED  case ]\n\n[mixed case]: /target",
    "<p><a href=\"/target\">label</a></p>\n")
  check("[**label**][key]\n\n[key]: /target",
    "<p><a href=\"/target\"><strong>label</strong></a></p>\n")
  check("[key]: /first\n[key]: /second\n\n[key]",
    "<p><a href=\"/first\">key</a></p>\n")
  check("[unused]: /target \"Unused\"", "")
  check("![Alt][picture]\n\n[picture]: /image.png \"Caption\"",
    "<p><img src=\"/image.png\" alt=\"Alt\" " &
    "title=\"Caption\" /></p>\n")
  check("[unresolved][missing]", "<p>[unresolved][missing]</p>\n")
  check("[key]\n\n```\n[key]: /literal\n```",
    "<p>[key]</p>\n<pre><code>[key]: /literal\n</code></pre>\n")
  check("[bad]\n\n[bad]: javascript:alert(1) \"Unsafe\"",
    "<p>bad</p>\n")

  echo "Testing angle and bare URL autolinks."
  check("<https://example.com>",
    "<p><a href=\"https://example.com\">https://example.com</a></p>\n")
  check("See https://example.com/path?query=1.",
    "<p>See <a href=\"https://example.com/path?query=1\">" &
    "https://example.com/path?query=1</a>.</p>\n")
  check("(https://example.com/path_(part))",
    "<p>(<a href=\"https://example.com/path_(part)\">" &
    "https://example.com/path_(part)</a>)</p>\n")
  check("[https://example.com](/target)",
    "<p><a href=\"/target\">https://example.com</a></p>\n")
  check("`https://example.com`",
    "<p><code>https://example.com</code></p>\n")
  check("\"https://example.com\" and 'https://example.com'",
    "<p>&quot;<a href=\"https://example.com\">https://example.com</a>&quot; " &
    "and '<a href=\"https://example.com\">https://example.com</a>'</p>\n")
  check("See https://example.com; next",
    "<p>See <a href=\"https://example.com\">https://example.com</a>; next</p>\n")
  check("Visit www.example.com",
    "<p>Visit <a href=\"https://www.example.com\">www.example.com</a></p>\n")

  echo "Testing exact autolink URL limits."
  let
    prefix = "https://example.com/"
    longest = prefix & repeat('x', MaxUrlLength - prefix.len)
    webPrefix = "www.example.com/"
    longestWeb = webPrefix & repeat('x', MaxUrlLength - 8 - webPrefix.len)
    longestEmail = repeat('x', MaxUrlLength - 7 - "@example.com".len) &
      "@example.com"
  for brackets in [false, true]:
    let source = if brackets: "<" & longest & ">" else: longest
    let nodes = parseInlines(source)
    doAssert nodes.len == 1 and nodes[0].kind == Link
    doAssert nodes[0].url.len == MaxUrlLength
    let overflow = if brackets: "<" & longest & "x>" else: longest & "x"
    check(overflow, "<p>" & escapeHtml(overflow) & "</p>\n")
  for source in [longestWeb, "<" & longestEmail & ">"]:
    let nodes = parseInlines(source)
    doAssert nodes.len == 1 and nodes[0].kind == Link
    doAssert nodes[0].url.len == MaxUrlLength
  for source in [longestWeb & "x", "<x" & longestEmail & ">"]:
    check(source, "<p>" & escapeHtml(source) & "</p>\n")

  echo "Testing escaped ASCII punctuation."
  check("\\*not italic\\*, \\# not heading, \\[not a link], 1\\. not a list.",
    "<p>*not italic*, # not heading, [not a link], 1. not a list.</p>\n")
  check("\\_literal\\_ and \\~\\~literal\\~\\~",
    "<p>_literal_ and ~~literal~~</p>\n")
  for punctuation in {'!' .. '/', ':' .. '@', '[' .. '`', '{' .. '~'}:
    let nodes = parseInlines("\\" & $punctuation)
    doAssert nodes.len == 1 and nodes[0].kind == Text
    doAssert nodes[0].text == $punctuation

  echo "Testing partial extension syntax while streaming."
  for source in StreamSamples:
    for length in 0 .. source.len:
      let
        prefix = source[0 ..< length]
        document = parseMarkdown(prefix)
        rendered = document.toHtml()
      doAssert document.kind == Document
      doAssert rendered.len <= prefix.len * 20 + 100
      doAssert rendered == markdownToHtml(prefix)
  for source in [
    "_".repeat(100_000), "~".repeat(100_000),
    "[a]: /url\n".repeat(10_000), "<https://".repeat(10_000)
  ]:
    try:
      discard markdownToHtml(source)
    except MarkyError:
      discard
  echo "All Markdown extension tests passed."
