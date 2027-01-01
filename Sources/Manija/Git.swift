import os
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
    /// The GitHub repositories its remotes point at, `owner/name` in lower
    /// case: what its agent's pull requests are matched by.
    var gitHub: Set<String> { Set(remotes.map(\.repository)) }
    /// Its remotes on GitHub, by name.
    var remotes: [GitRemote] = []
    /// Where git keeps this work tree's index and `HEAD`: its `.git`, or
    /// for a worktree the folder git made for it in the repository's.
    var gitFolder = ""
    /// Whether git listed more files than are kept (`Git.outputLimit`).
    var cut = false
}

/// A remote on GitHub: its name and the repository it points at, as
/// `Git.gitHubRepository(ofRemote:)` gives it.
struct GitRemote: Equatable {
    let remote: String
    let repository: String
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
    /// Nothing is fetched either: a repository that says it is a partial
    /// clone has git fetch an object it lacks, with the program its config
    /// names for that (`remote.<name>.uploadpack`), on a plain `git status`.
    /// And a folder laid out as a bare repository is not taken for one: a
    /// clone can carry such a folder, config and all, where it cannot carry
    /// a `.git`. Filter drivers still run (docs/gaps.md).
    ///
    /// At most `limit` bytes of what it prints are kept, and `cut` says
    /// that there was more.
    static func run(_ arguments: [String], in folder: String, limit: Int = outputLimit) -> (status: Int32, output: String, cut: Bool)? {
        guard let result = Subprocess.run("/usr/bin/git", options + arguments, in: folder, environment: environment, timeout: 30, limit: limit)
        else { return nil }
        return (result.status, String(decoding: result.output, as: UTF8.self), result.cut)
    }

    /// The most of git's output that is kept: a status of a hundred thousand
    /// files is under ten megabytes, and nothing else the tab asks for is
    /// longer.
    static let outputLimit = 16 << 20

    /// What every git is run with, before its own arguments.
    static let options = [
        "-c", "core.quotePath=false", "-c", "color.ui=false", "-c", "core.fsmonitor=false",
        "-c", "safe.bareRepository=explicit",
    ]

    /// The environment every git is run in, worked out once.
    static let environment: [String: String] = {
        // None of the app's own: launched from inside a repository's hook or
        // alias, those would point every command at that repository.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_NO_LAZY_FETCH"] = "1"
        return environment
    }()

    /// The ones among `paths`, relative to the work tree's top folder
    /// `root`, that git ignores; nil when git could not say. A tracked file
    /// is never among them, whatever the ignore rules say. Relative, as an
    /// absolute path reached through a link (`/var`, `/tmp`) is outside the
    /// repository to git, which knows it by its real path.
    static func ignored(_ paths: [String], in root: String) -> Set<String>? {
        var found: Set<String> = []
        for start in stride(from: 0, to: paths.count, by: 100) {
            let batch = Array(paths[start ..< min(start + 100, paths.count)])
            // 0: some are ignored, 1: none is. One a line: `-z` needs
            // the paths on its input, which `run` gives none. A name with a
            // quote, a backslash or a control character in it comes back
            // quoted, matches nothing, and is taken as not ignored.
            guard let result = run(["check-ignore", "--"] + batch, in: root), result.status <= 1 else { return nil }
            found.formUnion(result.output.split(separator: "\n").map(String.init))
        }
        return found
    }

    /// The options every diff is taken with: git's own diff of the text as
    /// it is, never a program the repository names.
    private static let plainDiff = ["--no-ext-diff", "--no-textconv"]

    /// The two folders `rev-parse` printed, one a line. A folder's name can
    /// hold a line's end too: with more lines than two, the two are where
    /// the split leaves a folder on each side.
    static func places(_ output: String) -> [String] {
        var lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        guard lines.count > 2 else { return lines }
        for cut in 1 ..< lines.count {
            let pair = [lines[..<cut].joined(separator: "\n"), lines[cut...].joined(separator: "\n")]
            if pair.allSatisfy(isDirectory) { return pair }
        }
        return lines
    }

