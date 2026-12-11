import
  std/strutils,
  marky

const QuoteSamples = [
  "> A simple blockquote.",
  "> First paragraph.\n>\n> Second paragraph.",
  "> Outer\n>\n>> Inner\n>>\n>>> Deep\n>\n> Final",
  "> **Note:**\n>\n> - First item\n> - Second item\n>\n" &
    "> ```python\n> print(\"quoted\")\n> ```",
  "> ## Heading\n>\n> ---\n>\n> Text with *emphasis*.",
  "> [Forward reference][ref]\n\n[ref]: https://example.com",
  "[Outside][ref]\n\n> [ref]: /target\n>\n> [Inside][ref]",
  "> A paragraph\ncontinued without a marker.\n\nOutside.",
  "> ```\n> > literal marker\n> ```\n\n\\> escaped marker"
]

var quoteCtx = initMarkyContext()

proc checkQuote(source, expected: string) =
  ## Compares quoted block rendering and reports its complete source.
  let actual = markdownToHtml(source)
  doAssert actual == expected,
    source & "\nExpected: " & expected & "\nActual: " & actual
  quoteCtx.parse(source)
  let flatActual = quoteCtx.toHtml()
  doAssert flatActual == expected,
    "MarkyContext mismatch:\n" & source &
    "\nExpected: " & expected & "\nActual: " & flatActual

