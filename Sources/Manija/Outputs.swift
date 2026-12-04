import AppKit
import Foundation
import os
import SwiftUI
import UniformTypeIdentifiers

/// Something an agent's conversation made or pointed at: a pull request it
/// opened, a page it published, a file it changed or read, a link it gave.
struct AgentOutput: Identifiable, Hashable, Sendable {
    enum Kind: Int, CaseIterable, Sendable {
        case pullRequest, artifact, changed, link, read
        /// A folder the agent keeps for itself, as its conversation names
        /// it (Claude Code's scratchpad): not listed, but what it changes
        /// or reads there is its own.
        case workspace

        var title: String {
            switch self {
            case .pullRequest: "Pull requests"
            case .artifact: "Artifacts"
            case .changed: "Changed"
            case .link: "Links"
            case .read: "Read"
            case .workspace: "Workspace"
            }
        }

        var symbol: String {
            switch self {
            case .pullRequest: "arrow.triangle.merge"
            case .artifact: "doc.richtext"
            case .changed: "pencil"
            case .link: "link"
            case .read: "doc.text"
            case .workspace: "folder"
            }
        }

        var isFile: Bool { self == .changed || self == .read }
    }

    let kind: Kind
    /// A URL as written, or a file's full path.
    let target: String
    /// When the conversation last named it, when its line says.
    var at: Date?
    /// What it is called, where the agent was told: an artifact's title.
    var title: String?

    var id: String { "\(kind.rawValue) \(target)" }

    /// The same output found later: its time, and its title unless the
    /// later one has none.
    func merged(with later: AgentOutput) -> AgentOutput {
        var merged = later
        if merged.title == nil { merged.title = title }
        return merged
    }

    // One output by its kind and target; equal only when nothing on show
    // differs, so a new time or title is drawn.
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// A pull request's repository on GitHub, `owner/name` in lower case,
    /// as `Git.gitHubRepositories(in:)` gives a work tree's.
    var gitHubRepository: String? {
        guard kind == .pullRequest, let url = URL(string: target) else { return nil }
        let parts = url.path.split(separator: "/")
        return parts.count >= 2 ? "\(parts[0])/\(parts[1])".lowercased() : nil
    }

    /// A file, by its full path: one given relative to `folder` is made
    /// whole, and `~` is the home folder.
    static func file(_ kind: Kind, _ path: String, in folder: String?, at: Date?) -> AgentOutput? {
        var path = (path as NSString).expandingTildeInPath
        guard !path.isEmpty else { return nil }
        if !path.hasPrefix("/") {
            guard let folder else { return nil }
            path = (folder as NSString).appendingPathComponent(path)
        }
        return AgentOutput(kind: kind, target: (path as NSString).standardizingPath, at: at)
    }

    /// A URL, sorted by what it is: a GitHub pull request, a published
    /// Claude artifact, or any other link. Nil for what is not a web address.
    static func link(_ text: String, at: Date?) -> AgentOutput? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?*_~'"))
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), host.contains(".") || host == "localhost" else { return nil }
        let parts = url.path.split(separator: "/")
        if isSecret(url) { return nil }
        if host == "github.com", parts.count >= 4, parts[2] == "pull", Int(parts[3]) != nil {
            return AgentOutput(kind: .pullRequest, target: "https://github.com/\(parts[0])/\(parts[1])/pull/\(parts[3])", at: at)
        }
        if host == "claude.ai", parts.count >= 2, parts[0] == "artifact" {
            return AgentOutput(kind: .artifact, target: "https://claude.ai/artifact/\(parts[1])", at: at)
        }
        // A site's front page is one link, with its slash or without.
        let target = parts.isEmpty && url.query == nil && url.fragment == nil && trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        return AgentOutput(kind: .link, target: target, at: at)
    }

    /// A sign-in link, or one that carries a token, a code or a signature:
    /// it works as a password while it lasts, and a list is no place for it.
    static func isSecret(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        if path.contains("oauth") || path.hasSuffix("/authorize") || path.contains("/login") || path.contains("/callback") { return true }
        let keys = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { $0.name.lowercased() } ?? []
        return keys.contains { key in
            ["token", "code", "key", "secret", "signature", "sig", "password", "auth", "credential", "session"].contains { key.contains($0) }
        }
    }

    private static let urls = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`()\[\]{}|\\^]+"#)
    /// A link with the words it is given in Markdown: `[words](url)`.
    private static let titled = try! NSRegularExpression(pattern: #"\[([^\[\]\n]+)\]\((https?://[^\s()]+)\)"#)

    /// Every web address in a piece of text. A link other than a pull
    /// request or an artifact takes as its title the words the text gives it
    /// in Markdown, else the one `known` has for its target.
    static func links(in text: String, at: Date?, known: (String) -> String? = { _ in nil }) -> [AgentOutput] {
        guard text.contains("http") else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var named: [String: String] = [:]
        if text.contains("](") {
            for match in titled.matches(in: text, range: range) {
                guard let words = Range(match.range(at: 1), in: text), let url = Range(match.range(at: 2), in: text),
                      let target = link(String(text[url]), at: at)?.target, let title = title(String(text[words]))
                else { continue }
                named[target] = title
            }
        }
        return urls.matches(in: text, range: range).compactMap { match in
            guard var output = Range(match.range, in: text).flatMap({ link(String(text[$0]), at: at) }) else { return nil }
            if output.kind == .link { output.title = named[output.target] ?? known(output.target) }
            return output
        }
    }

    /// Words given to a link, as a title: without Markdown's marks around
    /// them. Nil for words that say nothing about it: no letter in them, a
    /// web address, or only that it is a link ("here", "this link").
    static func title(_ words: String) -> String? {
        let title = words.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*_`~")))
        guard title.contains(where: \.isLetter), !title.contains("://"), !vague.contains(title.lowercased()) else { return nil }
        return title
    }

    private static let vague: Set<String> = ["here", "link", "this", "this link", "the link", "click here", "source", "page", "url"]

    /// Whether a link's path and query read as words to a person, not as
    /// ids a machine made: `/docs/en/setup`, not `/itm/186398273026` or
    /// `/12398798asf-ashfkaskhjf`. A link that does not is shown by its title.
    static func isReadable(_ url: URL) -> Bool {
        let split = { (text: String) in text.split { !$0.isLetter && !$0.isNumber } }
        var words = split(url.path)
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { words += split(item.value ?? "") }
        return !words.contains(where: isMachineMade)
    }

    /// A word of a path that is an id: a long number (a year is not), a
    /// mix of letters and several digits (`model35030`, `BLCK0006`; `ts185`
    /// is short enough to be a name), letters with hardly a vowel among
    /// them (`ashfkaskhjf`), or anything very long (a token).
    static func isMachineMade(_ word: Substring) -> Bool {
        let digits = word.filter(\.isNumber).count
        let letters = word.count - digits
        if word.count >= 24 { return true }
        if letters == 0 { return digits >= 5 }
        if digits >= 3, word.count >= 6 { return true }
        let vowels = word.lowercased().filter { "aeiouy".contains($0) }.count
        return digits == 0 && letters >= 8 && Double(vowels) < Double(letters) * 0.2
    }
}