    /// The state of the repository `folder` is in; nil outside of one.
    static func state(of folder: String) -> GitState? {
        // Two lines: the top folder, then where git keeps what is its own.
        guard let top = run(["rev-parse", "--show-toplevel", "--absolute-git-dir"], in: folder), top.status == 0 else { return nil }
        let places = Self.places(top.output)
        guard let root = places.first, !root.isEmpty,
              let status = run(["status", "--porcelain=v1", "--branch", "-z", "--untracked-files=all"], in: root),
              status.status == 0 else { return nil }
        // The lines counted in the index and in the work tree, and the
        // remotes, at once: three more runs of git, none waiting on another.
        var parsed = parseStatus(status.cut ? wholeEntries(of: status.output) : status.output, root: root)
        parsed.gitFolder = places[safe: 1] ?? ""
        parsed.cut = status.cut
        let found = OSAllocatedUnfairLock(initialState: parsed)
        DispatchQueue.concurrentPerform(iterations: 3) { part in
            switch part {
            case 0:
                var files = parsed.staged
                count(&files, in: root, staged: true)
                let counted = files
                found.withLock { $0.staged = counted }
            case 1:
                var files = parsed.changes
                count(&files, in: root, staged: false)
                let counted = files
                found.withLock { $0.changes = counted }
            default:
                let remotes = gitHubRemotes(in: root)
                found.withLock { $0.remotes = remotes }
            }
        }
        return found.withLock { $0 }
    }

    /// What git printed with `-z`, up to its last whole entry: the rest of
    /// an output cut at the limit is the start of a path, not one.
    static func wholeEntries(of output: String) -> String {
        output.lastIndex(of: "\0").map { String(output[...$0]) } ?? ""
    }

    /// A work tree's remotes on GitHub: each one's name and the repository
    /// it points at, as `gitHubRepository(ofRemote:)` gives it. From its
    /// config: nothing is asked of GitHub.
    static func gitHubRemotes(in root: String) -> [GitRemote] {
        // 1 when it has no remote.
        guard let urls = run(["config", "--get-regexp", "^remote\\..*\\.url$"], in: root), urls.status == 0 else { return [] }
        return parseRemotes(urls.output)
    }

