// A minimal template for Tailor, to show what a template reads. The CV template this follows is
// at https://github.com/jansim/cv.
//   typst compile --input project=/example.cv.json --input lang=de template.typ out.pdf

#import "common.typ": *
#show: page-with-header

#for section in project.sections.filter(s => s.at("enabled", default: true) and s.at("show", default: true)) {
  heading(text(fill: accent, t(section.title)))
  let intro = t(section.at("intro", default: ""))
  if intro != "" { par(markup(intro)) }
  if section.layout == "entries" {
    let highlights = if "highlights" in section { rows(section.highlights) } else { () }
    for row in rows(section.source) {
      let end = field(row, "end")
      [*#field(row, "org")* #h(1fr) #field(row, "start") – #if end == "" [...] else [#end] \ ]
      let (title, location) = (field(row, "title"), field(row, "location"))
      [#if title != "" { emph(title) }#if title != "" and location != "" [, ]#location]
      list(..highlights.filter(h => h.entry == row.id and field(h, "text") != "").map(h => markup(field(h, "text"))))
    }
  } else if section.layout == "pairs" {
    grid(columns: 2, gutter: 6pt, ..rows(section.source).map(r => (strong(field(r, "label")), markup(field(r, "value")))).flatten())
  } else if section.layout == "text" {
    for row in rows(section.source) { par(markup(field(row, "text"))) }
  }
}
