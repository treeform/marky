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

- Blocks are decided line by line from the start of the line. A Setext
  underline converts the preceding paragraph to a heading. Reference
  definitions are collected before inline parsing so forward references
  can resolve. There is no lazy list continuation.
- Inline parsing uses a small stack of open delimiters. Unmatched
  delimiters remain readable text, including in incomplete streamed input.
- When input is ambiguous, it is text. Marky never guesses.
- Limits are explicit and raise `MarkyError`: input over 1 MiB, more than
  32 open delimiters at once, or inline or blockquote nesting deeper than
  32. Tables may contain at most 65,536 cells across the document after
  padding short rows. Everything else parses to something.

## Blocks

### Paragraph

Consecutive non-blank lines that start no other block. Leading
whitespace on each line is dropped. A newline inside a paragraph is a
soft break, which the HTML renderer emits as a newline.

### Heading

`#` to `######` at the start of a line, followed by a space or the end
of the line. Trailing `#` characters preceded by a space are stripped.
Heading content is inline content, so a heading may hold an image.
An underline containing only `=` characters makes the preceding paragraph
an H1 heading. An underline containing only `-` characters makes it H2.
A blank line separates the underline from the paragraph and prevents this
conversion.

### Blockquote

A `>` marker after up to three leading spaces opens a blockquote. One
optional space or tab after the marker is removed. Repeated markers form nested
quotes, and a marked blank line separates paragraphs inside the same
quote. Quotes contain ordinary blocks, including headings, bullet lists,
thematic breaks, and fenced code. Markers inside code remain literal.

An unmarked text line may continue an open quoted paragraph. A blank line
or another block boundary ends this lazy continuation. There is no lazy
continuation of quoted code, headings, list items, or tables. Reference definitions
inside and outside quotes share the document-wide reference table.

### Thematic break

Three or more matching `-`, `*`, or `_` markers form a horizontal rule.
Spaces and tabs may separate or follow the markers, and the line may have
up to three leading spaces. Mixed markers and other text do not form a
rule. Rules interrupt paragraphs and take precedence over bullet items.
A contiguous dash underline immediately after a paragraph remains a
Setext heading. Markers inside fenced code and code spans stay literal.

### Reference definition

`[label]: destination "optional title"` defines a link target without
adding a visible block. Definitions may precede or follow their links.
Labels ignore case and collapse whitespace, and the first definition of a
label wins. Definitions are recognized at block starts, not inside fenced
code or as interruptions of an existing paragraph. The destination is on
the same line as the label; the optional title may be on the next line.

### Bullet list

Lines starting with `* ` or `- ` after up to three spaces of indent.
Consecutive item lines form one list. Any other line ends the list.
Items hold inline content only and are always tight. There is no
nesting and no numbered list.

### Fenced code

A line of three or more backticks after up to three leading spaces, with no
further backticks on the line, opens a code block; the same count or more of
backticks alone on a line (also after up to three leading spaces) closes it.
Text between is verbatim. The rest of the opening line is the info string. An
unterminated fence runs to the end of the input. Indented code blocks are not
supported.

### Table

A single header row followed by a matching delimiter row opens a table.
Cells use pipes as separators, with optional leading and trailing pipes.
At least one of these two rows must have a structural pipe so ordinary
Setext headings stay headings. Delimiter cells contain one or more dashes
and optional leading or trailing colons for left, right, or center alignment.
The header and delimiter must have the same number of cells.

Spaces around cell contents are trimmed and inline markup is parsed.
Escape a literal pipe with a backslash, including inside a code span.
Body rows have the header's cell count: short rows get empty cells and
excess cells are ignored. Blank lines or another supported block end the
table. An ordinary line without pipes is still a row with one filled cell.
Until the delimiter row is recognizable, the input remains ordinary text.

## Inlines

### Emphasis and strong

`*emphasis*` and `_emphasis_` produce `Emphasis` nodes. `**strong**` and
`__strong__` produce `Strong` nodes. Triple delimiters combine both.
Delimiters can nest, with whitespace and punctuation determining whether
a run can open or close. Underscores inside words remain literal, so
`file_name_here` is text. Empty or unclosed runs remain text.

