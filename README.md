<p align="center"><img src="Resources/AppIcon.png" width="160" alt="Tailor icon"></p>

# Tailor

A small native macOS app for tailoring a CV, and writing its cover letter, for each application, in
several languages at once.

Your CV lives as plain files in a git repository: a [Typst](https://typst.app) template, a project
file (`name.cv.json`) and one CSV file per section. Tailor opens the project file and lets you:

- **Toggle**: tick the sections, entries and single bullet points
  this application needs, and in a bibliography whole groups (journal articles, conference papers,
  preprints, …) or single papers; header fields (such as the quote) are ticked next to their text
  under **Header & contact**. The choice applies to every language. Whole sections can also be ticked in
  Edit mode. The sidebar keeps hidden sections, but leaves out hidden entries; the search field still
  finds them.
- **Edit**: every entry as a form in one long list, with all languages side by side; missing
  translations are marked, and can be filled in by Apple Intelligence's on-device model (see
  [Translation](#translation)) or, where the text is the same, such as a name, by ticking **Same as
  English** next to the empty field: it then follows the English text. **+** next to a section adds an entry (⌘N in the selected entry's
  section): on top when the section lists the newest first, otherwise at the end.
  A section can have an intro, a paragraph under its heading: **+ Add intro** below the heading.
- **Find**: the search field above the sidebar (⌥⌘F) lists only the entries with all the words you
  type, in any language and in their bullet points, or every entry of a section whose heading has
  them; pick one to go to it. With the cover letter, it finds earlier versions of the letter.
- **Cover letter**: write the letter for this application next to the CV (⌘3 or the toolbar switch).
  It has the CV's header, template options and languages, so changing your phone number or the
  accent colour changes both. Its sidebar keeps the template and the header, and lists the
  earlier versions of the letter: every commit that changed it, to read and copy text from.
- **Preview**: every language is rendered with Typst after each change and shown side by side,
  scrolling together, or one language alone. Pinch on the trackpad to zoom in and out, and double-tap
  with two fingers to zoom in on a spot or back to whole pages, or use the zoom buttons above
  the pages. Click a part of a page to find it on the left. ⌘R reads the files again and renders the
  preview anew. The latest
  PDFs are also files in the project's `cache/` folder (see [Projects](#projects)); the folder button
  below the preview shows them in the Finder.
- **Export**: the PDFs of the CV and the cover letter in the languages you choose, with their own
  file names, into a folder,
  optionally rebuilt whenever the CV changes. Missing translations are listed before you send it.
- **History**: every version is a git commit. See what changed in each, field by field, and restore
  an older one (as a new version, so nothing is lost). Commits are pushed to the remote if you like.
- **Undo and redo** (⌘Z, ⇧⌘Z) every change to the CV, in any window: ticking, editing, moving and
  removing entries, template options and sections. Typing in one field is undone in one step.
- **Template options** (such as the accent colour) and **sections** (order, headings, translated
  fields) are edited in the app and saved to the project file, which you can also edit by hand.

Tailor needs Typst and git, which it doesn't bundle. git comes with macOS; install Typst with
Homebrew (`brew install typst`). The app tells you if it can't find either. The CV template it was made
for is [jansim/cv](https://github.com/jansim/cv), a Typst port of Awesome CV in English and German.

## Install

Tailor needs macOS 14 or later, Typst and git. Releases are universal: they run on Apple silicon and
Intel Macs.

### With Homebrew

```sh
brew install --cask jansim/tools/tailor-cv
```

This puts the latest release of Tailor in Applications and the command-line tool `tailor` on your
`PATH`. It doesn't install Typst: run `brew install typst` too if you don't have it. Use the full name
`jansim/tools/tailor-cv` the first time: installing a cask by its full name is how you tell Homebrew to
trust it. Homebrew 6 and later won't load casks from other taps until you trust them. The cask always
points at the newest release, so a plain `brew upgrade` does not notice new ones;
`brew upgrade --greedy tailor-cv` fetches it. `brew uninstall --cask --zap tailor-cv` removes it,
including its settings.

### By hand

Install Typst (`brew install typst`), download `Tailor.zip` from the
[latest release](https://github.com/jansim/tailor-cv/releases/latest), unzip it and move Tailor to
Applications. The command-line tool `tailor` is inside the app, at
`Tailor.app/Contents/Resources/tailor`, and in the release on its own as `tailor-cli.tar.gz`.

Tailor looks for typst and git in `/opt/homebrew/bin`, `/usr/local/bin` and `/opt/local/bin`
(Homebrew and MacPorts), then on `PATH` and in `/usr/bin`. Others can be chosen in Settings.

Tailor is signed ad hoc and not notarized, so macOS refuses to open it the first time. Try to open it
once, then click **Open Anyway** in **System Settings → Privacy & Security**, or remove the
quarantine flag: `xattr -dr com.apple.quarantine /Applications/Tailor.app`. The Homebrew cask
removes the quarantine flag for you after installing.

## Projects

A project is a folder with a project file, a Typst template and the data. The project file:

```jsonc
{
  "template": {
    "file": "cv.typ",                 // the Typst file to compile
    "fonts": "fonts",                 // optional, passed as --font-path
    "options": { "accent": "#DC3522", "footer": true }
  },
  "languages": ["en", "de"],
  "profile": {                        // the header: plain values or one per language
    "first-name": "Jane",
    "position": { "en": "Data Scientist", "de": "Datenwissenschaftlerin" }
  },
  "letter": {                         // optional: the cover letter
    "file": "letter.typ",             // the Typst file that renders it
    "recipient": "Northwind GmbH\nLeopoldstraße 42\n80802 München",
    "subject": { "en": "Application as Data Scientist", "de": "Bewerbung als Data Scientist" },
    "body": { "en": "First paragraph…\n\nSecond paragraph…", "de": "…" }
  },
  "sections": [
    {
      "id": "work",
      "title": { "en": "Work Experience", "de": "Berufserfahrung" },
      "layout": "entries",
      "source": "data/work.csv",
      "highlights": "data/work-highlights.csv",
      "fields": [
        { "key": "org", "label": "Organisation" },
        { "key": "start", "label": "Start", "type": "date" },
        { "key": "title", "label": "Position", "translate": true }
      ]
    }
  ]
}
```

- **Profile** fields listed in `"profile-hidden"` (e.g. `["quote"]`, next to `profile`) are left out
  of this CV but kept in the file; their boxes under **Header & contact** switch them. The template decides how: it should
  treat a hidden field as empty, leaving no gap.
- **The cover letter** has the fields `recipient`, `date`, `subject`, `opening`, `body`, `closing`
  and `enclosures`, each plain or one per language like the profile. The cover letter view edits them
  in this order; the body is Typst markup, where a blank line starts a paragraph. Its template reads
  the same project file and should show the CV's header from the profile; it decides how to lay out
  the letter, and an empty field should be left out. A project without `"letter"` has no cover letter
  until you write one in the app, which adds the fields (and uses `letter.typ`, or asks for a file).
- **Sections** are rendered in this order. `"show": false` leaves one out of the CV (its checkbox
  switches it); `"enabled": false` leaves it out of the app too. `"icon"` (an SF Symbol name) and
  `"color"` (`#RRGGBB`) mark a section in the app; they are guessed from its id when not set.
- **Intros**: `"intro"` in a section, plain or one per language, is a paragraph of Typst markup under its
  heading. The template should leave out an empty one.
- **Layouts** tell the template how to show a section and which field keys it reads: `entries`
  (`org`, `title`, `location`, `start`, `end`, with highlights), `list` (`title`, `date`, `issuer`,
  `location`), `pairs` (`label`, `value`), `text` (`text`) and `bibliography` (a `.bib` file, edited
  outside Tailor).
- **Bibliographies** keep the papers ticked in Toggle mode in the CSV file named by `"selection"`,
  with the columns `id` (the BibTeX key) and `show`; papers without a row are shown. Ticking a
  publication group (`journal`, `conference`, `chapter`, `book`, `preprint`, `thesis`, `other`, or an
  entry's own `cvgroup`) ticks all of its papers. `"title-selected"`, plain or one per language like
  `"title"`, is the heading when not all papers are ticked, e.g. "Selected Publications". The template
  has to read both, as jansim/cv does. `include = {0}` in the .bib file leaves a paper out of every
  CV, and out of Tailor's lists. A section without `"selection"` keeps what is ticked off in the
  project file: groups in `"groups-hidden"` and BibTeX keys in `"entries-hidden"`.
- **Fields** become the form in Edit mode. A field with `"translate": true` has a CSV column per
  language (`title_en`, `title_de`); others one column (`org`). `"type"` is `text`, `markup` (several
  lines of Typst markup) or `date` (`2023` or `2023-01`).
- **`=`** as the whole text in one language, in a CSV column or a value per language in the project
  file, means it is the same as in the first other language that has a text: `Sony AI,=` rather than
  `Sony AI,Sony AI`. The template has to look it up, as `same` in `Example/common.typ` does. An empty
  text is left out.
- **CSV files** have an `id` column (unique in the file), the field columns and a `show` column
  (`true` or `false`). Highlights files have the columns `entry` (the `id` of the entry), `text_<lang>`
  and `show`, one bullet point per row. Columns Tailor doesn't know are kept. Files saved from Excel
  or Numbers with a byte order mark are read too.
- **Problems** in these files are listed when you export and by `tailor --check`: a data file that
  doesn't exist, rows without an id or with the same id, and highlights of entries that don't exist.
- **Template options** are whatever the template reads. Tailor shows a checkbox for `true`/`false`,
  a colour picker for `#RRGGBB` and a text field for other values.

Tailor compiles the template once per language, and the letter's template the same way:

```sh
typst compile --root <project folder> [--font-path <fonts>] \
  --input project=/name.cv.json --input lang=de <template> out.pdf
```

so the template reads everything with `json(sys.inputs.project)` and `csv("/" + section.source)`.
[`Example/`](Example) is a minimal project with a short CV and letter template that show how;
[jansim/cv](https://github.com/jansim/cv) is a complete one.

The files on disk are what counts. Tailor writes each change as you make it, only to the files it
changed, keeping the order of keys and columns so git diffs stay small. It watches the project folder,
so changes made elsewhere show up at once: a project or CSV file edited in a text editor, or every
file put back by `git checkout`, is reloaded (Undo then starts afresh); any other file, such as the
template, a file it imports, a font or a picture, is rendered again. Hidden files and editors' backups
(`name~`) are ignored, and so is Tailor's own `cache/`. A file changed in another app since Tailor read it is never written over: the
change made in Tailor at that moment is dropped instead. Commits, checkouts and pulls made outside
Tailor show up in History too.

The app keeps the latest rendered PDFs in `cache/` in the project folder, named like
`jane-doe-en.pdf` and `jane-doe-letter-en.pdf`, and replaces them after each render. If a document
doesn't compile, its last good PDF stays. The folder has its own `.gitignore`, so the PDFs are not
committed, and it can be deleted at any time: the next render makes it again.

## Translation

On macOS 26 or later with Apple Intelligence turned on, Tailor can fill in missing translations with
the language model built into macOS. It runs on the Mac: nothing is sent anywhere. A missing text is
translated from the first of the project's languages that has it:

- the translate button next to a missing field or highlight in Edit mode translates that one;
- **Translate Missing** at the top of an entry, of the header or of the cover letter translates all of
  its missing texts, and the body of the letter has its own button;
- **CV → Translate Missing Text** (⌥⌘T) translates everything missing in the CV, hidden entries
  included, one text after another; the toolbar shows how far it got and can stop it;
- **Translate** in the export sheet translates what is missing in the languages being exported.

Translations are put in place as they come and saved like any edit, so they show up in the preview
and among the changes in History. A text typed in the meantime is never replaced. The model
is small: read the translations before sending the CV. Settings shows whether it is available, and
why not. Without it, or on older macOS, Tailor works as before.

## Versions

When the project folder is in a git repository (or after **Start Keeping Versions** in the History
window), **Commit** (⌘S) saves a version of the project folder's files, with a message or a summary
of what changed. Its popover lists the files that changed, new, changed or deleted, with the lines
each gained and lost, and **Show Changes…** opens them field by field in History. Only the project folder is committed, so the repository can hold other things too.
History lists the versions that touched the project folder and what each one changed, compared field
by field. Restoring a version commits uncommitted changes first, then the restored files as a new
version. With **Push to the remote after each commit** (Settings), each commit is pushed to the
branch's upstream.

When the branch has an upstream, the History window shows how many versions are still to pull or to
push. **Refresh** (⌘R in this window, also run when History opens) fetches from the remote. **Pull** (⇧⌘P) brings in versions committed elsewhere, putting your unpushed versions
on top of them and keeping uncommitted changes; if they conflict, nothing is changed and Tailor says so.
**Push** (⇧⌘U) sends your versions. Tailor can't ask for a password, so the remote needs credentials
git already has, such as an SSH key or the macOS keychain. **Open Remote** at the bottom of History
(also in the CV menu) opens the remote repository's page, e.g. on GitHub or GitLab, in your browser.

## Build

Requires macOS 14 or later, Xcode 16 or later (Swift 6 toolchain), and Typst and git for running it
and the tests. Translation needs Xcode 26 or later (the macOS 26 SDK); built with an older one, the app
works without it.

```sh
scripts/build-app.sh && open build/Tailor.app
```

`ARCHS="arm64 x86_64" scripts/build-app.sh` builds universal binaries. Pushing a tag such as `v1.2`
builds them with that version and publishes the zipped app (`Tailor.zip`) and the command-line tool
(`tailor-cli.tar.gz`) in a GitHub release. The Homebrew cask, in
[jansim/homebrew-tools](https://github.com/jansim/homebrew-tools), always installs the latest release,
so it needs no update. A release published in the GitHub UI, new or from a draft,
is built the same way and gets the binaries uploaded in place, keeping its notes. GitHub starts no
workflow for drafts, so to fill a draft, run the Release workflow by hand with its tag.

For development, `swift run TailorApp` starts the app without bundling, and `swift test` runs the
tests (those that need typst or git are skipped without them). The core library, the command-line
tool and the tests also build on Linux.

The icon is `Resources/AppIcon.png`; `scripts/make-icon.swift` renders its sizes and `scripts/build-app.sh` runs it.
It fills the macOS icon shape exactly, or macOS 26 puts it on a grey plate: `scripts/fit-icon.py <artwork.png>`
(Python with Pillow and numpy) scales new artwork to cover the shape and cuts it to it.

CI also takes screenshots of the main views, in light and dark, with the example project
(`TAILOR_SCREENSHOTS=<folder> .build/debug/TailorApp <copy of example.cv.json>` does the same on your Mac).
They are uploaded with the run and, for pushes, linked from the run's summary.

## Command line

```sh
tailor jane-doe.cv.json                 # jane-doe-en.pdf, jane-doe-de.pdf in the current folder,
                                        # and jane-doe-letter-en.pdf, … if it has a cover letter
tailor -l de -o ~/Desktop cv.cv.json    # only German, into a folder
tailor --check jane-doe.cv.json         # list problems and missing translations; exit status 1 if any
tailor --help
```

`TAILOR_TYPST` sets the path of typst.

## Code layout

| Path | Contents |
| --- | --- |
| `Sources/TailorCore` | Project files, CSV tables, changes between versions, running typst and git, what to translate (no UI) |
| `Sources/TailorApp` | SwiftUI app |
| `Sources/tailor` | Command-line tool |
| `Tests/TailorCoreTests` | Tests, using the example project |
| `Example/` | A minimal project and template |
| `scripts/` | App bundling and icon rendering |

## Licenses

Tailor is MIT-licensed. It doesn't include Typst or git; it runs the ones you installed, under their
licenses (Apache 2.0 and GPL 2).
