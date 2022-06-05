import marky {.all.}, jsony

type
  Spec = ref object
    markdown: string
    html: string
    example: int
    start_line: int
    end_line: int
    section: string


var passed = 0

let spesification = readFile("tests/spec.json").fromJson(seq[Spec])

for spec in spesification:
  
  if parse(spec.markdown).toHtml == spec.html:
    echo "[PASS] ", spec.section, " ", spec.example
    echo spec.markdown.toJson()
    echo spec.html.toJson()
    echo ""
    inc passed

  else:

    echo "[FAIL] ", spec.section, " ", spec.example
    echo spec.markdown.toJson()
    
    echo "got:"
    echo parse(spec.markdown).toHtml.toJson()

    echo "need:"
    echo spec.html.toJson()

    echo ""

    for t in parseTokens(spec.markdown):
      echo t.kind, ":", t.text.toJson()
    echo "--"
    echo parse(spec.markdown).toXml


    quit()


echo "---"
echo passed, "/", spesification.len
