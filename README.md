<img src="docs/markyBanner.png" alt="Marky - Markdown into a node tree.">

# Marky - A Markdown parser and HTML renderer for Nim.

`nimby install marky`

![Github Actions](https://github.com/treeform/marky/workflows/Github%20Actions/badge.svg)
![GitHub release (latest by date)](https://img.shields.io/github/v/release/treeform/marky)
![GitHub Repo stars](https://img.shields.io/github/stars/treeform/marky)
![GitHub](https://img.shields.io/github/license/treeform/marky)
![GitHub issues](https://img.shields.io/github/issues/treeform/marky)

[API reference](https://treeform.github.io/marky)

## About

Marky parses a documented subset of Markdown into a node tree. Use the tree
in your own renderer, or convert it to HTML with `toHtml` or `markdownToHtml`.
It has no dependencies outside Nim's standard library and requires Nim 2.2.4
or newer.

> **AI disclaimer: AI tools have been used to develop this library and its documentation.**

### Documentation

[The specification](spec.md) describes the supported syntax, node kinds,
limits, and HTML output. Marky supports headings, blockquotes, tables,
bullet lists, code, emphasis, strikethrough, links, images, and references.
Incomplete constructs remain readable text. Raw HTML is escaped.

Marky implements its own Markdown subset and does not claim CommonMark
conformance.

```nim
import marky

let tree = parseMarkdown("# Hello\n\nSome *text*.")
echo tree.toHtml()
```

For direct conversion:

```nim
import marky

echo markdownToHtml("**Hello**, Marky!")
```

### Development

Run the parser, extension, blockquote, and table tests with:

```sh
nim check tests/tests.nim
nim r tests/tests.nim
```

Build the API documentation with:

```sh
nim doc --index:on --project --out:.gh-pages src/marky.nim
```
