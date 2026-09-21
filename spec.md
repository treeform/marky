# Marky spec (v0 draft)

Marky is a markdown parser and renderer for the small subset of markdown
that people actually type: READMEs, forum posts, chat messages, notes. It
is deliberately not CommonMark. CommonMark is a 30,000 word spec whose
edge cases exist to make every weird input mean *something*. Marky takes
the other road: a short list of constructs, each with one obvious rule,
and anything else is plain text.

Two things drive the design:

- **Tree first, render second.** Parsing produces a node tree. Renderers
  walk the tree. The HTML renderer is the first one; a Silky renderer that
  lays out and draws the same tree with GPU text comes later. Nothing in
  the tree may be HTML-shaped.
- **Safe by construction.** There is no raw HTML in the grammar. `<`, `>`
  and `&` are ordinary characters and the HTML renderer escapes them. The
  parser cannot produce a script tag because there is no node for one.
  Link and image URLs are restricted to a scheme allow-list.

## Guiding rules

- A construct is in if most markdown users would type it without looking
  it up. If people have to check a cheat sheet, it is out.
- One spelling per construct. `*emphasis*` is in, `_emphasis_` is out.
  Fewer spellings means fewer ambiguities and a smaller renderer.
- Blocks are decided line by line by looking at the start of the line.
  No lazy continuation, no lookahead beyond the current line except for
  fenced code and tables.
- Inline parsing is a single left to right pass with a small delimiter
  stack. No "flanking" rules, no unicode punctuation classes.
- When input is ambiguous, it is text. Marky never guesses.

## Blocks

### Paragraph

Consecutive non-blank lines that start no other block. Blank lines end
a paragraph. A newline inside a paragraph is a soft break. The HTML
renderer emits a newline for it; the Silky renderer treats it as a space.

### Heading

`#` to `######` at the start of a line, followed by at least one space,
then the heading text. Trailing `#` characters are stripped. Setext
headings (underlines of `===` or `---`) are not supported.

```
# Title
## Section
```

### Bullet list

Lines starting with `- ` are bullet items. `* ` and `+ ` are not list
markers. Nesting is by indenting two spaces per level. A list item
continues onto following lines that are indented to the item's content
column. A blank line between items does not make the list "loose";
Marky has no loose/tight distinction, items are always tight.

```
- one
- two
  - nested
  continued text of nested
- three
```

### Numbered list

Lines starting with a number, a period and a space. The number of the
first item is kept as the start number; the numbers of later items are
ignored. `1)` is not a list marker.

```
1. first
2. second
```

### Task list

A bullet item whose content starts with `[ ] ` or `[x] ` is a task item
with a checked flag. This is the GitHub form and people use it a lot in
notes.

```
- [ ] todo
- [x] done
```

### Blockquote

Lines starting with `> `. The content after the marker is parsed as
blocks again, so quotes can hold lists, code and nested quotes.

```
> quoted
> more of it
```

### Fenced code

A line of three or more backticks opens a code block, the same count of
backticks on its own line closes it. Text between is verbatim, no inline
parsing. The rest of the opening line is the info string (usually the
language). Indented code blocks (four leading spaces) are not supported;
they are the single most common accidental markdown.

````
```nim
echo "hi"
```
````

### Thematic break

A line that is exactly `---` (with optional surrounding spaces) is a
horizontal rule. `***` and `___` are not.

### Table

GitHub pipe tables. A header row, a delimiter row of dashes with optional
colons for alignment, then body rows. Leading and trailing pipes are
optional. Cells hold inline content. Rows with fewer cells are padded,
rows with more cells are truncated to the header width.

```
| Name | Value |
|------|------:|
| a    |     1 |
```

## Inlines

### Emphasis

`**strong**` and `*emphasis*`. They nest: `***both***`. Underscores are
plain text so `snake_case_names` never italicize. An opening `*` must be
followed by a non-space character and a closing `*` must be preceded by
one; otherwise the `*` is text.

### Strikethrough

`~~gone~~`.

### Code span

Text between single backticks is verbatim. Two backticks open and close a
span that may contain a single backtick. No inline parsing inside.

### Link

`[text](url)`. Text is inline content. URL runs to the closing paren and
may not contain spaces or a title. Bare URLs beginning with `http://` or
`https://` become links too.

### Image

`![alt](url)`. Alt is plain text, not inline content.

### Hard break

Two or more spaces at the end of a line, or a backslash at the end of a
line, produce a hard break.

### Escape

A backslash before any of `\ * ~ [ ] ( ) # > - | !` and the backtick
makes that character literal. A backslash before anything else is a
literal backslash.

## Not supported

These are excluded on purpose. Each one is either rare, a common footgun,
or renders to something with no meaning in Silky.

- Raw HTML, inline or block. Rendered as text.
- HTML entities. `&amp;` is the six characters `&amp;`.
- Setext headings.
- Indented code blocks.
- `*` and `+` bullet markers, `1)` ordered markers.
- `_emphasis_` and `__strong__`.
- Reference links `[text][ref]` and `[ref]: url` definitions.
- Link titles `[t](url "title")` and angle bracket URLs `<url>`.
- Footnotes, definition lists, math, front matter.
- Loose lists (paragraph wrapped items).
- Lazy continuation lines in lists and quotes.
- Line breaks inside a table cell.
- Nested tables, tables without a header.

## Node tree

One `Node` object with a `kind` and child list. Container kinds hold
children, leaf kinds hold text.

| Kind | Fields | Children |
|---|---|---|
| Document | | blocks |
| Paragraph | | inlines |
| Heading | level | inlines |
| BulletList | | ListItem |
| NumberedList | start | ListItem |
| ListItem | task, checked | blocks |
| Blockquote | | blocks |
| CodeBlock | info, text | |
| ThematicBreak | | |
| Table | alignments | TableRow |
| TableRow | header | TableCell |
| TableCell | | inlines |
| Text | text | |
| Strong | | inlines |
| Emphasis | | inlines |
| Strikethrough | | inlines |
| Code | text | |
| Link | url | inlines |
| Image | url, alt | |
| SoftBreak | | |
| HardBreak | | |

Kind names are plain words, never prefixed. Every node also records the
byte range of its source so editors and the Silky renderer can map back
to the input.

## Renderers

### HTML

`toHtml(node)` walks the tree and writes tags. All text is escaped. A
`Link` or `Image` whose URL scheme is not `http`, `https`, `mailto` or a
relative path renders as its text with no link. Output has no attributes
other than `href`, `src`, `alt`, `class` for code language and `align`
for table cells, so the output is safe to embed without a sanitizer.

### Silky (later)

The Silky renderer consumes the same tree and does layout in its own
coordinate space. This is why the tree carries no HTML concepts: no
attributes, no entities, no inline HTML nodes.

## Open decisions

1. **Soft break behavior.** Newline inside a paragraph as a space
   (CommonMark, GitHub READMEs) or as a line break (GitHub comments,
   Discord, most chat apps)? Forum posts lean towards line break.
2. **Tables.** Keep them? They are common in READMEs but rare in posts,
   and they are the one construct the Silky renderer has to do real
   layout work for.
3. **Task lists.** Keep, or leave `[ ]` as literal text?
4. **Bare URL autolinks.** Keep, or require `[text](url)`? Autolinks are
   very common in posts and almost never in READMEs.
5. **Images.** Keep? For a forum the answer is probably yes with a
   size cap done by the renderer, for Silky it needs an image loader.
6. **Numbered list start.** Honor `3.` as a start of 3, or always start
   at 1?
7. **Headings in posts.** Allow all six levels, or cap at three so posts
   cannot render giant text?
