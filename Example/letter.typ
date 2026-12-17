// A minimal cover letter: the CV's header, then the fields under "letter" in the project file,
// each plain or one per language. An empty field is left out.
//   typst compile --input project=/example.cv.json --input lang=de letter.typ out.pdf

#import "common.typ": *
#show: page-with-header

#let letter(key) = t(project.at("letter", default: (:)).at(key, default: "")).trim()

#v(2em)
#grid(columns: (1fr, auto), align: bottom,
  letter("recipient").split("\n").join(linebreak()),
  if letter("date") != "" { letter("date") } else { datetime.today().display() })
#v(2em)
#for key in ("subject", "opening", "body", "closing") {
  let text = letter(key)
  if text != "" { block(if key == "subject" { strong(markup(text)) } else { markup(text) }) }
}
#v(1em)
#profile("name")
#if letter("enclosures") != "" { par(text(fill: luma(100), letter("enclosures"))) }
