import SwiftUI

/// A file git reports as changed, in the index or in the working tree.
struct GitFile: Identifiable, Equatable {
    /// Relative to the repository's root.
    let path: String
    /// M, A, D, R, C, U for untracked, ! for a conflict.
    let code: Character
    let staged: Bool
    var added: Int?
    var deleted: Int?

    var id: String { (staged ? "index:" : "tree:") + path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
}

/// Where a repository stands: its branch and what has changed.
struct GitState: Equatable {
    var root: String
    var branch: String
    var ahead = 0
    var behind = 0
    var staged: [GitFile] = []
    var changes: [GitFile] = []
}

/// Git, by way of the `git` command: it is the one implementation that
/// agrees with what the person sees in their terminal, whatever their
/// config, hooks or repository format.
enum Git {
    /// Runs git in `folder` and returns what it printed, or nil if it could
    /// not be run or took over half a minute. Never takes the index lock, so
    /// polling cannot get in the way of a commit being made in the terminal.
    ///
    /// The folder is whatever a terminal is in, and a repository's own
    /// config can name programs for git to run: a downloaded archive with a
    /// `.git` in it would have them run just by being `cd`'d into with the
    /// Git tab open. `core.fsmonitor`, which `git status` runs, is turned
    /// off, and diffs are taken with no external diff or text conversion.
    /// Filter drivers still run (docs/gaps.md).
    static func run(_ arguments: [String], in folder: String) -> (status: Int32, output: String)? {
        // None of the app's own: launched from inside a repository's hook or
        // alias, those would point every command at that repository.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        let options = ["-c", "core.quotePath=false", "-c", "color.ui=false", "-c", "core.fsmonitor=false"]
        guard let result = Subprocess.run("/usr/bin/git", options + arguments, in: folder, environment: environment, timeout: 30)
        else { return nil }
        return (result.status, String(decoding: result.output, as: UTF8.self))
    }

    /// The options every diff is taken with: git's own diff of the text as
    /// it is, never a program the repository names.
    private static let plainDiff = ["--no-ext-diff", "--no-textconv"]

    /// The state of the repository `folder` is in; nil outside of one.
    static func state(of folder: String) -> GitState? {
        guard let top = run(["rev-parse", "--show-toplevel"], in: folder), top.status == 0 else { return nil }
        let root = top.output.trimmingCharacters(in: .newlines)
        guard !root.isEmpty, let status = run(["status", "--porcelain=v1", "--branch", "-z", "--untracked-files=all"], in: root),
              status.status == 0 else { return nil }
        var state = parseStatus(status.output, root: root)
        count(&state.staged, in: root, staged: true)
        count(&state.changes, in: root, staged: false)
        return state
    }

    /// `git status --porcelain=v1 --branch -z`, read.
    static func parseStatus(_ output: String, root: String) -> GitState {
        var state = GitState(root: root, branch: "")
        var entries = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)[...]
        while let entry = entries.popFirst() {
            if entry.hasPrefix("## ") {
                readBranch(String(entry.dropFirst(3)), into: &state)
                continue
            }
            guard entry.count > 3 else { continue }
            let codes = Array(entry.prefix(2))
            let path = String(entry.dropFirst(3))
            // A rename or copy is followed by the path it came from.
            if codes.contains("R") || codes.contains("C") { _ = entries.popFirst() }
            if codes == ["?", "?"] {
                state.changes.append(GitFile(path: path, code: "U", staged: false))
            } else if codes.contains("U") || codes == ["A", "A"] || codes == ["D", "D"] {
                state.changes.append(GitFile(path: path, code: "!", staged: false))
            } else {
                if codes[0] != " " { state.staged.append(GitFile(path: path, code: codes[0], staged: true)) }
                if codes[1] != " " { state.changes.append(GitFile(path: path, code: codes[1], staged: false)) }
            }
        }
        return state
    }

    /// "main...origin/main [ahead 1, behind 2]", "No commits yet on main",
    /// "HEAD (no branch)".
    static func readBranch(_ line: String, into state: inout GitState) {
        var name = line
        if let range = name.range(of: " [") {
            let counts = String(name[range.upperBound...])
            func number(after word: String) -> Int {
                guard let at = counts.range(of: word + " ") else { return 0 }
                return Int(counts[at.upperBound...].prefix { $0.isNumber }) ?? 0
            }
            state.ahead = number(after: "ahead")
            state.behind = number(after: "behind")
            name = String(name[..<range.lowerBound])
        }
        if let range = name.range(of: "...") { name = String(name[..<range.lowerBound]) }
        if name.hasPrefix("No commits yet on ") { name = String(name.dropFirst(18)) }
        state.branch = name.hasPrefix("HEAD (no branch)") ? "detached" : name
    }