    /// `git config --get-regexp '^remote\..*\.url$'`, read: a line each,
    /// `remote.<name>.url <url>`, the name as it was given.
    static func parseRemotes(_ output: String) -> [GitRemote] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, parts[0].hasPrefix("remote."), parts[0].hasSuffix(".url"),
                  let repository = gitHubRepository(ofRemote: String(parts[1])) else { return nil }
            let name = parts[0].dropFirst("remote.".count).dropLast(".url".count)
            return name.isEmpty ? nil : GitRemote(remote: String(name), repository: repository)
        }
    }

    /// The pull requests that were merged into a work tree's repositories
    /// on GitHub, as of its last fetch, by their URLs in lower case:
    /// `https://github.com/owner/name/pull/12`. Read from the default
    /// branch each remote had then, from the subject GitHub gives the commit
    /// it lands (`pullRequestNumbers(inSubjects:)`). Nothing is asked of
    /// GitHub, so one merged since the last fetch is not among them, and
    /// neither is one merged by rebasing (docs/gaps.md).
    ///
    /// `remotes`: the work tree's, when they were just read with its state.
    static func mergedPullRequests(in root: String, remotes: [GitRemote]? = nil, fresh: Bool = false) -> Set<String> {
        // Looked at again every ten seconds at most: the tabs ask every few.
        if !fresh, let kept = recentlyMerged.withLockUnchecked({ $0.use(root) }), kept.at.timeIntervalSinceNow > -10 { return kept.merged }
        var merged: Set<String> = []
        for each in remotes ?? gitHubRemotes(in: root) {
            let (remote, repository) = (each.remote, each.repository)
            guard let branch = defaultBranch(of: remote, in: root),
                  let tip = run(["rev-parse", "--verify", "--quiet", branch + "^{commit}"], in: root), tip.status == 0
            else { continue }
            let commit = tip.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = root + "\n" + branch
            let numbers: Set<Int>
            if let kept = landed.withLockUnchecked({ $0.use(key) }), kept.tip == commit {
                numbers = kept.numbers
            } else {
                // The branch's own line of commits, the newest few thousand:
                // what landed on it, not what was on the branches merged in.
                // Signatures unchecked: GitHub signs each merge it makes, and
                // a config that shows them would check thousands. One that
                // fails is not tried again until the branch moves.
                let log = run(["log", "--no-show-signature", "--first-parent", "--max-count=5000", "--format=%s", commit], in: root)
                numbers = log.map { $0.status == 0 ? pullRequestNumbers(inSubjects: $0.output) : [] } ?? []
                landed.withLockUnchecked { $0.keep((commit, numbers), for: key) }
            }
            merged.formUnion(numbers.map { "https://github.com/\(repository)/pull/\($0)" })
        }
        recentlyMerged.withLockUnchecked { $0.keep((Date(), merged), for: root) }
        return merged
    }

    /// What `mergedPullRequests(in:)` last gave for each work tree, and when.
    private static let recentlyMerged = OSAllocatedUnfairLock(initialState: LastUsed<String, (at: Date, merged: Set<String>)>(limit: 64))

    /// What `mergedPullRequests(in:)` read from each default branch, by
    /// work tree and branch, with the commit it was at: read again only
    /// once a fetch moves it. A branch can have thousands, so those of the
    /// work trees looked at last are kept, not of every one ever shown.
    private static let landed = OSAllocatedUnfairLock(initialState: LastUsed<String, (tip: String, numbers: Set<Int>)>(limit: 64))

    /// The default branch of `remote`, as its last fetch left it: the one
    /// its `HEAD` points at, set when the repository was cloned, else its
    /// `main` or its `master`. Nil when it has none of them.
    static func defaultBranch(of remote: String, in root: String) -> String? {
        if let head = run(["symbolic-ref", "--quiet", "refs/remotes/\(remote)/HEAD"], in: root), head.status == 0 {
            let branch = head.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !branch.isEmpty { return branch }
        }
        return ["main", "master"].map { "refs/remotes/\(remote)/\($0)" }.first {
            run(["show-ref", "--verify", "--quiet", $0], in: root)?.status == 0
        }
    }

    /// The pull requests named in commit subjects, one a line, the way
    /// GitHub writes them when it merges one: `Merge pull request #12 from
    /// owner/branch` for a merge commit, `Title of it (#12)` for a squash.
    static func pullRequestNumbers(inSubjects subjects: String) -> Set<Int> {
        var numbers: Set<Int> = []
        for line in subjects.split(separator: "\n") {
            let subject = line.trimmingCharacters(in: .whitespaces)
            if subject.hasPrefix("Merge pull request #") {
                let digits = subject.dropFirst("Merge pull request #".count).prefix { $0.isASCII && $0.isNumber }
                let rest = subject.dropFirst("Merge pull request #".count + digits.count)
                if let number = Int(digits), rest.hasPrefix(" from ") { numbers.insert(number) }
            } else if subject.hasSuffix(")"), let open = subject.range(of: " (#", options: .backwards) {
                let digits = subject[open.upperBound...].dropLast()
                if !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits) { numbers.insert(number) }
            }
        }
        return numbers
    }

    /// `owner/name` in lower case for a remote on github.com, in any of the
    /// forms git takes: `https://github.com/owner/name.git`,
    /// `git@github.com:owner/name.git`, `ssh://git@github.com/owner/name`.
    static func gitHubRepository(ofRemote remote: String) -> String? {
        var rest = remote.trimmingCharacters(in: .whitespaces)
        if let scheme = rest.range(of: "://") { rest = String(rest[scheme.upperBound...]) }
        if let at = rest.firstIndex(of: "@"), rest[..<at].allSatisfy({ $0 != "/" && $0 != ":" }) {
            rest = String(rest[rest.index(after: at)...])
        }
        guard rest.lowercased().hasPrefix("github.com") else { return nil }
        rest = String(rest.dropFirst("github.com".count))
        guard rest.first == "/" || rest.first == ":" else { return nil }
        let parts = rest.dropFirst().split(separator: "/")
        guard parts.count == 2 else { return nil }
        var name = String(parts[1])
        if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
        guard !parts[0].isEmpty, !name.isEmpty else { return nil }
        return "\(parts[0])/\(name)".lowercased()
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
    /// off after `limit` with a line saying how many were left out. Git is
    /// stopped once it has printed `bytes`, far more than those lines take
    /// unless they are very long: the line then says only that there is more.
    static func diff(of file: GitFile, in root: String, limit: Int = 400, bytes: Int = 2 << 20) -> [String] {
        changes(of: file, in: root, limit: limit, bytes: bytes) ?? []
    }

    /// The same; nil when git gave none: it could not be run, ran out of
    /// time, or ended with an error. Not the same as no changes: that one
    /// is worth asking for again.
    static func changes(of file: GitFile, in root: String, limit: Int = 400, bytes: Int = 2 << 20) -> [String]? {
        let arguments = file.code == "U"
            ? ["diff"] + plainDiff + ["--no-index", "--", "/dev/null", file.path]
            : ["diff"] + plainDiff + (file.staged ? ["--cached"] : []) + ["--", file.path]
        // 1 is `--no-index` saying the two differ.
        guard let result = run(arguments, in: root, limit: bytes), result.cut || result.status <= 1 else { return nil }
        var lines = result.output.split(separator: "\n", omittingEmptySubsequences: false)
        // The last is empty when the output ended with a line's end, and
        // otherwise the part of a line that came before the cut.
        if lines.last == "" || result.cut { lines.removeLast() }
        if lines.contains(where: { $0.hasPrefix("Binary files ") }) { return ["Binary file"] }
        guard let first = lines.firstIndex(where: { $0.hasPrefix("@@") }) else { return [] }
        let rest = lines.count - first - limit
        var shown = lines[first...].prefix(limit).map(String.init)
        if result.cut { shown.append("… more lines") } else if rest > 0 { shown.append("… \(rest) more lines") }
        return shown
    }

    /// What a file's diff depends on, as far as a look at the disk tells:
    /// the file, the index, and the log of where `HEAD` has been, which a
    /// commit, a checkout and a reset each add to. An open diff is taken
    /// again only when one of them changed, not at every look.
    struct DiffStamp: Equatable {
        let file: GitFile
        let onDisk: FileDates?
        let index: FileDates?
        let head: FileDates?
    }

    static func diffStamp(of file: GitFile, in state: GitState) -> DiffStamp {
        DiffStamp(
            file: file,
            onDisk: fileDates((state.root as NSString).appendingPathComponent(file.path)),
            index: fileDates(state.gitFolder + "/index"),
            head: fileDates(state.gitFolder + "/logs/HEAD")
        )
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
        guard let top = top(of: folder) else { return nil }
        let dotGit = (top as NSString).appendingPathComponent(".git")
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder), !isFolder.boolValue,
              let text = fileStart(dotGit, limit: 4096).map({ String(decoding: $0, as: UTF8.self) }) else { return nil }
        return mainFolder(gitFile: text, in: top)
    }

    /// The top folder of the work tree `path` is in, a main folder, a
    /// worktree or a submodule: the nearest folder up from it with a `.git`,
    /// folder or file. Nil when it is in none.
    static func top(of path: String) -> String? {
        var here = (path as NSString).standardizingPath
        while true {
            if FileManager.default.fileExists(atPath: (here as NSString).appendingPathComponent(".git")) { return here }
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
/// branch and its changed files. A file opens to its diff in place. Every
/// other repository its agent changed a file in can be picked instead, from
/// the header.
struct GitPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.openTerminal) private var openTerminal
    let store: WindowState
    /// The terminal's repository first, when it is in one.
    @State private var states: [GitState] = []
    /// The terminal's folder, when it is in no repository.
    @State private var outside: String?
    @State private var loaded = false
    /// Files open to their diff, by `key`.
    @State private var open: Set<String> = []
    @State private var diffs: [String: [String]] = [:]
    /// What each open diff was taken from (`Git.diffStamp`).
    @State private var stamps: [String: Git.DiffStamp] = [:]
    /// How many files of a section are listed, by repository and title,
    /// where it was asked for more than the first `Self.rows`.
    @State private var listed: [String: Int] = [:]
    @State private var choosing = false
    @State private var headerHovered = false
    /// The pull requests the terminal's agent made or named, as the
    /// Outputs reading has them so far: all of them, once it has caught up.
    @State private var pullRequests: [AgentOutput] = []
    /// Its latest, from the end of its conversation (`LatestLog`): shown
    /// at once, however long the conversation, and looked for on its own so
    /// the rest of the tab does not wait for it.
    @State private var latestPullRequests: [AgentOutput] = []
    /// The merged ones among them, by URL in lower case, as far as the
    /// repositories' last fetch tells (`Git.mergedPullRequests(in:)`): not
    /// listed, as there is nothing left to do with them.
    @State private var merged: Set<String> = []
    /// Whether the Outputs reading has read all of the conversation: the
    /// latest pull requests, taken on trust from its end, then show only
    /// if the reading has them too.
    @State private var caughtUp = false

    var body: some View {
        Group {
            if !states.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let outside {
                            Text("\(shortPath(outside)) is not a git repository")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.dim)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .padding(.horizontal, 9)
                                .padding(.bottom, 6)
                        }
                        let picked = store.gitRepository.flatMap { $0.terminal == store.panelTerminal?.id ? $0.root : nil }
                        repository(states.first { picked.map(Outputs.plain) == Outputs.plain($0.root) } ?? states[0])
                    }
                    .padding(8)
                }
            } else if loaded {
                PanelEmpty(symbol: "arrow.triangle.branch", title: "Not a git repository", hint: outside.map { shortPath($0) } ?? "")
            } else {
                Color.clear
            }
        }
        // Follows the terminal in front, and looks again every few seconds
        // while the tab is showing.
        .task(id: store.panelTerminal?.id) {
            caughtUp = false
            while !Task.isCancelled {
                await refresh()
                await Refresh.pause(3, sight: store.sight)
            }
        }
        .task(id: store.panelTerminal?.id) {
            latestPullRequests = []
            while !Task.isCancelled {
                let process = store.panelTerminal?.agentProcess
                let found = await Task.detached {
                    process.map { Outputs.latestPullRequests(agent: $0.agent, pid: $0.pid) } ?? []
                }.value
                guard !Task.isCancelled else { return }
                if found != latestPullRequests { latestPullRequests = found }
                await Refresh.pause(3, sight: store.sight)
            }
        }
    }

    /// The agent's pull requests on a repository, by its remotes on GitHub,
    /// newest first: the latest ones and those the reading has, once each,
    /// but for those merged.
    private func pullRequests(of state: GitState) -> [AgentOutput] {
        var seen: Set<String> = []
        let read = Set(pullRequests.map(\.id))
        let latest = caughtUp ? latestPullRequests.filter { read.contains($0.id) } : latestPullRequests
        let gitHub = state.gitHub
        return (latest + pullRequests)
            .filter { $0.gitHubRepository.map(gitHub.contains) ?? false }
            .filter { !merged.contains($0.target.lowercased()) }
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.at ?? .distantPast, $1.id) > ($1.at ?? .distantPast, $0.id) }
    }

    @ViewBuilder
    private func repository(_ state: GitState) -> some View {
        Group {
            if states.count > 1 {
                selector(state)
            } else {
                GitHeader(state: state)
            }
        }
        // The folder mark over the header, not in it: in the selector it
        // would be a button inside a button.
        .overlay(alignment: .topTrailing) {
            if headerHovered {
                FolderButton(help: "Open in Finder", path: state.root) { openFolder(state.root) }
                    .padding(.top, 4)
                    .padding(.trailing, states.count > 1 ? 25 : 5)
            }
        }
        .onHover { headerHovered = $0 }
        .contextMenu {
            Button("Open in Finder") { openFolder(state.root) }
            Button(TerminalOpener.title) { openTerminal(state.root) }
            Button("Copy Path") { copyText(state.root) }
        }
        // Those of its agent's pull requests that are this repository's.
        ForEach(pullRequests(of: state)) { request in
            OutputRow(output: request, missing: false)
        }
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

    /// The header as a selector: a click lists the repositories to pick from.
    private func selector(_ state: GitState) -> some View {
        Button { choosing.toggle() } label: {
            HStack(alignment: .top, spacing: 4) {
                GitHeader(state: state)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.dim)
                    .padding(.top, 9)
                    .padding(.trailing, 9)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(GitHeaderStyle())
        .help("\(states.count) repositories: the terminal's and those its agent changed")
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            RepositoryChoices(states: states, selected: state.root, close: { choosing = false }) { root in
                if let terminal = store.panelTerminal?.id { store.gitRepository = (terminal, root) }
                choosing = false
            }
        }
    }

    /// A file of a repository, told apart from one at the same path in another.
    nonisolated private static func key(_ file: GitFile, in state: GitState) -> String { state.root + "\n" + file.id }

    private func refresh() async {
        guard let terminal = store.panelTerminal else {
            states = []
            outside = nil
            loaded = true
            return
        }
        let folder = terminal.workingFolder
        let process = terminal.agentProcess
        let wanted = open
        let (taken, from) = (diffs, stamps)
        let (next, shown, marks, requests, landed, done) = await Task.detached {
            () -> ([GitState], [String: [String]], [String: Git.DiffStamp], [AgentOutput], Set<String>, Bool) in
            // The terminal's own repository is looked at while the agent's
            // conversation is read, which the first time can be megabytes:
            // what is in front shows without waiting for the rest.
            var own: GitState?
            var reading: OutputsReading?
            DispatchQueue.concurrentPerform(iterations: 2) { part in
                if part == 0 { own = Git.state(of: folder) } else { reading = process.flatMap { Outputs.read(agent: $0.agent, pid: $0.pid) } }
            }
            let states = Self.repositories(own: own, involved: reading?.repositories ?? [])
            // An open diff is taken again only if what it is of changed.
            var shown: [String: [String]] = [:]
            var marks: [String: Git.DiffStamp] = [:]
            for state in states where !wanted.isEmpty {
                for file in state.staged + state.changes where wanted.contains(Self.key(file, in: state)) {
                    let key = Self.key(file, in: state)
                    let stamp = Git.diffStamp(of: file, in: state)
                    if let lines = taken[key], from[key] == stamp {
                        shown[key] = lines
                        marks[key] = stamp
                    } else if let lines = Git.changes(of: file, in: state.root) {
                        shown[key] = lines
                        marks[key] = stamp
                    } else {
                        // Git gave none: what was shown stays, under no
                        // stamp, so that it is asked for at the next look.
                        shown[key] = taken[key] ?? []
                    }
                }
            }
            let requests = reading?.outputs.filter { $0.kind == .pullRequest } ?? []
            // Which are merged, looked at even with none yet, so that the
            // latest, found apart from this, is never shown merged for a
            // moment. Cheap once read: the log only when a fetch moved it.
            var landed: Set<String> = []
            for state in states where !state.remotes.isEmpty {
                landed.formUnion(Git.mergedPullRequests(in: state.root, remotes: state.remotes))
            }
            return (states, shown, marks, requests, landed, reading.map { !$0.catchingUp } ?? false)
        }.value
        guard !Task.isCancelled else { return }
        loaded = true
        let isOutside = next.first.map { !Outputs.path(folder, isIn: $0.root) } ?? true
        if outside != (isOutside ? folder : nil) { outside = isOutside ? folder : nil }
        if next != states { states = next }
        if shown != diffs { diffs = shown }
        if marks != stamps { stamps = marks }
        if requests != pullRequests { pullRequests = requests }
        if landed != merged { merged = landed }
        if done != caughtUp { caughtUp = done }
    }

    /// The repository `folder` is in, then the others among `involved`
    /// (the ones its agent changed a file in, `OutputsReading.repositories`)
    /// by name, each once. Runs git, so off the main thread.
    nonisolated static func repositories(of folder: String, involved: Set<String>) -> [GitState] {
        repositories(own: Git.state(of: folder), involved: involved)
    }

    /// The same, with the folder's own repository already looked at.
    nonisolated static func repositories(own: GitState?, involved: Set<String>) -> [GitState] {
        var states = own.map { [$0] } ?? []
        let others = involved.sorted { (($0 as NSString).lastPathComponent, $0) < (($1 as NSString).lastPathComponent, $1) }
        for top in others where !states.contains(where: { Outputs.plain($0.root) == Outputs.plain(top) }) {
            if let state = Git.state(of: top), !states.contains(where: { $0.root == state.root }) { states.append(state) }
        }
        return states
    }

    private func toggle(_ file: GitFile, in state: GitState) {
        let key = Self.key(file, in: state)
        if open.remove(key) != nil {
            diffs[key] = nil
            stamps[key] = nil
            return
        }
        open.insert(key)
        Task {
            // The stamp first: a change while git reads is then seen at the next look.
            let (stamp, lines) = await Task.detached { (Git.diffStamp(of: file, in: state), Git.changes(of: file, in: state.root)) }.value
            guard open.contains(key) else { return }
            diffs[key] = lines ?? []
            // Under no stamp when git gave none: asked for at the next look.
            stamps[key] = lines == nil ? nil : stamp
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ files: [GitFile], in state: GitState) -> some View {
        if !files.isEmpty {
            HStack(spacing: 6) {
                Text(title)
                Text("\(files.count)\(state.cut ? "+" : "")").monospacedDigit()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(theme.dim)
            .padding(.horizontal, 9)
            .padding(.top, 12)
            .padding(.bottom, 4)
            // The first of them: a folder of thousands of new files would
            // otherwise be thousands of rows, laid out again at every look.
            let section = state.root + "\n" + title
            let count = Self.listed(of: files.count, asked: listed[section])
            ForEach(files.prefix(count)) { file in
                let key = Self.key(file, in: state)
                GitFileRow(file: file, open: open.contains(key)) { toggle(file, in: state) }
                if open.contains(key), let lines = diffs[key] {
                    GitDiff(lines: lines)
                }
            }
            if count < files.count {
                MoreRow(left: files.count - count) { listed[section] = count + Self.rows * 5 }
            }
        }
    }

    /// The files of a section listed before it is asked for more.
    nonisolated static let rows = 200

    /// How many of a section's `files` are listed: the first `rows`, or as
    /// many as were `asked` for. One or two past that are listed too, as
    /// the row that asks for more would take their place.
    nonisolated static func listed(of files: Int, asked: Int?) -> Int {
        let count = max(asked ?? rows, rows)
        return files - count <= 2 ? files : count
    }
}

/// The Git tab's header as a button: the hover tone of a row, nothing else.
struct GitHeaderStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(hovered || configuration.isPressed ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
            .onHover { hovered = $0 }
    }
}

/// A repository's branch, how far it is ahead and behind, and its folder.
struct GitHeader: View {
    @Environment(\.theme) private var theme
    let state: GitState

    var body: some View {
        // An icon column, then the branch over the folder, as the pull
        // request rows under it are laid out, so the two line up.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.muted)
                .frame(width: 13)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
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
}

/// The repositories the Git tab can show, to pick one: each by its name,
/// branch, folder and how many files changed in it.
struct RepositoryChoices: View {
    @Environment(\.theme) private var theme
    let states: [GitState]
    let selected: String
    /// Closes the list: a terminal opened from it takes the keyboard, which
    /// the list would keep while it is up.
    var close: () -> Void = {}
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(states, id: \.root) { state in
                RepositoryChoice(state: state, selected: state.root == selected, close: close) { pick(state.root) }
            }
        }
        .padding(6)
        .frame(width: 300)
        .background(theme.chrome)
    }
}

