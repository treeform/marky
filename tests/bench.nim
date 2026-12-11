import
  std/strutils,
  benchy,
  marky

const
  ShortChat =
    "Sure! Check `parseMarkdown` in **src/marky.nim** or see " &
    "[the spec](https://example.com/spec) for *details* and ~~old~~ notes."

  LlmResponse = """
# Optimizing Marky for Silky

Here is a summary of the **key changes** to make `parseMarkdown` fast for
*real-time* GPU rendering in [Runway](https://example.com/runway):

- Avoid per-node heap allocations by storing nodes in a flat `seq`.
- Reuse scratch buffers across frames so streaming does not thrash the allocator.
- Keep `isSafeUrl` and `escapeHtml` fast and **GC-safe**.

> **Note:** During streaming, tokens arrive 30-60 times per second.
> Reusing a parser context keeps frame times predictable.

## Example

```nim
import marky

let doc = parseMarkdown("# Hello **Silky**")
echo doc.children.len
```

## Summary Table

| Metric | Before | After | Notes |
| :--- | ---: | ---: | --- |
| Parse time | 120 us | 18 us | `Flat arena` |
| Heap allocs | 420 | 0 | **Reused context** |
| Peak memory | 64 KiB | 16 KiB | Steady state |

See also [the docs][docs] or https://github.com/treeform/marky for more info.

[docs]: https://treeform.github.io/marky "Marky API Reference"
""".repeat(3)

  SpecDoc = staticRead("../spec.md")

  HeavyInlines = (
    "This **strong _nested_ text** has `inline_code`, ~~deleted~~, " &
    "[a link](https://example.com/path_(1) \"Title\"), " &
    "![img](/tmp/out.png), and https://example.com/auto. "
  ).repeat(30)

  CodeHeavy = (
    "### Snippet\n\n" &
    "```nim\n" &
    "proc fib(n: int): int =\n" &
    "  if n <= 1: return n\n" &
    "  fib(n - 1) + fib(n - 2)\n" &
    "```\n\n" &
    "Call `fib(10)` or `` `fib` `` to run.\n\n"
  ).repeat(25)

proc makeLargeTable(): string =
  result = "| ID | Name | Status | Score | Notes |\n"
  result.add("| ---: | :--- | :---: | ---: | :--- |\n")
  for i in 0 ..< 200:
    result.add("| ")
    result.add($i)
    result.add(" | **Item ")
    result.add($i)
    result.add("** | `ok` | ")
    result.add($(i * 7))
    result.add(" | See [link](/item/")
    result.add($i)
    result.add(") |\n")

let LargeTable = makeLargeTable()

var StreamPrefixes: seq[string]
block:
  let sample = LlmResponse[0 ..< min(2048, LlmResponse.len)]
  var pos = 32
  while pos < sample.len:
    StreamPrefixes.add(sample[0 ..< pos])
    pos += 32
  StreamPrefixes.add(sample)

var sink = 0

echo "=== Marky Benchmarks (parseMarkdown) ==="

timeIt "1. short chat message (x100)":
  for i in 0 ..< 100:
    sink += parseMarkdown(ShortChat).children.len

timeIt "2. LLM response (~3 KiB)":
  sink += parseMarkdown(LlmResponse).children.len

timeIt "3. spec.md (~10 KiB)":
  sink += parseMarkdown(SpecDoc).children.len

timeIt "4. heavy inlines (~4 KiB)":
  sink += parseMarkdown(HeavyInlines).children.len

timeIt "5. large table (200x5)":
  sink += parseMarkdown(LargeTable).children.len

timeIt "6. code-heavy doc":
  sink += parseMarkdown(CodeHeavy).children.len

timeIt "7. streaming chat (64 chunks)":
  for prefix in StreamPrefixes:
    sink += parseMarkdown(prefix).children.len

timeIt "8. spec.md -> HTML":
  sink += markdownToHtml(SpecDoc).len

echo ""
echo "=== Marky Benchmarks (MarkyContext - reused arena) ==="

var ctx = initMarkyContext()
var htmlBuf = newStringOfCap(16_384)

timeIt "1. short chat message (x100) [ctx]":
  for i in 0 ..< 100:
    ctx.parse(ShortChat)
    sink += ctx.nodes.len

timeIt "2. LLM response (~3 KiB) [ctx]":
  ctx.parse(LlmResponse)
  sink += ctx.nodes.len

timeIt "3. spec.md (~10 KiB) [ctx]":
  ctx.parse(SpecDoc)
  sink += ctx.nodes.len

timeIt "4. heavy inlines (~4 KiB) [ctx]":
  ctx.parse(HeavyInlines)
  sink += ctx.nodes.len

timeIt "5. large table (200x5) [ctx]":
  ctx.parse(LargeTable)
  sink += ctx.nodes.len

timeIt "6. code-heavy doc [ctx]":
  ctx.parse(CodeHeavy)
  sink += ctx.nodes.len

timeIt "7. streaming chat (64 chunks) [ctx]":
  for prefix in StreamPrefixes:
    ctx.parse(prefix)
    sink += ctx.nodes.len

timeIt "8. spec.md -> HTML [ctx]":
  ctx.parse(SpecDoc)
  htmlBuf.setLen(0)
  ctx.renderFlatHtml(0, defaultHtmlOptions(), htmlBuf)
  sink += htmlBuf.len

doAssert sink > 0