    /// Fills in the lines added and deleted in each file.
    private static func count(_ files: inout [GitFile], in root: String, staged: Bool) {
        guard !files.isEmpty,
              let stat = run(["diff"] + plainDiff + ["--numstat", "-z"] + (staged ? ["--cached"] : []), in: root) else { return }
        let counts = parseNumstat(stat.output)
        for index in files.indices {
            guard let (added, deleted) = counts[files[index].path] else { continue }
            files[index].added = added
            files[index].deleted = deleted
        }
    }

    /// `git diff --numstat -z`, read: lines added and deleted by path, nil
    /// for a binary file.
    static func parseNumstat(_ output: String) -> [String: (Int?, Int?)] {
        var counts: [String: (Int?, Int?)] = [:]
        var entries = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)[...]
        while let entry = entries.popFirst() {
            let fields = entry.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3 else { continue }
            var path = fields[2]
            // A rename has no path here: the old and the new follow.
            if path.isEmpty { _ = entries.popFirst(); path = entries.popFirst() ?? "" }
            counts[path] = (Int(fields[0]), Int(fields[1]))
        }
        return counts
    }

    /// A file's changes as unified diff lines from the first hunk on, cut
    /// off after `limit` with a line saying how many were left out.
    static func diff(of file: GitFile, in root: String, limit: Int = 400) -> [String] {
        let arguments = file.code == "U"
            ? ["diff"] + plainDiff + ["--no-index", "--", "/dev/null", file.path]
            : ["diff"] + plainDiff + (file.staged ? ["--cached"] : []) + ["--", file.path]
        guard let result = run(arguments, in: root) else { return [] }
        var lines = result.output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        if lines.contains(where: { $0.hasPrefix("Binary files ") }) { return ["Binary file"] }
        guard let first = lines.firstIndex(where: { $0.hasPrefix("@@") }) else { return [] }
        lines.removeFirst(first)
        if lines.count > limit {
            let rest = lines.count - limit
            lines = Array(lines.prefix(limit)) + ["… \(rest) more lines"]
        }
        return lines
    }
}

/// Whether a folder is in a git worktree made with `git worktree add` (or
/// an agent's own worktree command), rather than in a repository's main
/// folder or outside of one. Read from the `.git` git leaves, not by running
/// git: it is looked up for every agent's folder, and reading a file runs
/// none of a repository's config.
enum Worktree {
    /// The main folder of the repository whose worktree `folder` is in; nil
    /// when it is in none. A worktree has a `.git` file where a main folder
    /// has a `.git` folder, saying "gitdir: <repository>/worktrees/<name>".
    /// A submodule's `.git` file points into `modules/` instead.
    static func mainFolder(of folder: String) -> String? {
        var here = (folder as NSString).standardizingPath
        while true {
            let dotGit = (here as NSString).appendingPathComponent(".git")
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder) {
                guard !isFolder.boolValue, let text = try? String(contentsOfFile: dotGit, encoding: .utf8) else { return nil }
                return mainFolder(gitFile: text, in: here)
            }
            let up = (here as NSString).deletingLastPathComponent
            if up == here || up.isEmpty { return nil }
            here = up
        }
    }

    /// The main folder, from a `.git` file's text and the folder it is in.
    /// The gitdir is absolute, or relative to that folder when the worktree
    /// was made with `worktree.useRelativePaths`.
    static func mainFolder(gitFile text: String, in folder: String) -> String? {
        guard let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("gitdir:") else { return nil }
        var gitdir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        guard !gitdir.isEmpty else { return nil }
        if !gitdir.hasPrefix("/") { gitdir = (folder as NSString).appendingPathComponent(gitdir) }
        let parts = (gitdir as NSString).standardizingPath.split(separator: "/", omittingEmptySubsequences: false)
        // <repository>/worktrees/<name>
        guard parts.count >= 3, parts[parts.count - 2] == "worktrees" else { return nil }
        let repository = parts.dropLast(2).joined(separator: "/")
        guard !repository.isEmpty else { return nil }
        // A repository's files are around its `.git`; a bare one is just itself.
        return (repository as NSString).lastPathComponent == ".git"
            ? (repository as NSString).deletingLastPathComponent : repository
    }
}

// MARK: - Panel