struct RepositoryChoice: View {
    @Environment(\.theme) private var theme
    @Environment(\.openTerminal) private var openTerminal
    let state: GitState
    let selected: Bool
    /// Closes the list it is in, once a terminal is opened from it.
    var close: () -> Void = {}
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        let changed = Set((state.staged + state.changes).map(\.path)).count
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.muted)
                .opacity(selected ? 1 : 0)
                .frame(width: 12)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text((state.root as NSString).lastPathComponent)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                    Text(state.branch)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(changed == 0 ? "clean" : "\(changed) changed")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.dim)
                        // The folder mark in its place while the pointer is
                        // on the row, over it so the row keeps its height.
                        .opacity(hovered ? 0 : 1)
                        .overlay(alignment: .trailing) {
                            if hovered {
                                FolderButton(help: "Open in Finder", path: state.root, opened: close) {
                                    openFolder(state.root)
                                }
                                .padding(.trailing, -4)
                            }
                        }
                }
                Text(shortPath(state.root))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(perform: pick)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Open in Finder") { openFolder(state.root) }
            Button(TerminalOpener.title) {
                openTerminal(state.root)
                close()
            }
            Button("Copy Path") { copyText(state.root) }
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

/// The row under a section's first files that lists more of them.
struct MoreRow: View {
    @Environment(\.theme) private var theme
    let left: Int
    let show: () -> Void
    @State private var hovered = false

    var body: some View {
        Text("\(left) more…")
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(theme.muted)
            .padding(.horizontal, 9)
            .padding(.leading, 16)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .onTapGesture(perform: show)
            .onHover { hovered = $0 }
            .help("List more of them")
            .accessibilityAddTraits(.isButton)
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
