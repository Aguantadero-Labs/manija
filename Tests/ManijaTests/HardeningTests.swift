import AppKit
import Foundation
@testable import Manija
import Testing

/// What the Git tab asks of git in a folder it knows nothing of.
@Suite struct GitInAFolderNotTrusted {
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    /// A repository that says it is a partial clone has git fetch what it
    /// lacks, with the program its config names for that, on a plain
    /// `git status`. And a folder laid out as a bare repository, which a
    /// clone can carry where it cannot carry a `.git`, is a repository to
    /// git with a config of its own. The tab runs neither's program.
    @Test func nothingIsFetchedAndABareFolderIsNoRepository() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            let repo = folder + "/repo", marker = folder + "/ran", hook = folder + "/hook.sh"
            Scratch.write("#!/bin/sh\ntouch '\(marker)'\necho hi\n", to: hook)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)
            Scratch.write("one\n", to: repo + "/a.txt")
            func setUp(_ arguments: [String], in place: String) {
                Scratch.run(git, ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments, in: place)
            }
            setUp(["init", "-q"], in: repo)
            setUp(["add", "a.txt"], in: repo)
            setUp(["commit", "-qm", "one"], in: repo)
            let tree = try #require(Scratch.run(git, ["rev-parse", "HEAD^{tree}"], in: repo)).trimmingCharacters(in: .whitespacesAndNewlines)
            setUp(["config", "remote.origin.url", folder + "/elsewhere"], in: repo)
            setUp(["config", "remote.origin.promisor", "true"], in: repo)
            setUp(["config", "remote.origin.uploadpack", hook], in: repo)
            setUp(["config", "extensions.partialClone", "origin"], in: repo)
            // What `HEAD` is made of is not here: git would go and fetch it.
            try FileManager.default.removeItem(atPath: "\(repo)/.git/objects/\(tree.prefix(2))/\(tree.dropFirst(2))")
            Scratch.write("two\n", to: repo + "/a.txt")

            _ = Git.state(of: repo)
            _ = Git.diff(of: GitFile(path: "a.txt", code: "M", staged: false), in: repo)
            _ = Git.diff(of: GitFile(path: "a.txt", code: "M", staged: true), in: repo)
            #expect(!exists(marker), "git fetched with the repository's program")

            // The same folder git keeps, under another name inside another
            // repository's work tree, with a work tree of its own.
            let outer = folder + "/outer", inner = outer + "/vendor"
            Scratch.write("x\n", to: outer + "/x.txt")
            setUp(["init", "-q"], in: outer)
            setUp(["add", "x.txt"], in: outer)
            setUp(["commit", "-qm", "x"], in: outer)
            try FileManager.default.copyItem(atPath: repo + "/.git", toPath: inner)
            try FileManager.default.createDirectory(atPath: inner + "/wt", withIntermediateDirectories: true)
            setUp(["--git-dir=\(inner)", "config", "core.bare", "false"], in: outer)
            setUp(["--git-dir=\(inner)", "config", "core.worktree", inner + "/wt"], in: outer)

            #expect(Git.state(of: inner) == nil, "a folder laid out as git's own is no repository to the tab")
            _ = Git.state(of: inner + "/wt")
            #expect(!exists(marker), "git took the folder for a repository and ran its program")

            // The same reads as before these were guarded do run it: the test means something.
            Scratch.run(git, ["status", "--porcelain"], in: repo)
            #expect(exists(marker), "a partial clone's program runs on a plain status")
            try FileManager.default.removeItem(atPath: marker)
            Scratch.run(git, ["status", "--porcelain"], in: inner)
            #expect(exists(marker), "a bare folder's program runs on a plain status")
        }
    }

    /// A diff of any size is not all read to show its first lines.
    @Test func aLongDiffIsCutAsItIsRead() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { repo in
            Scratch.run(git, ["init", "-q"], in: repo)
            let line = String(repeating: "x", count: 99) + "\n"
            Scratch.write(String(repeating: line, count: 80000), to: repo + "/big.txt")
            let whole = Git.diff(of: GitFile(path: "big.txt", code: "U", staged: false), in: repo)
            #expect(whole.count == 401 && whole.last == "… more lines", "stopped at two megabytes of eight")
            let short = Git.diff(of: GitFile(path: "big.txt", code: "U", staged: false), in: repo, limit: 400, bytes: 64 << 20)
            #expect(short.last == "… 79601 more lines", "read whole, it says how many")
            // Cut inside a line, that part is not shown as a line.
            let cut = Git.diff(of: GitFile(path: "big.txt", code: "U", staged: false), in: repo, limit: 400, bytes: 1050)
            #expect(cut.dropFirst().dropLast().allSatisfy { $0.count == 100 })
            #expect(cut.last == "… more lines")
        }
    }

    /// An open diff is taken again when its file, the index or `HEAD` moved.
    @Test func anOpenDiffIsStampedByWhatItDependsOn() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { repo in
            func setUp(_ arguments: [String]) {
                Scratch.run(git, ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments, in: repo)
            }
            setUp(["init", "-q"])
            Scratch.write("one\n", to: repo + "/a.txt")
            setUp(["add", "a.txt"])
            setUp(["commit", "-qm", "one"])
            Scratch.write("one\ntwo\n", to: repo + "/a.txt")
            let state = try #require(Git.state(of: repo))
            #expect(state.gitFolder.hasSuffix(repo + "/.git"), "by its real path")
            let file = GitFile(path: "a.txt", code: "M", staged: false)
            let first = Git.diffStamp(of: file, in: state)
            #expect(first.onDisk != nil && first.index != nil && first.head != nil)
            #expect(Git.diffStamp(of: file, in: state) == first, "nothing moved")
            Scratch.write("one\ntwo\nthree\n", to: repo + "/a.txt")
            #expect(Git.diffStamp(of: file, in: state) != first, "the file changed")
        }
    }

    @Test func aSectionListsSoManyFiles() {
        #expect(GitPanel.listed(of: 150, asked: nil) == 150)
        #expect(GitPanel.listed(of: 202, asked: nil) == 202, "two more take the place of the row that asks")
        #expect(GitPanel.listed(of: 203, asked: nil) == 200)
        #expect(GitPanel.listed(of: 5000, asked: 1200) == 1200)
        #expect(GitPanel.listed(of: 1201, asked: 1200) == 1201)
        #expect(GitPanel.listed(of: 5000, asked: 10) == 200, "never fewer than the first")
    }
}

