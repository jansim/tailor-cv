import SwiftUI
import TailorCore

/// The project's versions in git, what each changed, and restoring one.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    /// The selected version; nil shows the uncommitted changes.
    @State private var selected: Version.ID?
    @State private var changes: [Change] = []
    @State private var language: String?
    @State private var message = ""
    @State private var confirmRestore = false

    var body: some View {
        if model.document == nil {
            Text("Open a project first.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.gitPrefix == nil {
            notTracked
        } else {
            NavigationSplitView {
                timeline.navigationSplitViewColumnWidth(min: 280, ideal: 340)
            } detail: {
                detail
            }
            .navigationTitle("History")
            .navigationSubtitle("\(model.url?.lastPathComponent ?? "") · \(model.versions.count == 1 ? "1 version" : "\(model.versions.count) versions")")
            .task { await model.refresh() }
            // Again when files change in any app: the uncommitted changes with the document, a version's
            // when a commit or checkout changes the versions.
            .task(id: TaskKey(selected: selected, versions: model.versions.map(\.hash), uncommitted: model.uncommitted,
                              document: selected == nil ? model.document : nil)) {
                changes = await model.changes(in: version)
            }
        }
    }

    private struct TaskKey: Equatable {
        var selected: String?
        var versions: [String]
        var uncommitted: [String]
        var document: CVDocument?
    }

    private var version: Version? { model.versions.first { $0.id == selected } }

    private var notTracked: some View {
        VStack(spacing: 12) {
            Text("Versions aren't kept yet").font(.title3.bold())
            Text("The project folder isn't in a git repository. Tailor can start one, so every version you commit or export is kept.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            if model.git == nil {
                Text("Git not found. \(Git.installHint)").foregroundStyle(.orange)
            } else {
                Button("Start Keeping Versions") { Task { await model.startTracking() } }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Timeline

    private var timeline: some View {
        List(selection: $selected) {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Circle().fill(model.uncommitted.isEmpty ? .green : .orange).frame(width: 8, height: 8)
                        Text(model.uncommitted.isEmpty ? "No uncommitted changes" : "Uncommitted changes").fontWeight(.semibold)
                        if !model.uncommitted.isEmpty {
                            Text("· \(changedFiles(model.uncommitted.count))").foregroundStyle(.secondary)
                        }
                    }
                    TextField(model.defaultCommitMessage, text: $message, prompt: Text("Describe this version"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commit)
                    HStack {
                        Button("Show changes") { selected = nil }
                            .buttonStyle(.link)
                            .disabled(model.uncommitted.isEmpty)
                        Spacer()
                        Button("Commit", action: commit)
                            .disabled(model.uncommitted.isEmpty)
                    }
                }
                .padding(.vertical, 6)
                .selectionDisabled()
            }
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.versions) { version in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(version.subject).lineLimit(2)
                            Text(version.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(version.id)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { syncStatus }
    }

    /// Versions by month, "This week" first.
    private var groups: [(title: String, versions: [Version])] {
        let calendar = Calendar.current
        var out: [(title: String, versions: [Version])] = []
        for version in model.versions {
            let title = calendar.isDate(version.date, equalTo: Date(), toGranularity: .weekOfYear) ? "This week"
                : version.date.formatted(.dateTime.month(.wide).year())
            if out.last?.title == title { out[out.count - 1].versions.append(version) } else { out.append((title, [version])) }
        }
        return out
    }

    private var syncStatus: some View {
        HStack(spacing: 6) {
            if let error = model.gitError {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
                Text(error).lineLimit(2).help(error)
            } else if let upstream = model.upstream {
                let unpulled = model.unpulled ?? 0, unpushed = model.unpushed ?? 0
                if unpulled == 0 && unpushed == 0 {
                    Image(systemName: "checkmark")
                    Text("In sync with \(upstream)")
                } else {
                    Text([unpulled > 0 ? "\(versions(unpulled)) to pull" : nil,
                          unpushed > 0 ? "\(versions(unpushed)) not pushed" : nil]
                        .compactMap { $0 }.joined(separator: " · ") + " (\(upstream))")
                }
            } else {
                Text("Kept on this Mac only (no remote)")
            }
            Spacer()
            if model.upstream != nil {
                if model.isSyncing {
                    ProgressView().controlSize(.small)
                }
                if (model.unpulled ?? 0) > 0 {
                    Button("Pull") { Task { await model.pull() } }
                        .help("Bring in versions from the remote (⇧⌘P)")
                }
                if (model.unpushed ?? 0) > 0 {
                    Button("Push") { Task { await model.push() } }
                        .help("Send your versions to the remote (⇧⌘U)")
                }
            }
            if let remote = model.remoteWebURL {
                Button { model.openRemote() } label: { Label("Open Remote", systemImage: "arrow.up.forward.app") }
                    .buttonStyle(.borderless)
                    .help("Open \(remote.host ?? "")\(remote.path) in the browser")
            }
            Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Check for new versions and changed files (⌘R)")
        }
        .disabled(model.isSyncing)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(10)
    }

    /// "1 version", "3 versions"
    private func versions(_ count: Int) -> String {
        count == 1 ? "1 version" : "\(count) versions"
    }

    private func commit() {
        guard !model.uncommitted.isEmpty else { return }
        let text = message
        message = ""
        Task { await model.commit(text) }
    }

    // MARK: Detail

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(version?.subject ?? "Uncommitted changes").font(.title2.bold())
                        if let version {
                            Text("\(version.author) · \(version.date.formatted(date: .complete, time: .shortened)) · \(version.shortHash)")
                                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Spacer()
                    if version != nil {
                        Button("Restore…") { confirmRestore = true }
                    }
                }
                HStack {
                    Text("Changes").fontWeight(.semibold)
                    Text(version == nil ? "compared with the last version" : "compared with the version before")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Language", selection: $language) {
                        Text("All").tag(String?.none)
                        ForEach(model.languages, id: \.self) { Text($0.uppercased()).tag(String?.some($0)) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }
                if shownChanges.isEmpty {
                    Text("Nothing changed.").foregroundStyle(.secondary)
                }
                ForEach(places, id: \.self) { place in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(place).fontWeight(.semibold)
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                            ForEach(Array(shownChanges.filter { $0.place == place }.enumerated()), id: \.offset) { _, change in
                                GridRow {
                                    Text(change.what).font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                                    diffText(change)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                }
                Text("Restoring never deletes history: it adds a new version with the restored content on top, so you can always go back again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(22)
        }
        .confirmationDialog("Restore “\(version?.subject ?? "")”?", isPresented: $confirmRestore) {
            Button("Restore") {
                if let version { Task { await model.restore(version); selected = nil } }
            }
        } message: {
            Text("The CV goes back to this version as a new version. Uncommitted changes are committed first, so nothing is lost.")
        }
    }

    private var shownChanges: [Change] {
        guard let language else { return changes }
        let others = model.languages.filter { $0 != language }.map { " · \($0.uppercased())" }
        return changes.filter { change in !others.contains { change.what.hasSuffix($0) } }
    }

    private var places: [String] {
        var seen = Set<String>()
        return shownChanges.map(\.place).filter { seen.insert($0).inserted }
    }

    /// Removed words struck through in red, inserted ones in green.
    private func diffText(_ change: Change) -> Text {
        var text = AttributedString()
        for word in WordDiff.diff(change.old, change.new) {
            var part = AttributedString(word.text)
            if word.kind == .removed {
                part.strikethroughStyle = .single
                part.foregroundColor = .red
            } else if word.kind == .inserted {
                part.foregroundColor = .green
            }
            text += part + AttributedString(" ")
        }
        return Text(text)
    }
}
