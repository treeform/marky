# Marky spec

Marky is a markdown parser and renderer for the small subset of markdown
that people actually type. It is deliberately not CommonMark. CommonMark
is a 30,000 word spec whose edge cases exist to make every weird input
mean *something*. Marky takes the other road: a short list of constructs,
each with one obvious rule, and anything else is plain text.

The subset was chosen by counting what 78 real blog posts use. Anything
those posts never used is out until a real need shows up.

Two things drive the design:

- **Tree first, render second.** Parsing produces a node tree. Renderers
  walk the tree. The HTML renderer is the first one; a Silky renderer that
  lays out and draws the same tree with GPU text comes later. Nothing in
  the tree is HTML-shaped.
- **Safe by construction.** There is no raw HTML in the grammar. `<`, `>`,
  `&` and `"` are ordinary characters and the HTML renderer escapes them.
  The parser cannot produce a script tag because there is no node for
  one. Link and image URLs are restricted to a scheme allow-list.

## Guiding rules

- Blocks are decided line by line from the start of the line. No lazy
  continuation, no lookahead beyond the current line except inside a
  fence.
- Inline parsing is one left to right pass over a small stack of open
  delimiters. There is no recursion anywhere in the parser.
- When input is ambiguous, it is text. Marky never guesses.
- Limits are explicit and raise `MarkyError`: input over 1 MiB, or more
  than 32 open delimiters at once. Everything else parses to something.

## Blocks

### Paragraph

Consecutive non-blank lines that start no other block. Leading
whitespace on each line is dropped. A newline inside a paragraph is a
soft break, which the HTML renderer emits as a newline.

### Heading

`#` to `######` at the start of a line, followed by a space or the end
of the line. Trailing `#` characters preceded by a space are stripped.
Heading content is inline content, so a heading may hold an image.
Setext headings are not supported.

### Bullet list

Lines starting with `* ` or `- ` after up to three spaces of indent.
Consecutive item lines form one list. Any other line ends the list.
Items hold inline content only and are always tight. There is no
nesting and no numbered list.

### Fenced code

A line of three or more backticks with no further backticks on the line
opens a code block; the same count or more of backticks alone on a line
closes it. Text between is verbatim. The rest of the opening line is the
info string. An unterminated fence runs to the end of the input.
Indented code blocks are not supported.

## Inlines

### Strong

`**strong**`. The opener must be followed by a non-space and the closer
preceded by one, so `2 ** 3 ** 4` is text. `****` is text. There is no
single-star emphasis, so `*word*` is text and underscores mean nothing.

### Code span

A run of N backticks opens a span closed by the next run of exactly N
backticks. Content is verbatim. An unclosed run is text.

### Link

`[text](url)`. Text is inline content. The URL runs to the matching
`)`, parentheses inside it must balance, and it may not contain
whitespace or control characters. A URL longer than 2048 bytes is not a
link. A link cannot contain another link; the inner one wins and the
outer brackets become text.

### Image

`![alt](url)`. Alt is flattened to plain text.

### Embed

An image whose URL is a YouTube video (`watch?v=`, `youtu.be/` or
`embed/` with an 11 character id) becomes an `Embed` node. The HTML
renderer emits an iframe in a `video-container` div, and drops the
paragraph wrapper when the embed is alone in its paragraph.

### Hard break

Two or more trailing spaces before a newline, or a backslash before a
newline.

### Escape

A backslash before any of `` \ ` * _ [ ] ( ) ! # - < > `` makes that
character literal. Any other backslash is a literal backslash.

## Not supported

Rendered as text. Each one was either unused in the sample corpus, a
common accidental-markdown footgun, or meaningless in Silky.

- Raw HTML and HTML entities.
- `*emphasis*`, `_emphasis_`, `__strong__`, `~~strike~~`.
- Setext headings, indented code, thematic breaks.
- Numbered lists, nested lists, task lists, loose lists, lazy
  continuation.
- Blockquotes, tables, footnotes, reference links, link titles,
  autolinks.

## Node tree

One `Node` object with a `kind` and a `children` list.

| Kind | Fields | Children |
|---|---|---|
| Document | | blocks |
| Paragraph | | inlines |
| Heading | level | inlines |
| BulletList | | ListItem |
| ListItem | | inlines |
| CodeBlock | info, text | |
| Text | text | |
| Strong | | inlines |
| Code | text | |
| Link | url | inlines |
| Image | url, alt | |
| Embed | url | |
| SoftBreak | | |
| HardBreak | | |

## HTML renderer

`toHtml(node)` escapes all text and URLs. A `Link` or `Image` whose URL
scheme is not `http`, `https`, `mailto` or relative renders as its text
or alt only. The only attributes emitted are `href`, `src`, `alt`, and
`class` on code blocks and embeds, so the output needs no sanitizer.
`markdownToHtml(text)` does both steps and is GC-safe for use inside
threaded server handlers.