extension GitInAFolderNotTrusted {
    /// No diff from git is not a diff with nothing in it: kept as one, an
    /// open row stayed empty until its file changed.
    @Test func aDiffGitDidNotGiveIsNotAnEmptyOne() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            let repo = folder + "/repo"
            Scratch.write("one\n", to: repo + "/a.txt")
            Scratch.run(git, ["init", "-q"], in: repo)
            Scratch.run(git, ["add", "a.txt"], in: repo)
            let staged = GitFile(path: "a.txt", code: "A", staged: true)
            #expect(Git.changes(of: staged, in: repo)?.contains("+one") == true)
            #expect(Git.changes(of: GitFile(path: "a.txt", code: "M", staged: false), in: repo) == [], "nothing changed since it was added")
            // Outside of any repository git ends with an error.
            #expect(Git.changes(of: staged, in: folder) == nil)
            #expect(Git.diff(of: staged, in: folder) == [])
        }
    }

    /// A folder's name can hold a line's end, and the two folders git
    /// names come one a line.
    @Test func theTopFolderWithALineEndInItsName() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            #expect(Git.places("/a/b\n/a/b/.git\n") == ["/a/b", "/a/b/.git"])
            let repo = folder + "/two\nlines"
            Scratch.write("one\n", to: repo + "/a.txt")
            Scratch.run(git, ["init", "-q"], in: repo)
            let state = try #require(Git.state(of: repo))
            #expect(state.root.hasSuffix("/two\nlines"))
            #expect(state.gitFolder.hasSuffix("/two\nlines/.git"))
            #expect(state.changes.map(\.path) == ["a.txt"])
        }
    }
}

@Suite struct RunningPrograms {
    @Test func whatItPrintsAndHowItEnds() throws {
        let printed = try #require(Subprocess.run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"], timeout: 5))
        #expect(printed.status == 3 && !printed.cut)
        #expect(String(decoding: printed.output, as: UTF8.self) == "out\n", "its errors are not read")
        // Nothing to read from: a program that waits for input has none.
        #expect(Subprocess.run("/bin/cat", [], timeout: 5)?.output.isEmpty == true)
        #expect(Subprocess.run("/nowhere/at-all", [], timeout: 5) == nil)
        try Scratch.folder { folder in
            let here = try #require(Subprocess.run("/bin/pwd", [], in: folder, timeout: 5))
            // By its real path, which for a temporary folder starts with /private.
            #expect(String(decoding: here.output, as: UTF8.self).hasSuffix(folder + "\n"))
            let said = try #require(Subprocess.run("/usr/bin/env", [], environment: ["ONLY": "this"], timeout: 5))
            #expect(String(decoding: said.output, as: UTF8.self).contains("ONLY=this"))
        }
    }