### Strikethrough

`~~deleted~~` produces a `Strikethrough` node. Its contents are inline
content, so strikethrough can contain emphasis, strong text, or links.

### Code span

A run of N backticks opens a span closed by the next run of exactly N
backticks. Content is verbatim except that newlines become spaces and a single
leading and trailing space are stripped when both are present and the span is
not all spaces. An unclosed run is text.

### Link

`[text](url "optional title")`. Text is inline content. Parentheses in a
bare URL must balance. Angle brackets may surround the URL. A title may
use double quotes, single quotes, or parentheses, and must be separated
from the URL by whitespace. URLs and titles recognize backslash escapes.
A URL longer than 2048 bytes is not a link. A link cannot contain another
link; the inner one wins and the outer brackets become text.

`[text][label]`, `[label][]`, and `[label]` resolve reference definitions.
Unresolved references remain text. Reference targets use the same URL
allow-list as inline links.

### Autolink

Angle-bracket URLs such as `<https://example.com>`, angle-bracket email
addresses, and bare HTTP(S) or `www.` URLs produce links. The renderer
applies the usual scheme allow-list. Bare URL scanning excludes trailing
sentence punctuation and unmatched closing parentheses. Code spans and
blocks remain verbatim.

### Image

`![alt](url "optional title")`. Alt is flattened to plain text. Images
also accept reference targets, as in `![alt][label]`.

### Embed

An image whose URL is a YouTube video (`watch?v=`, `youtu.be/` or
`embed/` with an 11 character id) becomes an `Embed` node. The HTML
renderer emits an iframe in a `video-container` div, and drops the
paragraph wrapper when the embed is alone in its paragraph.

### Hard break

Two or more trailing spaces before a newline, or a backslash before a
newline.

### Escape

A backslash before any ASCII punctuation makes that character literal.
This includes escaped periods in `1\.`, underscores, and tildes. Any other
backslash is a literal backslash. Code spans and blocks remain verbatim.

## Not supported

Rendered as text. Each one was either unused in the sample corpus, a
common accidental-markdown footgun, or meaningless in Silky.

- Raw HTML and HTML entities.
- Indented code.
- Numbered lists, nested lists, task lists, loose lists, lazy list
  continuation.
- Footnotes.

## Node tree

One discriminated `Node` object with a `{.pure.}` `kind` and a `children` list.

| Kind | Fields | Children |
|---|---|---|
| Document | | blocks |
| Blockquote | | blocks |
| Paragraph | | inlines |
| Heading | level | inlines |
| ThematicBreak | | |
| BulletList | | ListItem |
| ListItem | | inlines |
| CodeBlock | info, text | |
| Table | | TableRow |
| TableRow | | TableCell |
| TableCell | alignment, header | inlines |
| Text | text | |
| Strong | | inlines |
| Emphasis | | inlines |
| Strikethrough | | inlines |
| Code | text | |
| Link | url, title | inlines |
| Image | url, alt, title | |
| Embed | url, title | |
| SoftBreak | | |
| HardBreak | | |

## HTML renderer

`toHtml(node, options = defaultHtmlOptions())` escapes all text and URLs. A
`Link` or `Image` whose URL scheme is not `http`, `https`, `mailto` or relative
renders as its text or alt only. Emphasis renders as `em`, strong text as
`strong`, and strikethrough as `del`. Blockquotes wrap their child blocks in
`blockquote`. Tables use `table`, `thead`, `tbody`, `tr`, `th`, and `td`, with
optional `align` (or `style="text-align:..."` via `HtmlOptions`) attributes on
cells. A table without body rows has no `tbody`. Optional link, image, and
embed titles are escaped before being emitted as `title` attributes.
`HtmlOptions` also supports `externalLinkRel`, `externalLinkTarget`,
`headingIds`, and `allowEmbeds`. No raw HTML is accepted.
`markdownToHtml(text, options = defaultHtmlOptions())` does both steps and is
GC-safe for use inside threaded server handlers.
