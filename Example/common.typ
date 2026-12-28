// What the CV and the cover letter share: the project file, the language and the header.

#let project = json(sys.inputs.at("project", default: "/example.cv.json"))
#let lang = sys.inputs.at("lang", default: project.languages.first())
#let options = project.template.options
#let accent = rgb(options.at("accent", default: "#000000"))

/// The text of this language, given a function that returns a language's text. "=" stands for the
/// first other language's text; an empty text stays empty.
#let same(get) = {
  let text = get(lang)
  if text.trim() != "=" { return text }
  project.languages.filter(l => l != lang).map(get).find(s => s.trim() not in ("", "=")) + ""
}
/// Plain values or one per language.
#let t(v) = if type(v) == dictionary { same(l => v.at(l, default: "")) } else { v }
/// Translated fields have a column per language, others a single column.
#let field(row, key) = same(l => row.at(key + "_" + l, default: row.at(key, default: ""))).trim()
#let shown(row) = lower(row.at("show", default: "true")) not in ("false", "0", "no")
#let rows(path) = csv("/" + path, row-type: dictionary).filter(shown)
#let markup(s) = eval(s, mode: "markup")

/// A profile value in this language; "" if it is in `profile-hidden` (toggled off in Tailor).
#let profile(key) = if key in project.at("profile-hidden", default: ()) { "" } else {
  t(project.profile.at(key, default: ""))
}

/// Page, text and the header with name, position and e-mail. Use as `#show: page-with-header`.
#let page-with-header(body) = {
  set page(paper: "a4", margin: 2cm, footer: if options.at("footer", default: true) {
    context align(right, text(8pt, counter(page).display()))
  })
  set text(10pt, lang: lang)
  text(22pt, weight: "bold", profile("name"))
  linebreak()
  let (position, email) = (profile("position"), profile("email"))
  if position != "" { text(fill: accent, position) }
  if position != "" and email != "" [ · ]
  email
  body
}