    /// One that prints without end is stopped at the limit, not read to its end.
    @Test func stoppedAtTheLimit() throws {
        let began = Date()
        let cut = try #require(Subprocess.run("/usr/bin/yes", [], timeout: 20, limit: 100_000))
        #expect(cut.cut && cut.status == 0)
        #expect(cut.output.count == 100_000)
        #expect(Date().timeIntervalSince(began) < 10)
        let whole = try #require(Subprocess.run("/bin/sh", ["-c", "printf abc"], timeout: 5, limit: 3))
        #expect(!whole.cut && whole.output.count == 3, "exactly the limit is all of it")
    }

    /// One still running at the limit of time is stopped, with what it started.
    @Test func stoppedWithItsOwnPrograms() throws {
        try Scratch.folder { folder in
            let note = folder + "/pid"
            let began = Date()
            #expect(Subprocess.run("/bin/sh", ["-c", "sleep 60 & echo $! > '\(note)'; wait"], timeout: 0.5) == nil)
            #expect(Date().timeIntervalSince(began) < 10)
            let text = try String(contentsOfFile: note, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            let child = try #require(pid_t(text))
            // It is gone, or going: asked for a moment.
            var gone = false
            for _ in 0 ..< 40 where !gone {
                gone = kill(child, 0) != 0
                if !gone { usleep(50000) }
            }
            #expect(gone, "what the program started outlived it")
        }
    }
}

@Suite struct ReadingFiles {
    /// A file an agent or a repository names can be a pipe or a device,
    /// which is never done being read.
    @Test func onlyAFileIsRead() throws {
        try Scratch.folder { folder in
            Scratch.write("hello there", to: folder + "/file.txt")
            #expect(mkfifo(folder + "/pipe", 0o600) == 0)
            #expect(fileStart(folder + "/file.txt", limit: 5) == Data("hello".utf8))
            #expect(fileStart(folder + "/file.txt", limit: 500) == Data("hello there".utf8))
            let began = Date()
            #expect(regularFile(folder + "/pipe") == nil)
            #expect(fileStart(folder + "/pipe", limit: 10) == nil)
            #expect(lastLines(of: folder + "/pipe", bytes: 100).isEmpty)
            #expect(Date().timeIntervalSince(began) < 2, "it did not wait for a writer")
            #expect(regularFile(folder) == nil, "a folder")
            #expect(regularFile("/dev/zero") == nil, "a device")
            #expect(regularFile(folder + "/gone") == nil)
            try FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: folder + "/file.txt")
            #expect(fileStart(folder + "/link", limit: 5) == Data("hello".utf8), "a link to a file is the file")
        }
    }

    @Test func theOnesUsedLastAreKept() {
        var kept = LastUsed<Int, String>(limit: 8)
        for number in 0 ..< 8 { kept.keep("v\(number)", for: number) }
        #expect(kept.count == 8)
        #expect(kept.use(0) == "v0")
        kept.keep("v8", for: 8)
        // Over the limit: the oldest quarter goes with the one too many.
        #expect(kept.count == 6)
        #expect(kept.use(0) == "v0", "used since, so kept")
        #expect(kept.use(1) == nil && kept.use(2) == nil && kept.use(3) == nil)
        #expect(kept.use(4) == "v4" && kept.use(8) == "v8")
        kept.keep("again", for: 8)
        #expect(kept.count == 6 && kept.use(8) == "again")
        kept.removeAll()
        #expect(kept.count == 0)
    }

    /// A value that holds many is changed where it is kept.
    @Test func aKeptValueIsChangedInPlace() {
        var kept = LastUsed<String, [Int]>(limit: 2)
        kept.change("a", from: []) { $0.append(1) }
        kept.change("a", from: []) { $0.append(2) }
        #expect(kept.use("a") == [1, 2] && kept.count == 1)
        kept.keep([], for: "b")
        kept.change("a", from: []) { $0.append(3) }
        kept.change("c", from: [9]) { $0.append(4) }
        #expect(kept.use("a") == [1, 2, 3], "changing it is a use of it")
        #expect(kept.use("b") == nil && kept.use("c") == [9, 4])
    }

