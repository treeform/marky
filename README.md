# Marky

A markdown parser and renderer for the small subset of markdown everyone
actually uses. Marky parses text into an abstract node tree first, then
renders the tree. HTML is the first renderer; a GPU text renderer for Silky
comes later and consumes the same tree.

Marky is not CommonMark and does not try to be. See `spec.md` for exactly
what is supported and why.

```nim
import marky

let tree = parseMarkdown("# Hello\n\nSome *text*.")
echo tree.toHtml()
```