/// How one agent's outputs are read from what it keeps on disk. Supporting
/// another agent is one more of these in `OutputsSpec.all`: its session is
/// found as for resuming it (`ResumeSpec.file`), and the reading itself
/// (`OutputLog`) is the same for every agent that writes its conversation
/// as JSON lines, one appended after another.
struct OutputsSpec {
    /// Files besides the session's own that belong to the conversation:
    /// its sub-agents', for an agent that keeps them apart.
    var more: (_ file: String) -> [String] = { _ in [] }
    /// Text a line has to hold to be parsed at all: most lines are tool
    /// output, and parsing them for nothing is what would make this slow.
    var markers: [String]
    /// The outputs in one line, parsed. `memory` is kept from line to line
    /// of one file, for what a line means only with an earlier one: which
    /// tool a result is of, say.
    var outputs: (_ line: [String: Any], _ memory: inout [String: String]) -> [AgentOutput]
    /// Text a line can hold to be parsed after all, by what `memory` says
    /// is awaited: the ids of tool calls whose results matter, results with
    /// none of the markers in them.
    var awaited: (_ memory: [String: String]) -> [String] = { _ in [] }
    /// Keys `memory` can do without first, when it grows too big: what is
    /// known about pages, before the tool calls it waits on.
    var expendable: [String] = []
    /// Text of a record the agent writes again on later turns, so the
    /// latest one is near the end of the file, and what `latest` makes of
    /// it can be had without reading the rest (`LatestLog`): Claude Code's
    /// `pr-link`, its pull request. Nil when it keeps none.
    var recurring: String?
    /// The outputs in one such record. Taken on trust, as a first look: the
    /// whole reading, by `outputs`, may not find them.
    var latest: (_ line: [String: Any]) -> [AgentOutput] = { _ in [] }
    /// Folders of the agent's own in its configuration folder `root`, or
    /// beside its session `file`, that its files there are shown by, as
    /// they are by a workspace: Claude Code's memory and plans.
    var folders: (_ file: String, _ root: String) -> [String] = { _, _ in [] }

    static let all: [Agent: OutputsSpec] = [
        .claudeCode: OutputsSpec(more: ClaudeOutputs.subAgents, markers: ClaudeOutputs.markers,
                                 outputs: { ClaudeOutputs.outputs($0, memory: &$1) }, awaited: ClaudeOutputs.awaited,
                                 expendable: [ClaudeOutputs.knownTitle, ClaudeOutputs.quoted], recurring: #""type":"pr-link""#,
                                 latest: ClaudeOutputs.latest,
                                 folders: ClaudeOutputs.folders),
    ]
}

/// What the Outputs tab shows for one agent.
struct OutputsReading: Equatable, Sendable {
    /// Newest first.
    var outputs: [AgentOutput] = []
    /// Not all of the conversation has been read yet: a long one is read a
    /// piece at a time, so as to hold nothing else up.
    var catchingUp = false
    /// The files among them that are no longer there.
    var missing: Set<String> = []
    /// Code it changed in a repository, left out of `outputs`: how many
    /// files, by the work tree's top folder. The Git tab shows them.
    var code: [String: Int] = [:]
    /// Every work tree it changed a file in that git does not ignore, code
    /// or not, by its top folder: the repositories the Git tab shows for it.
    var repositories: Set<String> = []
    /// The files among `outputs` that are the agent's own, each with the
    /// folder of its own it is in: its configuration folder, where Claude
    /// Code keeps plans and memory, or a workspace its conversation names.
    var own: [String: String] = [:]
}

enum Outputs {
    /// Whether an agent's outputs are read at all.
    static func supported(_ agent: Agent) -> Bool { OutputsSpec.all[agent] != nil }

    /// What the agent running as `pid` has made and pointed at, in its
    /// current conversation; nil when its outputs are not read. Files and
    /// processes only, so it can run off the main thread.
    static func read(agent: Agent, pid: pid_t) -> OutputsReading? {
        guard let spec = OutputsSpec.all[agent] else { return nil }
        guard let session = AgentResume.current(agent: agent, pid: pid), let file = session.file else { return OutputsReading() }
        return read([file] + spec.more(file), spec: spec, own: spec.folders(file, session.root) + [session.root])
    }

    /// The pull requests of the agent running as `pid` that its
    /// conversation keeps writing again, its latest among them, newest
    /// first: from the end of its file, without reading the rest
    /// (`LatestLog`). Empty when it keeps none, or its outputs are not read.
    static func latestPullRequests(agent: Agent, pid: pid_t) -> [AgentOutput] {
        guard let spec = OutputsSpec.all[agent], spec.recurring != nil,
              let file = AgentResume.current(agent: agent, pid: pid)?.file else { return [] }
        return LatestLog.shared.read(file, spec: spec)
            .filter { $0.kind == .pullRequest }
            .sorted { ($0.at ?? .distantPast, $1.id) > ($1.at ?? .distantPast, $0.id) }
    }