    /// A conversation's files are read in turn at every look. Kept track
    /// of one by one, with more of them than are kept, each was forgotten
    /// just before its turn and all were read again from the start.
    @Test func aConversationOfManyFilesIsReadOnce() throws {
        try Scratch.folder { folder in
            let spec = try #require(OutputsSpec.all[.claudeCode])
            let files = (0 ..< OutputLog.conversations * 5).map { "\(folder)/agent-\($0).jsonl" }
            for file in files { Scratch.write("{\"n\":1}\n", to: file) }
            let log = OutputLog()
            var budget = OutputLog.budget
            for file in files { _ = log.read(file, spec: spec, budget: &budget, of: files[0]) }
            let left = budget
            #expect(left == OutputLog.budget - files.count * 8)
            for file in files { #expect(log.read(file, spec: spec, budget: &budget, of: files[0]).done) }
            #expect(budget == left, "none of them read again")
            #expect(log.followed == 1)
        }
    }

    /// Following more files than it keeps track of, it forgets the ones
    /// read longest ago and not every one of them.
    @Test func aFollowedFileIsNotReadAgainForOneMore() throws {
        try Scratch.folder { folder in
            let read = OSAllocatedLines()
            let log = TailLog<Int>(markers: ["mark"], until: ["mark"], initial: 0, files: 4) { count, lines, _ in
                count += lines.count
                read.add(lines.count)
            }
            for number in 0 ..< 6 { Scratch.write("{\"mark\":\(number)}\n", to: "\(folder)/\(number).jsonl") }
            for number in 0 ..< 4 { #expect(log.read("\(folder)/\(number).jsonl") == 1) }
            #expect(read.total == 4)
            // The first is used again, then two more come: it is still known.
            #expect(log.read("\(folder)/0.jsonl") == 1)
            #expect(log.read("\(folder)/4.jsonl") == 1)
            #expect(log.read("\(folder)/5.jsonl") == 1)
            #expect(read.total == 6)
            #expect(log.read("\(folder)/0.jsonl") == 1)
            #expect(read.total == 6, "read again from its end, though it was the one used last")
        }
    }

    /// A line longer than any record is passed over as it comes, not kept
    /// until its end; the lines after it are read.
    @Test func outputsPassOverALineWithoutEnd() throws {
        try Scratch.folder { folder in
            let spec = try #require(OutputsSpec.all[.claudeCode])
            let path = folder + "/session.jsonl"
            let long = String(repeating: "y", count: OutputLog.longest + 100)
            Scratch.write(long, to: path)
            let log = OutputLog()
            var budget = OutputLog.budget
            _ = log.read(path, spec: spec, budget: &budget)
            // More of the same line, then its end and a line after it.
            let handle = try #require(FileHandle(forWritingAtPath: path))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((String(repeating: "y", count: 1000) + "\n{\"after\":true}\n").utf8))
            try handle.close()
            budget = OutputLog.budget
            let (_, done) = log.read(path, spec: spec, budget: &budget)
            #expect(done)
            #expect(log.followed == 1)
        }
    }
}

/// Counts lines across the calls of a fold, which may be made on any thread.
final class OSAllocatedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add(_ more: Int) { lock.lock(); count += more; lock.unlock() }
    var total: Int { lock.lock(); defer { lock.unlock() }; return count }
}

@Suite struct Pacing {
    @Test func aJobWithNoAgentIsLookedAtLessOften() {
        // Every look while it is new, an agent being most often started then.
        #expect(JobPace.isDue(look: 5, first: 0, listed: 4))
        #expect(JobPace.isDue(look: 19, first: 0, listed: 18))
        #expect(!JobPace.isDue(look: 25, first: 0, listed: 20))
        #expect(JobPace.isDue(look: 30, first: 0, listed: 20))
    }

    @Test func onlyAgentsThatDrawTheirWholeScreenAreHeldBack() {
        #expect(ResizePace.throttle(for: .claudeCode) == 96)
        #expect(ResizePace.throttle(for: .openCode) == 96)
        #expect(ResizePace.throttle(for: .codex) == 0)
        #expect(ResizePace.throttle(for: nil) == 0, "a shell")
    }