/// The Git tab: the repository of the terminal that has the keyboard, its
/// branch and its changed files. A file opens to its diff in place.
struct GitPanel: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    @State private var state: GitState?
    @State private var folder = ""
    @State private var loaded = false
    @State private var open: Set<String> = []
    @State private var diffs: [String: [String]] = [:]

    var body: some View {
        Group {
            if let state {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header(state)
                        if state.staged.isEmpty, state.changes.isEmpty {
                            Text("Nothing changed")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.dim)
                                .padding(.horizontal, 9)
                                .padding(.top, 10)
                        }
                        section("Staged", state.staged, in: state)
                        section("Changes", state.changes, in: state)
                    }
                    .padding(8)
                }
            } else if loaded {
                PanelEmpty(symbol: "arrow.triangle.branch", title: "Not a git repository", hint: shortPath(folder))
            } else {
                Color.clear
            }
        }
        // Follows the terminal in front, and looks again every few seconds
        // while the tab is showing.
        .task(id: store.activeSpace?.activeTerminalID) {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func refresh() async {
        guard let terminal = store.activeSpace?.activeTerminal else {
            state = nil
            loaded = true
            return
        }
        let folder = terminal.workingFolder
        let wanted = open
        let (next, shown) = await Task.detached { () -> (GitState?, [String: [String]]) in
            guard let state = Git.state(of: folder) else { return (nil, [:]) }
            var shown: [String: [String]] = [:]
            for file in state.staged + state.changes where wanted.contains(file.id) {
                shown[file.id] = Git.diff(of: file, in: state.root)
            }
            return (state, shown)
        }.value
        guard !Task.isCancelled else { return }
        self.folder = folder
        loaded = true
        if next != state { state = next }
        if shown != diffs { diffs = shown }
    }

    private func toggle(_ file: GitFile, in state: GitState) {
        if open.remove(file.id) != nil {
            diffs[file.id] = nil
            return
        }
        open.insert(file.id)
        Task {
            let lines = await Task.detached { Git.diff(of: file, in: state.root) }.value
            if open.contains(file.id) { diffs[file.id] = lines }
        }
    }

    private func header(_ state: GitState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.muted)
                Text(state.branch)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if state.ahead > 0 { count("arrow.up", state.ahead) }
                if state.behind > 0 { count("arrow.down", state.behind) }
                Spacer(minLength: 0)
            }
            Text(shortPath(state.root))
                .font(.system(size: 11.5))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
    }

    private func count(_ symbol: String, _ value: Int) -> some View {
        HStack(spacing: 1) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            Text("\(value)").font(.system(size: 11.5).monospacedDigit())
        }
        .foregroundStyle(theme.muted)
    }

    @ViewBuilder
    private func section(_ title: String, _ files: [GitFile], in state: GitState) -> some View {
        if !files.isEmpty {
            HStack(spacing: 6) {
                Text(title)
                Text("\(files.count)").monospacedDigit()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(theme.dim)
            .padding(.horizontal, 9)
            .padding(.top, 12)
            .padding(.bottom, 4)
            ForEach(files) { file in
                GitFileRow(file: file, open: open.contains(file.id)) { toggle(file, in: state) }
                if open.contains(file.id), let lines = diffs[file.id] {
                    GitDiff(lines: lines)
                }
            }
        }
    }
}

extension ThemeColors {
    /// Added and deleted, in the same hues the agent statuses use.
    var added: Color { color(for: .done) }
    var deleted: Color { color(for: .error) }

    func color(forGit code: Character) -> Color {
        switch code {
        case "A", "U": added
        case "D", "!": deleted
        case "R", "C": color(for: .working)
        default: color(for: .waiting)
        }
    }
}

/// One changed file: what happened to it, its name and folder, and how many
/// lines went in and out.
struct GitFileRow: View {
    @Environment(\.theme) private var theme
    let file: GitFile
    let open: Bool
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(theme.dim)
                .rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: 9)
            Text(String(file.code))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.color(forGit: file.code))
                .frame(width: 10)
            Text(file.name)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.foreground)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text(file.folder)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            if let added = file.added, added > 0 {
                Text("+\(added)").foregroundStyle(theme.added)
            }
            if let deleted = file.deleted, deleted > 0 {
                Text("−\(deleted)").foregroundStyle(theme.deleted)
            }
        }
        .font(.system(size: 11.5).monospacedDigit())
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .onHover { hovered = $0 }
        .help(file.path)
    }
}

/// A file's diff: added lines tinted green, deleted red, hunk headers dim.
struct GitDiff: View {
    @Environment(\.theme) private var theme
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty {
                Text("No text changes")
                    .foregroundStyle(theme.dim)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let kind = line.first
                let tint: Color? = kind == "+" ? theme.added : kind == "-" ? theme.deleted : nil
                Text(line.isEmpty ? " " : line)
                    .foregroundStyle(kind == "@" || kind == "…" || kind == "\\" ? theme.dim : tint ?? theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 1)
                    .background(tint?.opacity(0.12) ?? .clear)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .textSelection(.enabled)
        .padding(.vertical, 4)
        .background(theme.background, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border, lineWidth: 1))
        .padding(.leading, 16)
        .padding(.vertical, 3)
    }
}