    /// The outputs in a conversation's files, newest first. `own`: folders
    /// that are the agent's, besides the workspaces its conversation names;
    /// a file in two of them goes by the deeper.
    static func read(_ files: [String], spec: OutputsSpec, own: [String] = []) -> OutputsReading {
        var reading = OutputsReading()
        var budget = OutputLog.budget
        var found: [String: AgentOutput] = [:]
        for file in files {
            let (outputs, done) = OutputLog.shared.read(file, spec: spec, budget: &budget)
            if !done { reading.catchingUp = true }
            for output in outputs {
                guard let old = found[output.id] else { found[output.id] = output; continue }
                found[output.id] = (old.at ?? .distantPast) <= (output.at ?? .distantPast) ? old.merged(with: output) : output.merged(with: old)
            }
        }
        // The agent's own: in its configuration folder, or in a workspace;
        // by the deepest it is in, its memory before the folder that holds it.
        let folders = own + found.values.filter { $0.kind == .workspace }.map(\.target)
        for output in found.values where output.kind.isFile {
            if let folder = folders.filter({ Self.path(output.target, isIn: $0) }).max(by: { plain($0).count < plain($1).count }) {
                reading.own[output.target] = folder
            }
        }
        // A file both changed and read is listed once, as changed.
        let changed = Set(found.values.filter { $0.kind == .changed }.map(\.target))
        // Code changed in a repository is the Git tab's to show.
        let places = CodeChanges.workTrees(of: changed.filter { reading.own[$0] == nil })
        reading.repositories = Set(places.values)
        let code = places.filter { CodeChanges.isCode($0.key) }
        for top in code.values { reading.code[top, default: 0] += 1 }
        reading.outputs = found.values
            .filter { $0.kind != .workspace }
            .filter { !($0.kind == .read && changed.contains($0.target)) }
            .filter { !($0.kind == .changed && code[$0.target] != nil) }
            .sorted { ($0.at ?? .distantPast, $1.id) > ($1.at ?? .distantPast, $0.id) }
        reading.missing = Set(reading.outputs.filter { $0.kind.isFile && !FileManager.default.fileExists(atPath: $0.target) }.map(\.target))
        return reading
    }

    /// Whether `path` is `folder` or in it, `/tmp` and `/private/tmp` (and
    /// `/var`) taken for the one place they are.
    static func path(_ path: String, isIn folder: String) -> Bool {
        let (path, folder) = (plain(path), plain(folder))
        return path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// A path in `/private/tmp` or `/private/var` as `/tmp` or `/var`.
    static func plain(_ path: String) -> String {
        path.hasPrefix("/private/tmp/") || path.hasPrefix("/private/var/") || path == "/private/tmp" || path == "/private/var"
            ? String(path.dropFirst(8)) : path
    }
}

/// Which files an agent changed are code in a repository, as opposed to
/// what it made for the person to look at. Code is what the Git tab lists:
/// a file in a work tree that git does not ignore, of a type that is not
/// content. A Markdown file, a picture or a PDF in a repository is content
/// and stays an output; so does anything git ignores (build output, a
/// scratch folder) or that is in no repository at all.
enum CodeChanges {
    /// Prose formats the system has no type for, as GitHub's Linguist
    /// names them prose.
    private static let prose: Set<String> = ["mdx", "rst", "adoc", "asciidoc", "org", "textile", "rdoc", "pod"]

    /// The kinds of file a person reads, looks at or opens in another app.
    private static let content: [UTType] = [
        .plainText, .rtf, .image, .audiovisualContent, .pdf, .spreadsheet, .presentation,
        UTType("public.composite-content") ?? .pdf, .threeDContent, .archive,
    ]

    /// Whether a file is code by its name: its extension has a source-code
    /// type, or a type that is not content. One with no type the system
    /// knows is code too, as is one with no extension (`Makefile`).
    static func isCode(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return true }
        if prose.contains(ext) { return false }
        // Asked first, as one extension can name two types: `.ts` is
        // TypeScript, or by default an MPEG transport stream.
        if let source = UTType(filenameExtension: ext, conformingTo: .sourceCode), !source.isDynamic { return true }
        guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return true }
        return !content.contains { type.conforms(to: $0) }
    }

    /// Where each file is, kept once found: git is asked about a file once.
    private static let known = OSAllocatedUnfairLock(initialState: [String: String?]())

    /// The code among `paths`, each with its work tree's top folder.
    /// Files git could not be asked about are not counted as code.
    static func repositories(of paths: [String]) -> [String: String] {
        workTrees(of: paths.filter(isCode))
    }

    /// The files among `paths` in a work tree that git does not ignore,
    /// code or not, each with its work tree's top folder: what `git status`
    /// there can show. Files git could not be asked about are left out.
    static func workTrees(of paths: [String]) -> [String: String] {
        var found: [String: String] = [:]
        var asking: [String: [String]] = [:]
        let kept = known.withLockUnchecked { $0 }
        for path in paths {
            if let place = kept[path] {
                if let top = place { found[path] = top }
            } else if let top = Worktree.top(of: (path as NSString).deletingLastPathComponent) {
                asking[top, default: []].append(path)
            } else {
                known.withLockUnchecked { $0[path] = .some(nil) }
            }
        }
        for (top, batch) in asking {
            let inside = batch.map { String($0.dropFirst(top.count + 1)) }
            guard let ignored = Git.ignored(inside, in: top) else { continue }
            known.withLockUnchecked { known in
                if known.count > 4096 { known.removeAll() }
                for (path, relative) in zip(batch, inside) { known[path] = ignored.contains(relative) ? .some(nil) : .some(top) }
            }
            for (path, relative) in zip(batch, inside) where !ignored.contains(relative) { found[path] = top }
        }
        return found
    }
}