    @Test func secondsThenMinutes() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(RunningTime.minutes(from: start, to: start.addingTimeInterval(120)) == "2m")
        #expect(RunningTime.minutes(from: start, to: start.addingTimeInterval(119.9)) == "2m", "a hair under the minute it was drawn for")
        #expect(RunningTime.minutes(from: start, to: start.addingTimeInterval(59 * 60 + 30)) == "59m")
        #expect(RunningTime.minutes(from: start, to: start.addingTimeInterval(3600)) == "1h 00m")
        #expect(RunningTime.minutes(from: start, to: start.addingTimeInterval(3900)) == "1h 05m")
        #expect(RunningTime.minutes(from: start, to: start.addingTimeInterval(-5)) == "0m")
    }

    @Test func aSourceThatFailsIsAskedLessAndLess() {
        #expect(UsageStore.wait(afterFailures: 1) == 240)
        #expect(UsageStore.wait(afterFailures: 2) == 480)
        #expect(UsageStore.wait(afterFailures: 3) == 960)
        #expect(UsageStore.wait(afterFailures: 4) == 1800)
        #expect(UsageStore.wait(afterFailures: 400) == 1800)
        #expect(UsageStore.wait(afterFailures: 0) == 240)
    }

    /// What looks again every few seconds waits for its window while that
    /// cannot be watched, and looks at once when it can.
    @MainActor @Test func aWindowOutOfSightIsWaitedFor() async {
        let sight = Sight()
        #expect(sight.watched)
        sight.set(false)
        var looked = false
        let waiting = Task { @MainActor in
            await Refresh.pause(0, sight: sight)
            looked = true
        }
        try? await Task.sleep(for: .milliseconds(80))
        #expect(!looked, "it looked at a window nobody can see")
        sight.set(true)
        await waiting.value
        #expect(looked)

        // One that stops waiting, its view gone, is let go.
        sight.set(false)
        let left = Task { @MainActor in await sight.change() }
        try? await Task.sleep(for: .milliseconds(20))
        left.cancel()
        await left.value
    }
}

@Suite struct WhatIsShownBeforeItIsOpened {
    /// A link's address, as its terminal says it under the pointer.
    @Test func aLinksTargetIsShownWithNothingHidden() {
        #expect(LinkTarget.shown("https://example.com/a") == "https://example.com/a")
        #expect(LinkTarget.shown("https://safe.example\u{202E}moc.live") == "https://safe.example⟨U+202E⟩moc.live")
        #expect(LinkTarget.shown("file:///a\nb\tc\u{1B}") == "file:///a␊b␉c\u{241B}")
        let long = "https://example.com/" + String(repeating: "a", count: 1000)
        #expect(LinkTarget.shown(long).count == LinkTarget.limit + 1)
        #expect(LinkTarget.shown(long).hasPrefix("https://example.com/") && LinkTarget.shown(long).hasSuffix("…"))
    }

    /// Kinds an app acts on as it opens them are shown in Finder instead.
    @Test func kindsTheirAppsActOnAreOnlyShown() throws {
        try Scratch.folder { folder in
            for name in ["site.webarchive", "start.jnlp", "wifi.mobileconfig", "dev.provisionprofile", "ios.mobileprovision",
                         "meet.ics", "who.vcf", "songs.m3u", "songs.pls", "mail.eml", "go.inetloc"] {
                Scratch.write("x", to: folder + "/" + name)
                #expect(Opening.of(folder + "/" + name) == .shown, "\(name)")
            }
            // What is read still opens: a page an agent wrote, a picture, a film.
            for name in ["report.html", "chart.svg", "paper.pdf", "song.mp3"] {
                Scratch.write("x", to: folder + "/" + name)
                guard case .inItsApp = Opening.of(folder + "/" + name) else {
                    Issue.record("\(name): \(String(describing: Opening.of(folder + "/" + name)))")
                    continue
                }
            }
        }
    }

    @Test func aPictureOfTooManyPixelsIsNotRead() {
        #expect(Pictures.fits(width: 4000, height: 3000))
        #expect(Pictures.fits(width: 8000, height: 8000))
        #expect(!Pictures.fits(width: 30000, height: 30000))
        #expect(!Pictures.fits(width: 65535, height: 65535))
        #expect(!Pictures.fits(width: 0, height: 10))
    }