proc testQuotes*() =
  ## Checks nested quote blocks, references, and partial streamed input.
  echo "Testing blockquote markers and paragraphs."
  for indent in 0 .. 3:
    for separator in ["", " ", "\t"]:
      checkQuote(repeat(' ', indent) & ">" & separator & "Text",
        "<blockquote>\n<p>Text</p>\n</blockquote>\n")
  checkQuote("    > Text", "<p>&gt; Text</p>\n")
  checkQuote("> First line\n> Second line",
    "<blockquote>\n<p>First line\nSecond line</p>\n</blockquote>\n")
  checkQuote("> First paragraph\n>\n> Second paragraph",
    "<blockquote>\n<p>First paragraph</p>\n" &
    "<p>Second paragraph</p>\n</blockquote>\n")
  checkQuote(">", "<blockquote>\n</blockquote>\n")
  checkQuote(">\n>\n>", "<blockquote>\n</blockquote>\n")
  checkQuote("> First\n\n> Second",
    "<blockquote>\n<p>First</p>\n</blockquote>\n" &
    "<blockquote>\n<p>Second</p>\n</blockquote>\n")
  checkQuote("Before\n> Quoted\n\nAfter",
    "<p>Before</p>\n<blockquote>\n<p>Quoted</p>\n" &
    "</blockquote>\n<p>After</p>\n")
  checkQuote("\\> Escaped", "<p>&gt; Escaped</p>\n")
  checkQuote("> \\> Escaped inside",
    "<blockquote>\n<p>&gt; Escaped inside</p>\n</blockquote>\n")

  echo "Testing blockquote children are real block nodes."
  let nested = parseMarkdown(
    "> Outer\n>\n>> Inner\n>>\n>>> Deep\n>\n> Final"
  )
  doAssert nested.children.len == 1
  let outer = nested.children[0]
  doAssert outer.kind == Blockquote and outer.children.len == 3
  doAssert outer.children[0].kind == Paragraph
  doAssert outer.children[0].children[0].text == "Outer"
  doAssert outer.children[1].kind == Blockquote
  let inner = outer.children[1]
  doAssert inner.children.len == 2
  doAssert inner.children[0].kind == Paragraph
  doAssert inner.children[0].children[0].text == "Inner"
  doAssert inner.children[1].kind == Blockquote
  doAssert inner.children[1].children[0].children[0].text == "Deep"
  doAssert outer.children[2].children[0].text == "Final"
  checkQuote(">>> Deep",
    "<blockquote>\n<blockquote>\n<blockquote>\n<p>Deep</p>\n" &
    "</blockquote>\n</blockquote>\n</blockquote>\n")
  checkQuote("> **Note:**\n>\n> - First\n> - Second\n>\n" &
    "> ```python\n> print(\"quoted\")\n> ```",
    "<blockquote>\n<p><strong>Note:</strong></p>\n" &
    "<ul>\n<li>First</li>\n<li>Second</li>\n</ul>\n" &
    "<pre><code class=\"language-python\">print(&quot;quoted&quot;)\n" &
    "</code></pre>\n</blockquote>\n")
  checkQuote("> ## Heading\n>\n> ---\n>\n> *Emphasis*",
    "<blockquote>\n<h2>Heading</h2>\n<hr />\n" &
    "<p><em>Emphasis</em></p>\n</blockquote>\n")
  checkQuote("> Title\n> ---",
    "<blockquote>\n<h2>Title</h2>\n</blockquote>\n")

  echo "Testing lazy paragraphs and quote boundaries."
  checkQuote("> First line\ncontinued without a marker",
    "<blockquote>\n<p>First line\ncontinued without a marker</p>\n" &
    "</blockquote>\n")
  checkQuote(">>> foo\nbar",
    "<blockquote>\n<blockquote>\n<blockquote>\n<p>foo\nbar</p>\n" &
    "</blockquote>\n</blockquote>\n</blockquote>\n")
  checkQuote(">>> foo\n> bar\n>>baz",
    "<blockquote>\n<blockquote>\n<blockquote>\n<p>foo\nbar\nbaz</p>\n" &
    "</blockquote>\n</blockquote>\n</blockquote>\n")
  checkQuote("> First\n>\nOutside",
    "<blockquote>\n<p>First</p>\n</blockquote>\n<p>Outside</p>\n")
  checkQuote("> First\n# Outside heading",
    "<blockquote>\n<p>First</p>\n</blockquote>\n<h1>Outside heading</h1>\n")
  checkQuote("> # Heading\nOutside paragraph",
    "<blockquote>\n<h1>Heading</h1>\n</blockquote>\n" &
    "<p>Outside paragraph</p>\n")
  checkQuote("> ```\n> quoted code\n> ```\nOutside",
    "<blockquote>\n<pre><code>quoted code\n</code></pre>\n" &
    "</blockquote>\n<p>Outside</p>\n")

  echo "Testing quote markers inside code remain literal."
  checkQuote("```\n> literal\n>> also literal\n```",
    "<pre><code>&gt; literal\n&gt;&gt; also literal\n</code></pre>\n")
  checkQuote("> ```\n> > literal\n> >> also literal\n> ```",
    "<blockquote>\n<pre><code>&gt; literal\n&gt;&gt; also literal\n" &
    "</code></pre>\n</blockquote>\n")
  checkQuote(">> ```\n>> > literal\n>> ```",
    "<blockquote>\n<blockquote>\n<pre><code>&gt; literal\n" &
    "</code></pre>\n</blockquote>\n</blockquote>\n")
  checkQuote("> > ```\n> > >>> literal\n> > ```",
    "<blockquote>\n<blockquote>\n<pre><code>&gt;&gt;&gt; literal\n" &
    "</code></pre>\n</blockquote>\n</blockquote>\n")
  checkQuote(">> ```\n>> nested code\n> Outer paragraph",
    "<blockquote>\n<blockquote>\n<pre><code>nested code\n" &
    "</code></pre>\n</blockquote>\n<p>Outer paragraph</p>\n" &
    "</blockquote>\n")
  checkQuote("> ```\nUnquoted paragraph",
    "<blockquote>\n<pre><code></code></pre>\n</blockquote>\n" &
    "<p>Unquoted paragraph</p>\n")
  checkQuote("> ```\n> " & repeat('>', MaxNesting + 1) & "\n> ```",
    "<blockquote>\n<pre><code>" & repeat("&gt;", MaxNesting + 1) &
    "\n</code></pre>\n</blockquote>\n")
  checkQuote("`> literal`", "<p><code>&gt; literal</code></p>\n")

  echo "Testing document-wide references cross quote boundaries."
  checkQuote("> [Inside][ref]\n\n[ref]: /target",
    "<blockquote>\n<p><a href=\"/target\">Inside</a></p>\n" &
    "</blockquote>\n")
  checkQuote("[Outside][ref]\n\n> [ref]: /target\n>\n> [Inside][ref]",
    "<p><a href=\"/target\">Outside</a></p>\n<blockquote>\n" &
    "<p><a href=\"/target\">Inside</a></p>\n</blockquote>\n")
  checkQuote("[Outside][ref]\n\n>> [ref]: /target\n>>\n>> [Deep][ref]",
    "<p><a href=\"/target\">Outside</a></p>\n" &
    "<blockquote>\n<blockquote>\n" &
    "<p><a href=\"/target\">Deep</a></p>\n" &
    "</blockquote>\n</blockquote>\n")
  checkQuote("> [ref]: /first\n>\n> [Inside][ref]\n\n" &
    "[ref]: /second\n\n[Outside][ref]",
    "<blockquote>\n<p><a href=\"/first\">Inside</a></p>\n" &
    "</blockquote>\n<p><a href=\"/first\">Outside</a></p>\n")
  checkQuote("> ```\n> [ref]: /literal\n> ```\n\n[ref]",
    "<blockquote>\n<pre><code>[ref]: /literal\n</code></pre>\n" &
    "</blockquote>\n<p>[ref]</p>\n")

  echo "Testing bounded quote nesting."
  var deepest = parseMarkdown(repeat('>', MaxNesting) & " leaf")
  for depth in 0 ..< MaxNesting:
    doAssert deepest.children.len == 1
    deepest = deepest.children[0]
    doAssert deepest.kind == Blockquote
  doAssert deepest.children[0].kind == Paragraph
  for source in [repeat('>', MaxNesting + 1) & " leaf",
    repeat('>', 100_000)]:
      var rejected = false
      try:
        discard parseMarkdown(source)
      except MarkyError:
        rejected = true
      doAssert rejected, "Quote nesting must be bounded by MarkyError."

  echo "Testing partial quotes while streaming."
  for source in QuoteSamples:
    for length in 0 .. source.len:
      let
        prefix = source[0 ..< length]
        document = parseMarkdown(prefix)
        rendered = document.toHtml()
      doAssert document.kind == Document
      doAssert rendered == markdownToHtml(prefix)
      doAssert rendered.len <= prefix.len * 25 + 100
  echo "All blockquote tests passed."