/// Reads JSON-lines conversations from where it last stopped, keeping what
/// it found in each: a file is only ever appended to, so each line is
/// parsed once however often the tab looks.
final class OutputLog: @unchecked Sendable {
    static let shared = OutputLog()
    /// The most read in one look, across a conversation's files. A long
    /// conversation, tens of megabytes, takes a few looks to catch up.
    static let budget = 8 << 20
    /// The most of each kind kept per file.
    static let kept = 400

    private struct Progress {
        var offset: UInt64 = 0
        /// A line not yet ended when the file was last read.
        var carry = Data()
        var found: [String: AgentOutput] = [:]
        var memory: [String: String] = [:]
    }

    private let progress = OSAllocatedUnfairLock(initialState: [String: Progress]())

    /// The outputs in `path` so far, and whether all of it has been read.
    func read(_ path: String, spec: OutputsSpec, budget: inout Int) -> (outputs: [AgentOutput], done: Bool) {
        var state = progress.withLockUnchecked { $0[path] } ?? Progress()
        guard let handle = FileHandle(forReadingAtPath: path) else { return ([], true) }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        // Smaller than where it stopped: written again from the start.
        if size < state.offset { state = Progress() }
        if size > state.offset, budget > 0 {
            try? handle.seek(toOffset: state.offset)
            let chunk = (try? handle.read(upToCount: min(budget, Int(size - state.offset)))) ?? Data()
            budget -= chunk.count
            state.offset += UInt64(chunk.count)
            var data = state.carry
            data.append(chunk)
            let markers = spec.markers.map { Data($0.utf8) }
            var awaited = spec.awaited(state.memory).map { Data($0.utf8) }
            var start = data.startIndex
            while let end = data[start...].firstIndex(of: UInt8(ascii: "\n")) {
                let line = data[start ..< end]
                start = end + 1
                guard (markers + awaited).contains(where: { line.range(of: $0) != nil }),
                      let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                for output in spec.outputs(object, &state.memory) { Self.keep(output, in: &state.found) }
                // Bounded: what it can do without goes first, then the rest.
                if state.memory.count > 1024 {
                    state.memory = state.memory.filter { key, _ in !spec.expendable.contains { key.hasPrefix($0) } }
                }
                if state.memory.count > 1024 { state.memory.removeAll() }
                awaited = spec.awaited(state.memory).map { Data($0.utf8) }
            }
            state.carry = Data(data[start...])
        }
        let done = state.offset >= size
        let found = Array(state.found.values)
        progress.withLockUnchecked { all in
            if all.count > 64 { all.removeAll() }
            all[path] = state
        }
        return (found, done)
    }

    private static func keep(_ output: AgentOutput, in found: inout [String: AgentOutput]) {
        if let old = found[output.id] {
            found[output.id] = (old.at ?? .distantPast) > (output.at ?? .distantPast) ? output.merged(with: old) : old.merged(with: output)
            return
        }
        found[output.id] = output
        let same = found.values.filter { $0.kind == output.kind }
        guard same.count > kept, let oldest = same.min(by: { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }) else { return }
        found[oldest.id] = nil
    }

    /// Forgets every file, for the tests.
    func reset() { progress.withLockUnchecked { $0.removeAll() } }
}

/// The records a conversation writes again and again (`OutputsSpec.recurring`),
/// read from the end of its file: the first time back from the end until
/// one is found, at most `reach`, and after that only what was added. So
/// the Git tab has the latest pull request at once, however long the
/// conversation, without the reading the Outputs tab does.
final class LatestLog: @unchecked Sendable {
    static let shared = LatestLog()
    /// The most read back from the end, the first time.
    static let reach = 4 << 20
    /// Read back this much at a time, until a record is in it.
    static let step = 256 << 10

    private struct Progress {
        var offset: UInt64 = 0
        /// A line not yet ended when the file was last read.
        var carry = Data()
        var found: [String: AgentOutput] = [:]
    }

    private let progress = OSAllocatedUnfairLock(initialState: [String: Progress]())

    func read(_ path: String, spec: OutputsSpec) -> [AgentOutput] {
        guard let recurring = spec.recurring, let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let marker = Data(recurring.utf8)
        let size = (try? handle.seekToEnd()) ?? 0
        var state = progress.withLockUnchecked { $0[path] }
        // Smaller than where it stopped: written again from the start.
        if let known = state, size < known.offset { state = nil }
        var data: Data
        if var known = state {
            guard size > known.offset else { return Array(known.found.values) }
            try? handle.seek(toOffset: known.offset)
            data = known.carry
            data.append((try? handle.read(upToCount: Int(size - known.offset))) ?? Data())
            known.offset = size
            state = known
        } else {
            // Back from the end a step at a time, until a whole line read
            // holds a record. Begun inside a line, that part is not one.
            var start = size
            var read = Data()
            data = Data()
            while start > 0, size - start < UInt64(Self.reach), data.range(of: marker) == nil {
                let from = start - min(UInt64(Self.step), start)
                try? handle.seek(toOffset: from)
                var chunk = (try? handle.read(upToCount: Int(start - from))) ?? Data()
                chunk.append(read)
                read = chunk
                start = from
                data = start == 0 ? read : read.firstIndex(of: UInt8(ascii: "\n")).map { Data(read[($0 + 1)...]) } ?? Data()
            }
            state = Progress(offset: size)
        }
        guard var state else { return [] }
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: UInt8(ascii: "\n")) {
            let line = data[start ..< end]
            start = end + 1
            guard line.range(of: marker) != nil,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            for output in spec.latest(object) {
                state.found[output.id] = state.found[output.id].map { $0.merged(with: output) } ?? output
            }
        }
        state.carry = Data(data[start...])
        let found = Array(state.found.values)
        progress.withLockUnchecked { all in
            if all.count > 64 { all.removeAll() }
            all[path] = state
        }
        return found
    }

    /// Forgets every file, for the tests.
    func reset() { progress.withLockUnchecked { $0.removeAll() } }
}