    /// A file that was no picture is not read again until it changes, and
    /// is once it does.
    @Test func aFileThatWasNoPictureIsReadAgainWhenItChanges() throws {
        try Scratch.folder { folder in
            let path = folder + "/late.png"
            Scratch.write("not a picture yet", to: path)
            #expect(Pictures.load("late.png", in: folder) == nil)
            #expect(Pictures.load("late.png", in: folder) == nil)
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4,
                                          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            try #require(bitmap?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
            #expect(Pictures.load("late.png", in: folder)?.size == CGSize(width: 20, height: 10))
        }
    }

    @Test func theFeedIsWhereThePlistSays() {
        let source = FeedSource("https://example.com/appcast.xml")
        #expect(source.feed == "https://example.com/appcast.xml")
    }
}

@Suite struct SubAgentFiles {
    /// A rollout is followed from where it was read to, and its last turn
    /// decides.
    @Test func codexTurnsAreFollowed() throws {
        try Scratch.folder { folder in
            let path = folder + "/rollout.jsonl"
            func event(_ kind: String) -> String { #"{"type":"event_msg","payload":{"type":"\#(kind)"}}"# + "\n" }
            Scratch.write(event("task_started") + #"{"type":"response_item","payload":{"type":"task_complete"}}"# + "\n", to: path)
            #expect(SubAgents.codexAtWork(path), "a line of the conversation that only says the words is no event")
            let handle = try #require(FileHandle(forWritingAtPath: path))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(event("task_complete").utf8))
            #expect(!SubAgents.codexAtWork(path))
            try handle.write(contentsOf: Data(event("task_started").utf8))
            #expect(SubAgents.codexAtWork(path))
            try handle.write(contentsOf: Data(event("turn_aborted").utf8))
            #expect(!SubAgents.codexAtWork(path))
            try handle.close()
        }
    }

    /// A Pi call is pending until its result is added to the file, or
    /// until the agent's next message asks for others: one stopped in its
    /// turn gets no result, and kept, it would stand between the calls and
    /// the processes adding up, and so in the way of every title after it.
    @Test func piCallsAreFollowed() throws {
        try Scratch.folder { folder in
            let path = folder + "/session.jsonl"
            // One message of the agent's, with the calls it makes at once.
            func calls(_ made: [(id: String, task: String)]) -> String {
                let parts = made.map { #"{"type":"toolCall","id":"\#($0.id)","name":"subagent","arguments":{"agent":"scout","task":"\#($0.task)"}}"# }
                return #"{"type":"message","message":{"role":"assistant","content":[\#(parts.joined(separator: ","))]}}"# + "\n"
            }
            func result(_ id: String) -> String {
                #"{"type":"message","message":{"role":"toolResult","toolCallId":"\#(id)","toolName":"subagent"}}"# + "\n"
            }
            Scratch.write(calls([("c1", "first"), ("c2", "second")]), to: path)
            #expect(SubAgents.pendingPiTasks(path).map(\.task) == ["first", "second"])
            let handle = try #require(FileHandle(forWritingAtPath: path))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(result("c1").utf8))
            #expect(SubAgents.pendingPiTasks(path).map(\.task) == ["second"])
            // The second never got its result: the turn was stopped.
            try handle.write(contentsOf: Data(calls([("c3", "third")]).utf8))
            #expect(SubAgents.pendingPiTasks(path).map(\.task) == ["third"])
            try handle.write(contentsOf: Data(result("c3").utf8))
            #expect(SubAgents.pendingPiTasks(path).isEmpty)
            try handle.close()
        }
    }

    @Test func claudeMetaFiles() throws {
        try Scratch.folder { folder in
            Scratch.write(#"{"agentType":"Explore","description":"  look around  "}"#, to: folder + "/agent-a.meta.json")
            Scratch.write(#"{"agentType":"Plan","description":"x","finished":true}"#, to: folder + "/agent-b.meta.json")
            Scratch.write("not json", to: folder + "/agent-c.meta.json")
            let first = try #require(SubAgents.claudeMeta(folder + "/agent-a.meta.json"))
            #expect(first.kind == "Explore" && first.title == "look around" && !first.finished)
            #expect(SubAgents.claudeMeta(folder + "/agent-b.meta.json")?.finished == true)
            #expect(SubAgents.claudeMeta(folder + "/agent-c.meta.json") == nil)
            #expect(SubAgents.claudeMeta(folder + "/gone.meta.json") == nil)
        }
    }
}
