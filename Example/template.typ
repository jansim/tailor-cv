// A minimal template for Tailor, to show what a template reads. The CV template this follows is
// at https://github.com/jansim/cv.
//   typst compile --input project=/example.cv.json --input lang=de template.typ out.pdf

#let project = json(sys.inputs.at("project", default: "/example.cv.json"))
#let lang = sys.inputs.at("lang", default: project.languages.first())
#let options = project.template.options
#let accent = rgb(options.at("accent", default: "#000000"))

/// Plain values or one per language.
#let t(v) = if type(v) == dictionary { v.at(lang, default: "") } else { v }
/// Translated fields have a column per language, others a single column.
#let field(row, key) = row.at(key + "_" + lang, default: row.at(key, default: "")).trim()
#let shown(row) = lower(row.at("show", default: "true")) not in ("false", "0", "no")
#let rows(path) = csv("/" + path, row-type: dictionary).filter(shown)
#let markup(s) = eval(s, mode: "markup")

#set page(paper: "a4", margin: 2cm, footer: if options.at("footer", default: true) {
  context align(right, text(8pt, counter(page).display()))
})
#set text(10pt, lang: lang)

#let p = project.profile
#text(22pt, weight: "bold", p.name) \
#text(fill: accent, t(p.position)) · #p.email

#for section in project.sections.filter(s => s.at("enabled", default: true) and s.at("show", default: true)) {
  heading(text(fill: accent, t(section.title)))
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