/// Claude Code's conversation, `projects/<folder>/<session>.jsonl`, and its
/// sub-agents', `<session>/subagents/agent-<id>.jsonl`. Every line is an
/// object with a `type`, the folder it was said in (`cwd`) and when
/// (`timestamp`).
enum ClaudeOutputs {
    /// Its memory, beside the session's file in the project's folder
    /// (`projects/<folder>/memory`), and its plans (`plans`). Not named in
    /// the conversation, as its scratchpad is: these are where Claude Code
    /// keeps them unless its settings move them.
    static func folders(_ file: String, root: String) -> [String] {
        [(file as NSString).deletingLastPathComponent + "/memory", root + "/plans"]
    }

    /// `<session>.jsonl`'s sub-agents, in `<session>/subagents`.
    static func subAgents(of file: String) -> [String] {
        let folder = String(file.dropLast(6)) + "/subagents"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasPrefix("agent-") && $0.hasSuffix(".jsonl") }.sorted().map { "\(folder)/\($0)" }
    }

    static let markers = [
        #""type":"assistant""#, #""structuredPatch""#, #""searchCount""#,
        #""bashEditDiff""#, #""gitOperation":{"pr""#, "claude.ai/artifact/", #""scratchpadDirectory""#,
    ]

    private static let dates: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    /// Whether a tool call publishes an artifact, and so its result's
    /// `claude.ai/artifact/` link is one it made: Claude Code's own tool
    /// with a publishing `action`, or an artifacts MCP server's publishing
    /// and editing tools. A link in any other result is only mentioned
    /// there: a command's output, or the templates a guide lists.
    static func publishes(_ tool: String, action: String? = nil) -> Bool {
        let making = { (name: String) in ["publish", "edit", "create", "update"].contains { name.hasPrefix($0) } }
        if tool == "Artifact" { return action.map(making) ?? false }
        let parts = tool.components(separatedBy: "__")
        guard parts.count >= 3, parts[0] == "mcp", parts[1].lowercased().contains("artifact"), let name = parts.last else { return false }
        return making(name)
    }

    /// What a page's title is kept under in `memory`, before its address:
    /// the latest the agent gave it, else a web search's. A tool call is
    /// kept under its id.
    static let knownTitle = "title "
    /// The ids of tool calls that read other conversations, a line each.
    static let quoting = "quoting"
    /// A link read in another conversation, before its address: one the
    /// agent then writes is that conversation's, not its own.
    static let quoted = "quoted "

    /// The pull request a `pr-link` record names: the first look at the
    /// latest, from the end of the file.
    static func latest(_ line: [String: Any]) -> [AgentOutput] {
        guard line["type"] as? String == "pr-link", let url = line["prUrl"] as? String else { return [] }
        let at = (line["timestamp"] as? String).flatMap(dates.date(from:))
        return AgentOutput.link(url, at: at).map { [$0] } ?? []
    }

    /// The pull request a command made, merged or changed, as Claude Code
    /// read it off the command's output (`gitOperation`). One it says was
    /// made is believed only when it is the one pull request whose address
    /// that output holds, as `gh pr create` prints it: Claude Code also
    /// takes one from a command that only mentions `gh pr create` and prints
    /// other pull requests' addresses, such as one reading conversations.
    static func pullRequest(_ result: [String: Any], at: Date?) -> AgentOutput? {
        guard let operation = (result["gitOperation"] as? [String: Any])?["pr"] as? [String: Any],
              let url = operation["url"] as? String, let pull = AgentOutput.link(url, at: at), pull.kind == .pullRequest
        else { return nil }
        if operation["action"] as? String == "created" {
            let printed = Set(AgentOutput.links(in: result["stdout"] as? String ?? "", at: nil).filter { $0.kind == .pullRequest }.map(\.target))
            guard printed == [pull.target] else { return nil }
        }
        return pull
    }

    /// The results `outputs` waits for that may hold none of the markers.
    static func awaited(_ memory: [String: String]) -> [String] {
        memory[quoting].map { $0.split(separator: "\n").map { #""tool_use_id":""# + $0 } } ?? []
    }

    /// Whether a tool call reads the conversations an agent keeps, its own
    /// earlier ones or another session's: a command, a path or a pattern
    /// that names Claude Code's folder for them (`.claude.../projects` or
    /// `/sessions`, with any suffix a second account's folder has) or its
    /// files (`.jsonl` there). What it reads there was said elsewhere. Not
    /// what it writes (a file's or a page's text is not looked in), nor
    /// what it keeps there of its own: a long result saved aside
    /// (`tool-results`), its memory, a worktree of a repository's own
    /// `.claude` folder.
    static func readsConversations(_ input: [String: Any]) -> Bool {
        ["command", "file_path", "path", "pattern", "glob"].contains { key in
            guard let text = input[key] as? String else { return false }
            return text.components(separatedBy: "/.claude").dropFirst().contains { rest in
                !["/tool-results", "/memory/", "/worktrees/"].contains(where: rest.contains)
                    && (rest.contains("/projects") || rest.contains("/sessions") || rest.contains(".jsonl"))
            }
        }
    }

    static func outputs(_ line: [String: Any], memory: inout [String: String]) -> [AgentOutput] {
        let at = (line["timestamp"] as? String).flatMap(dates.date(from:))
        let folder = line["cwd"] as? String
        switch line["type"] as? String {
        case "pr-link":
            // Claude Code writes it from what it made of a command's output
            // (`gitOperation`, below), and keeps writing it every turn, a
            // wrong one included. That result is the one believed here.
            return []
        case "attachment":
            // The folder it was given for its own files.
            guard let attachment = line["attachment"] as? [String: Any], attachment["type"] as? String == "environment",
                  let folder = (attachment["snapshot"] as? [String: Any])?["scratchpadDirectory"] as? String
            else { return [] }
            return AgentOutput.file(.workspace, folder, in: nil, at: at).map { [$0] } ?? []
        case "assistant":
            // What it read and fetched, and the links in what it said.
            let content = (line["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return content.flatMap { part -> [AgentOutput] in
                switch part["type"] as? String {
                case "text":
                    // Not those it only repeats from another conversation. A
                    // title it gives is kept for its later bare mentions.
                    let links = AgentOutput.links(in: part["text"] as? String ?? "", at: at) { memory[knownTitle + $0] }
                        .filter { memory[quoted + $0.target] == nil }
                    for link in links { if let title = link.title { memory[knownTitle + link.target] = title } }
                    return links
                case "tool_use":
                    let input = part["input"] as? [String: Any] ?? [:]
                    if let id = part["id"] as? String, let name = part["name"] as? String, publishes(name, action: input["action"] as? String) {
                        memory[id] = name
                    }
                    if let id = part["id"] as? String, memory[id] == nil, readsConversations(input) {
                        memory[quoting] = (memory[quoting].map { $0 + "\n" } ?? "") + id
                    }
                    switch part["name"] as? String {
                    case "Read": return (input["file_path"] as? String).flatMap { AgentOutput.file(.read, $0, in: folder, at: at) }.map { [$0] } ?? []
                    case "WebFetch": return (input["url"] as? String).flatMap { AgentOutput.link($0, at: at) }.map { [$0] } ?? []
                    default: return []
                    }
                default:
                    return []
                }
            }
        case "user":
            // What its tools did: files written, a pull request made, a page
            // published. Taken from results, so a refused write is not one.
            var found: [AgentOutput] = []
            // A result of reading other conversations: what is in it is
            // theirs, a pull request Claude Code took from it included.
            let results = (line["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            let waiting = memory[quoting]?.split(separator: "\n").map(String.init) ?? []
            let quotes = results.contains { ($0["tool_use_id"] as? String).map(waiting.contains) ?? false }
            if !quotes, let result = line["toolUseResult"] as? [String: Any] {
                if result["structuredPatch"] != nil, let path = result["filePath"] as? String,
                   let file = AgentOutput.file(.changed, path, in: folder, at: at) { found.append(file) }
                for changed in (result["bashEditDiff"] as? [String: Any])?["files"] as? [[String: Any]] ?? [] {
                    if let path = changed["filePath"] as? String, let file = AgentOutput.file(.changed, path, in: folder, at: at) {
                        found.append(file)
                    }
                }
                if let pull = pullRequest(result, at: at) { found.append(pull) }
                // A web search's hits, each with the page's title: kept for
                // when the agent gives one of them without words of its own.
                if result["searchCount"] != nil {
                    for case let group as [String: Any] in result["results"] as? [Any] ?? [] {
                        for case let hit as [String: Any] in group["content"] as? [Any] ?? [] {
                            guard let url = hit["url"] as? String, let target = AgentOutput.link(url, at: nil)?.target,
                                  let title = (hit["title"] as? String).flatMap(AgentOutput.title) else { continue }
                            if memory[knownTitle + target] == nil { memory[knownTitle + target] = title }
                        }
                    }
                }
            }
            for part in results where part["type"] as? String == "tool_result" {
                guard let id = part["tool_use_id"] as? String else { continue }
                let textsOf = { (part["content"] as? String).map { [$0] } ?? ((part["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []) }
                // Read from other conversations: its links are theirs.
                if let waiting = memory[quoting]?.split(separator: "\n").map(String.init), waiting.contains(id) {
                    let rest = waiting.filter { $0 != id }
                    memory[quoting] = rest.isEmpty ? nil : rest.joined(separator: "\n")
                    for link in AgentOutput.links(in: textsOf().joined(separator: "\n"), at: nil) { memory[quoted + link.target] = "" }
                    continue
                }
                guard memory.removeValue(forKey: id) != nil else { continue }
                let texts = textsOf()
                let text = texts.joined(separator: "\n")
                // What it published, with its title, as the conversation has
                // it (nothing is asked of the network): Claude Code's tool
                // says so in its result, an artifacts MCP server in a part of
                // its answer that is JSON. Failing both, the links in it.
                let said = ([line["toolUseResult"] as? [String: Any]]
                            + texts.map { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }).compactMap { $0 }
                if let published = said.first(where: { $0["url"] is String }),
                   var artifact = AgentOutput.link(published["url"] as! String, at: at), artifact.kind == .artifact {
                    artifact.title = (published["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    found.append(artifact)
                    continue
                }
                guard text.contains("claude.ai/artifact/") else { continue }
                found += AgentOutput.links(in: text, at: at).filter { $0.kind == .artifact }
            }
            return found
        default:
            return []
        }
    }
}

// MARK: - Panel

/// The Outputs tab: what the agent in the terminal that has the keyboard
/// made and pointed at in its conversation. A link opens in the browser; a
/// file opens, or its folder does. Read every 2 seconds while it is showing.
struct OutputsPanel: View {
    let store: WindowState
    @State private var reading: OutputsReading?
    @State private var agent: Agent?
    @State private var loaded = false
    @State private var expanded: Set<AgentOutput.Kind> = []
    @State private var toggled: Set<String> = []
    /// The work tree the Git tab shows for the same terminal.
    @State private var repository: String?
    /// The merged pull requests among the outputs, by URL in lower case:
    /// not listed, as there is nothing left to do with them.
    @State private var merged: Set<String> = []

    var body: some View {
        let folder = store.activeSpace?.activeTerminal?.workingFolder
        Group {
            if let agent, !Outputs.supported(agent) {
                PanelEmpty(symbol: "tray", title: "Not read for \(agent.name)",
                           hint: "Outputs are read for Claude Code so far.")
            } else if let agent, let reading {
                OutputsList(agent: agent, reading: Self.unmerged(reading, merged), folder: folder, repository: repository,
                            expanded: $expanded, toggled: $toggled, showGit: { root in
                                if let terminal = store.activeSpace?.activeTerminalID { store.gitRepository = (terminal, root) }
                                store.panelTab = .git
                            })
            } else if loaded, agent == nil {
                PanelEmpty(symbol: "tray", title: "No agent here",
                           hint: "What the agent in the terminal you are in makes and opens shows up here.")
            } else {
                Color.clear
            }
        }
        .task(id: store.activeSpace?.activeTerminalID) {
            reading = nil
            expanded = []
            toggled = []
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// The reading without the pull requests among `merged`.
    static func unmerged(_ reading: OutputsReading, _ merged: Set<String>) -> OutputsReading {
        guard !merged.isEmpty else { return reading }
        var shown = reading
        shown.outputs.removeAll { $0.kind == .pullRequest && merged.contains($0.target.lowercased()) }
        return shown
    }

    private func refresh() async {
        let process = store.activeSpace?.activeTerminal?.agentProcess
        let folder = store.activeSpace?.activeTerminal?.workingFolder
        let (next, top, landed) = await Task.detached { () -> (OutputsReading?, String?, Set<String>) in
            let reading = process.flatMap { Outputs.read(agent: $0.agent, pid: $0.pid) }
            let top = folder.flatMap(Worktree.top(of:))
            // Which pull requests are merged, from the repositories the Git
            // tab shows: the terminal's and those the agent changed.
            var landed: Set<String> = []
            if let reading, reading.outputs.contains(where: { $0.kind == .pullRequest }) {
                for root in Set([top].compactMap { $0 }).union(reading.repositories) {
                    landed.formUnion(Git.mergedPullRequests(in: root))
                }
            }
            return (reading, top, landed)
        }.value
        guard !Task.isCancelled else { return }
        loaded = true
        if repository != top { repository = top }
        if merged != landed { merged = landed }
        if agent != process?.agent { agent = process?.agent }
        if next != reading { reading = next }
    }
}

/// One agent's outputs, a section per kind, newest first.
struct OutputsList: View {
    @Environment(\.theme) private var theme
    let agent: Agent
    let reading: OutputsReading
    /// Where the agent works: a file in it is shown by where it is in there.
    var folder: String?
    /// The work tree the Git tab shows, whose code it can be sent to.
    var repository: String?
    /// Sections showing all their rows, not the first few.
    @Binding var expanded: Set<AgentOutput.Kind>
    /// Sections the other way from how they start: closed for most, open
    /// for Read and Agent. Keyed by their titles.
    @Binding var toggled: Set<String>
    /// Has the Git tab show a repository, by its top folder.
    var showGit: (String) -> Void = { _ in }
    /// Off only to draw it whole, for a picture of it.
    var scrolls = true

    /// Rows shown of a section before "Show all".
    static let folded = 5

    var body: some View {
        if reading.outputs.isEmpty, reading.code.isEmpty {
            PanelEmpty(symbol: "tray", title: reading.catchingUp ? "Reading the conversation…" : "Nothing yet",
                       hint: "Pull requests, published pages, files and links from \(agent.name)'s conversation show up here.")
        } else if scrolls {
            ScrollView { content }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ForEach([AgentOutput.Kind.pullRequest, .artifact, .changed, .link], id: \.self) { kind in
                section(kind)
            }
            if !reading.code.isEmpty {
                // A repository each, the Git tab's first, the others by name.
                let tops = reading.code.keys.sorted {
                    ($0 == repository ? 0 : 1, CodeRow.name($0, among: []), $0) < ($1 == repository ? 0 : 1, CodeRow.name($1, among: []), $1)
                }
                folding("Code", tops.count, open: true) {
                    ForEach(tops, id: \.self) { top in
                        CodeRow(top: top, name: CodeRow.name(top, among: tops), count: reading.code[top] ?? 0) { showGit(top) }
                    }
                }
            }
            // What it read of everyone else's, mostly the code it worked on,
            // now and then a file someone gave it; then its own files, which
            // it changed or read. Both closed until opened.
            fold(AgentOutput.Kind.read.title, reading.outputs.filter { $0.kind == .read && reading.own[$0.target] == nil })
            fold("Agent", reading.outputs.filter { $0.kind.isFile && reading.own[$0.target] != nil })
        }
        .padding(8)
    }

    /// A group closed under its heading until opened, then shown whole.
    @ViewBuilder
    private func fold(_ title: String, _ all: [AgentOutput]) -> some View {
        if !all.isEmpty {
            folding(title, all.count, open: false) {
                ForEach(all) { output in
                    // An own file by where it is in its folder: `scratchpad`, `.claude/plans`.
                    OutputRow(output: output, missing: reading.missing.contains(output.target), folder: reading.own[output.target] ?? folder)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            AgentBadge(agent: agent, symbol: "sparkles", text: agent.name)
            Text("this conversation")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.dim)
            Spacer(minLength: 4)
            if reading.catchingUp {
                ProgressView().controlSize(.mini)
                    .help("Still reading the start of a long conversation")
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    /// A section under a heading that opens and closes it. `open`: how it
    /// starts, until its heading is clicked.
    @ViewBuilder
    private func folding(_ title: String, _ count: Int, open byDefault: Bool,
                         @ViewBuilder rows: () -> some View) -> some View {
        let open = toggled.contains(title) != byDefault
        FoldHeading(title: title, count: count, open: open) {
            if toggled.contains(title) { toggled.remove(title) } else { toggled.insert(title) }
        }
        if open { rows() }
    }

    @ViewBuilder
    private func section(_ kind: AgentOutput.Kind) -> some View {
        let all = reading.outputs.filter { $0.kind == kind && reading.own[$0.target] == nil }
        if !all.isEmpty {
            folding(kind.title, all.count, open: true) {
                let shown = expanded.contains(kind) ? all : Array(all.prefix(Self.folded))
                ForEach(shown) { output in
                    OutputRow(output: output, missing: reading.missing.contains(output.target), folder: folder)
                }
                if all.count > Self.folded {
                    Button(expanded.contains(kind) ? "Show fewer" : "Show all \(all.count)") {
                        if expanded.contains(kind) { expanded.remove(kind) } else { expanded.insert(kind) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

/// The code an agent changed in one repository, left out of the list as the
/// Git tab's to show: a click, or the branch button on hover, has the Git
/// tab show that repository.
struct CodeRow: View {
    @Environment(\.theme) private var theme
    let top: String
    /// What it goes by in the list (`name(_:among:)`).
    let name: String
    let count: Int
    let showGit: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 9.5))
                .foregroundStyle(theme.dim)
                .frame(width: 13, height: 13)
            Text("\(name) · \(count) file\(count == 1 ? "" : "s") changed")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Over the row, not in it: a single line is shorter than the button,
        // which would make the row taller while the pointer is on it.
        .overlay(alignment: .trailing) {
            if hovered {
                Button(action: showGit) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.muted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show in the Git tab")
                .padding(.trailing, 5)
            }
        }
        .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: showGit)
        .onHover { hovered = $0 }
        .help("\(shortPath(top))\nIts changes are in the Git tab")
    }

    /// A repository by its folder's name, with the folder above when another
    /// among `tops` has the same one: two worktrees called `app`, say.
    static func name(_ top: String, among tops: [String]) -> String {
        let name = (top as NSString).lastPathComponent
        guard tops.contains(where: { $0 != top && ($0 as NSString).lastPathComponent == name }) else { return name }
        let above = ((top as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return above.isEmpty ? name : "\(above)/\(name)"
    }
}

/// The heading of a section, which opens and closes it.
struct FoldHeading: View {
    @Environment(\.theme) private var theme
    let title: String
    let count: Int
    let open: Bool
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovered ? theme.foreground : theme.muted)
            Text("\(count)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(theme.dim)
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(theme.dim)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .onHover { hovered = $0 }
        .help(open ? "Hide them" : "Show them")
    }
}

/// The folder mark a row shows while the pointer is on it, to see where
/// something is in Finder.
struct FolderButton: View {
    @Environment(\.theme) private var theme
    var help = "Show in Finder"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "folder")
                .font(.system(size: 11))
                .foregroundStyle(theme.muted)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A folder opened in Finder.
func openFolder(_ path: String) {
    NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
}

/// Puts text on the clipboard, in place of what was there.
func copyText(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// One output in two short lines: what it is, and where. A click opens it.
struct OutputRow: View {
    @Environment(\.theme) private var theme
    let output: AgentOutput
    let missing: Bool
    var folder: String?
    @State private var hovered = false

    var body: some View {
        let (title, detail) = Self.describe(output, in: folder)
        HStack(spacing: 8) {
            Image(systemName: output.kind.symbol)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.dim)
                .frame(width: 13, height: 13)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(missing ? theme.dim : theme.foreground)
                    .strikethrough(missing)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if hovered, output.kind.isFile {
                FolderButton(action: revealFolder)
            } else if let at = output.at {
                Text(Self.ago(at))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.dim)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovered = $0 }
        .help(missing ? "\(output.target)\nNo longer there" : output.target)
        .contextMenu {
            if output.kind.isFile {
                Button("Open", action: open).disabled(missing)
                Button("Show in Finder", action: revealFolder)
                Button("Copy Path") { copyText(output.target) }
            } else {
                Button("Open Link", action: open)
                Button("Copy Link") { copyText(output.target) }
            }
        }
    }

    private func open() {
        if output.kind.isFile {
            if missing { revealFolder() } else { NSWorkspace.shared.open(URL(fileURLWithPath: output.target)) }
        } else if let url = URL(string: output.target) {
            NSWorkspace.shared.open(url)
        }
    }

    /// The file selected in its folder, or the nearest folder still there.
    private func revealFolder() {
        guard missing else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: output.target)])
            return
        }
        var folder = (output.target as NSString).deletingLastPathComponent
        while !folder.isEmpty, folder != "/", !FileManager.default.fileExists(atPath: folder) {
            folder = (folder as NSString).deletingLastPathComponent
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: folder.isEmpty ? "/" : folder))
    }

    /// Its two lines: a file's name over its folder, a pull request's
    /// repository and number over its owner, a link's site over its path.
    /// A file's folder inside `working` is given from that folder's name
    /// down, `billing-api/src`; any other, as the folder row shows paths.
    static func describe(_ output: AgentOutput, in working: String? = nil) -> (title: String, detail: String) {
        if output.kind.isFile {
            let path = output.target as NSString
            let parent = Outputs.plain(path.deletingLastPathComponent)
            if let working = working.map(Outputs.plain), working != "/", Outputs.path(parent, isIn: working) {
                let base = (working as NSString).lastPathComponent
                return (path.lastPathComponent, base + parent.dropFirst(working.count))
            }
            return (path.lastPathComponent, shortPath(parent))
        }
        guard let url = URL(string: output.target), let host = url.host else { return (output.target, "") }
        let parts = url.path.split(separator: "/").map(String.init)
        switch output.kind {
        case .pullRequest where parts.count >= 4:
            return ("\(parts[1]) #\(parts[3])", "\(parts[0])/\(parts[1])")
        case .artifact where parts.count >= 2:
            return (output.title ?? "Artifact \(parts[1].prefix(8))", host)
        default:
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            // A link whose address says nothing to a person, by its title.
            if let title = output.title, !AgentOutput.isReadable(url) { return (title, site) }
            var rest = url.path
            if let query = url.query, !query.isEmpty { rest += "?" + query }
            return (site, rest.isEmpty || rest == "/" ? output.target : rest)
        }
    }

    /// How long ago, in a few letters: "now", "4m", "2h", "3d".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}
