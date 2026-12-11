import Foundation
@testable import Manija
import Testing

@Suite struct OutputLinks {
    @Test func sorted() {
        #expect(AgentOutput.link("https://github.com/acme/app/pull/12/files", at: nil)
            == AgentOutput(kind: .pullRequest, target: "https://github.com/acme/app/pull/12"))
        #expect(AgentOutput.link("https://claude.ai/artifact/AbC123?x=1", at: nil)
            == AgentOutput(kind: .artifact, target: "https://claude.ai/artifact/AbC123"))
        #expect(AgentOutput.link("https://github.com/acme/app", at: nil)?.kind == .link)
        #expect(AgentOutput.link("http://localhost:8080/x", at: nil)?.kind == .link)
        #expect(AgentOutput.link("https://example.com/", at: nil)?.target == "https://example.com")
        #expect(AgentOutput.link("https://example.com/docs/", at: nil)?.target == "https://example.com/docs/")
        #expect(AgentOutput.link("ftp://example.com/x", at: nil) == nil)
        #expect(AgentOutput.link("https://nodots", at: nil) == nil)
        #expect(AgentOutput.link("https://claude.ai/oauth/authorize?z-abc", at: nil) == nil, "a sign-in link is a secret")
        #expect(AgentOutput.link("https://bucket.s3.amazonaws.com/f?X-Amz-Signature=abc", at: nil) == nil)
        #expect(AgentOutput.link("https://example.com/cb?code=123&state=x", at: nil) == nil)
        #expect(AgentOutput.link("https://example.com/search?q=swift", at: nil)?.kind == .link)
    }

    @Test func inText() {
        let text = "See [the docs](https://example.com/a/b). Then https://github.com/acme/app/pull/3, and `https://x.dev/y`."
        #expect(AgentOutput.links(in: text, at: nil).map(\.target)
            == ["https://example.com/a/b", "https://github.com/acme/app/pull/3", "https://x.dev/y"])
        #expect(AgentOutput.links(in: "no links here", at: nil).isEmpty)
    }

    /// What may name a file in what an agent says: a code span with a slash
    /// or a dot in it, and where a Markdown link leads when not the web.
    @Test func mentions() {
        let text = """
        Built `out/Ana Diaz - Report.pdf` in `out/`, with `swift test` and `make`. See [the notes](docs/notes.md#steps), \
        [a page](<My Pages/index.html>), [the site](https://example.com/a.pdf), [mail](mailto:a@b.co) and \
        [one more](file:///tmp/a%20b.txt). Version `0.1.7`, not `two
        lines/a.txt`.
        ```sh
        cat build/log.txt
        ```
        """
        #expect(AgentOutput.mentions(in: text)
            == ["out/Ana Diaz - Report.pdf", "out/", "0.1.7", "docs/notes.md", "My Pages/index.html", "file:///tmp/a%20b.txt"])
        #expect(AgentOutput.mentions(in: "No span, no link: out/report.pdf").isEmpty)
    }

    @Test func files() {
        #expect(AgentOutput.file(.read, "src/a.swift", in: "/work/app", at: nil)?.target == "/work/app/src/a.swift")
        #expect(AgentOutput.file(.read, "/work/app/../b.txt", in: nil, at: nil)?.target == "/work/b.txt")
        #expect(AgentOutput.file(.read, "relative.txt", in: nil, at: nil) == nil)
    }

    @Test func described() {
        #expect(OutputRow.describe(AgentOutput(kind: .pullRequest, target: "https://github.com/acme/app/pull/7")) == ("app #7", "acme/app"))
        #expect(OutputRow.describe(AgentOutput(kind: .link, target: "https://www.example.com/a?b=1")) == ("example.com", "/a?b=1"))
        #expect(OutputRow.describe(AgentOutput(kind: .changed, target: "/tmp/x/notes.md")).title == "notes.md")
        let file = AgentOutput(kind: .changed, target: "/work/app/src/a.ts")
        #expect(OutputRow.describe(file, in: "/work/app").detail == "app/src")
        #expect(OutputRow.describe(AgentOutput(kind: .read, target: "/work/app/README.md"), in: "/work/app").detail == "app")
        #expect(OutputRow.describe(file, in: "/work/ap").detail == "/work/app/src", "a folder whose name only starts the same is not it")
        #expect(CodeRow.name("/w/app", among: ["/w/app", "/w/lib"]) == "app")
        #expect(CodeRow.name("/a/app", among: ["/a/app", "/b/app"]) == "a/app", "two of one name are told apart")
        let now = Date()
        #expect(OutputRow.ago(now, now: now) == "now")
        #expect(OutputRow.ago(now.addingTimeInterval(-300), now: now) == "5m")
        #expect(OutputRow.ago(now.addingTimeInterval(-7200), now: now) == "2h")
        #expect(OutputRow.ago(now.addingTimeInterval(-3 * 86400), now: now) == "3d")
    }

    @Test func titledInMarkdown() {
        let text = """
        See [**eBay 11451-29900 listing**](https://www.ebay.com/itm/186398273026), [here](https://x.dev/a1b2c3d4e5f6), \
        [https://y.dev/z](https://y.dev/z), [#9](https://github.com/acme/app/pull/9) and https://plain.dev/q.
        """
        let found = AgentOutput.links(in: text, at: nil) { $0 == "https://plain.dev/q" ? "From a search" : nil }
        let titles = Dictionary(found.map { ($0.target, $0.title ?? "-") }) { first, _ in first }
        #expect(titles == [
            "https://www.ebay.com/itm/186398273026": "eBay 11451-29900 listing",
            "https://x.dev/a1b2c3d4e5f6": "-",
            "https://y.dev/z": "-",
            "https://github.com/acme/app/pull/9": "-",
            "https://plain.dev/q": "From a search",
        ], "\"here\" or a web address is no title, and a pull request keeps its own way of being shown")
    }

    @Test(arguments: [
        "https://code.claude.com/docs/en/setup",
        "https://docs.brew.sh/Acceptable-Casks",
        "https://jupacolectivos.blogspot.com/2014/06/fotos-de-colectivos-transp-nueva.html",
        "https://es.wikipedia.org/wiki/L%C3%ADnea_80",
        "https://yumbo-jp.com/en/catalog/motorcycle/suzuki/ts185",
        "https://example.com/search?q=swift+concurrency",
        "https://example.com",
    ])
    func readable(_ url: String) {
        #expect(AgentOutput.isReadable(URL(string: url)!))
    }

    @Test(arguments: [
        "http://abc.com/12398798asf-ashfkaskhjf-akskljs",
        "https://www.ebay.com/itm/186398273026",
        "https://www.cmsnl.com/suzuki-ts185-1978-c-usa-e03_model35030/partslist/BLCK0006.html",
        "https://drive.example.com/file/d/1aBcD2eFgH3iJkL4mNoP5qRsT6uV/view",
        "https://example.com/view?id=550e8400-e29b-41d4-a716-446655440000",
    ])
    func machineMade(_ url: String) {
        #expect(!AgentOutput.isReadable(URL(string: url)!))
    }

    @Test func describedByTitle() {
        var link = AgentOutput(kind: .link, target: "https://www.ebay.com/itm/186398273026")
        #expect(OutputRow.describe(link) == ("ebay.com", "/itm/186398273026"), "no title: as before")
        link.title = "eBay listing"
        #expect(OutputRow.describe(link) == ("eBay listing", "ebay.com"))
        let docs = AgentOutput(kind: .link, target: "https://docs.brew.sh/Acceptable-Casks", title: "Acceptable Casks")
        #expect(OutputRow.describe(docs) == ("docs.brew.sh", "/Acceptable-Casks"), "a readable address is shown as it is")
    }
}

/// Lines shaped as Claude Code 2.1 writes them, cut down to what is read.
@Suite(.serialized) struct ClaudeOutputLines {
    private let spec = OutputsSpec.all[.claudeCode]!

    private func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys]), as: UTF8.self)
    }

    private func assistant(_ content: [[String: Any]], at time: String = "2026-12-01T10:00:00.000Z") -> String {
        line(["type": "assistant", "cwd": "/work/app", "timestamp": time, "message": ["role": "assistant", "content": content]])
    }

    private func user(_ result: [String: Any], content: [[String: Any]] = [], at time: String = "2026-12-01T10:01:00.000Z") -> String {
        line(["type": "user", "cwd": "/work/app", "timestamp": time, "toolUseResult": result,
              "message": ["role": "user", "content": content]])
    }

    private var conversation: [String] {
        [
            line(["type": "ai-title", "aiTitle": "Ignored"]),
            assistant([
                ["type": "text", "text": "Looking at https://example.com/guide first."],
                ["type": "tool_use", "id": "t1", "name": "Read", "input": ["file_path": "/work/app/README.md"]],
                ["type": "tool_use", "id": "t2", "name": "Read", "input": ["file_path": "src/main.swift"]],
                ["type": "tool_use", "id": "t3", "name": "WebFetch", "input": ["url": "https://docs.example.org/api"]],
                ["type": "tool_use", "id": "t9", "name": "mcp__claude-artifacts__publish_version", "input": ["content": "<!DOCTYPE html>"]],
                ["type": "tool_use", "id": "t10", "name": "Bash", "input": ["command": "grep -r artifact ."]],
            ]),
            user(["type": "update", "filePath": "/work/app/src/main.swift", "structuredPatch": [], "originalFile": "x"]),
            user(["stdout": "", "bashEditDiff": ["files": [["filePath": "/work/app/gen.txt", "hunks": []]], "moreFiles": 0]]),
            user(["stdout": "https://github.com/acme/app/pull/4\n", "gitOperation": ["pr": ["number": 4, "url": "https://github.com/acme/app/pull/4", "action": "created"]]]),
            user(["stdout": "a link in output: https://not-an-output.example.com"],
                 content: [["type": "tool_result", "tool_use_id": "t9", "content": "Published https://claude.ai/artifact/Xyz789 for you."]]),
            user(["stdout": "https://claude.ai/artifact/Grepped1"],
                 content: [["type": "tool_result", "tool_use_id": "t10", "content": "notes.md: https://claude.ai/artifact/Grepped1"]]),
            line(["type": "pr-link", "prUrl": "https://github.com/acme/app/pull/4", "prNumber": 4, "timestamp": "2026-12-01T10:02:00.000Z"]),
        ]
    }

    @Test func everyKind() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            Scratch.write(conversation.joined(separator: "\n") + "\n", to: file)
            let reading = Outputs.read([file], spec: spec)
            let found = Set(reading.outputs.map { "\($0.kind) \($0.target)" })
            #expect(found == [
                "link https://example.com/guide",
                "link https://docs.example.org/api",
                "read /work/app/README.md",
                "changed /work/app/src/main.swift",
                "changed /work/app/gen.txt",
                "pullRequest https://github.com/acme/app/pull/4",
                "artifact https://claude.ai/artifact/Xyz789",
            ], "a file read and then changed is listed as changed; links in other tools' output are not outputs")
            #expect(reading.outputs.first?.kind == .pullRequest, "newest first")
            #expect(!reading.catchingUp)
            #expect(reading.missing.contains("/work/app/gen.txt"))
        }
    }

    /// What a command of the agent's made is in no record of a tool: it is
    /// listed when the agent names it in what it says, and it is there.
    @Test func whatItNames() throws {
        try Scratch.folder { folder in
            let work = folder + "/work"
            Scratch.write("%PDF", to: work + "/out/Ana Diaz - Report.pdf")
            Scratch.write("# Notes", to: work + "/docs/notes.md")
            Scratch.write("print()", to: work + "/src/build.py")
            Scratch.write("x", to: folder + "/elsewhere/chart.png")
            func says(_ text: String, sub: Bool = false, at time: String = "2026-12-01T10:00:00.000Z") -> String {
                line(["type": "assistant", "cwd": work, "timestamp": time, "isSidechain": sub,
                      "message": ["role": "assistant", "content": [["type": "text", "text": text]]]])
            }
            let file = folder + "/s.jsonl"
            Scratch.write([
                says("""
                The PDF is `out/Ana Diaz - Report.pdf`, in `out/`, built by `src/build.py` (see `docs/notes.md:3`). \
                Also [the chart](\(folder)/elsewhere/chart.png) and `out/none.pdf`. Run `swift test` in `.` or `\(folder)`, not `/dev/null`.
                """),
                says("A sub-agent's answer names `docs/` for the agent, not the person.", sub: true),
                user(["type": "update", "filePath": work + "/docs/notes.md", "structuredPatch": [], "originalFile": "x"]),
            ].joined(separator: "\n") + "\n", to: file)
            let reading = Outputs.read([file], spec: spec)
            #expect(Set(reading.outputs.map { "\($0.kind) \($0.target)" }) == [
                "named \(work)/out/Ana Diaz - Report.pdf",
                "named \(work)/out",
                "named \(work)/src/build.py",
                "named \(work)/docs/notes.md",
                "named \(folder)/elsewhere/chart.png",
            ], "what is there, once; not the folder it works in, one that holds it, a device, or what a sub-agent names")
            #expect(reading.folders == [work + "/out"])
            #expect(reading.missing.isEmpty)

            // Gone since: still listed, as no longer there.
            try FileManager.default.removeItem(atPath: work + "/out/Ana Diaz - Report.pdf")
            let later = Outputs.read([file], spec: spec)
            #expect(later.missing == [work + "/out/Ana Diaz - Report.pdf"])
            #expect(later.outputs.count == 5)
        }
    }

    /// What it named is in the order of what the work was for, not of
    /// when: still there, a file, said in the answer that ended a turn, a
    /// document or a picture before text before code, the newest, and of
    /// one answer's the first said.
    @Test func whatItNamesInOrder() throws {
        try Scratch.folder { work in
            let old = Date(timeIntervalSince1970: 1_700_000_000)
            for name in ["out/report.pdf", "out/chart.png", "notes.md", "data.json", "passing.pdf", "gone.pdf", "earlier.pdf", "logs/run.txt"] {
                Scratch.write("x", to: work + "/" + name)
                try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: work + "/" + name)
            }
            func says(_ text: String, stop: String, at time: String) -> String {
                line(["type": "assistant", "cwd": work, "timestamp": time,
                      "message": ["role": "assistant", "stop_reason": stop, "content": [["type": "text", "text": text]]]])
            }
            let file = work + "/s.jsonl"
            Scratch.write([
                says("An earlier answer: `earlier.pdf`, kept in `logs/`.", stop: "end_turn", at: "2026-12-01T09:00:00.000Z"),
                says("Checking `passing.pdf` on the way.", stop: "tool_use", at: "2026-12-01T10:04:00.000Z"),
                says("Data in `data.json`, notes in `notes.md`. Built `out/report.pdf` and `out/chart.png` in `out/`, from `gone.pdf`.",
                     stop: "end_turn", at: "2026-12-01T10:05:00.000Z"),
                says("Reading `notes.md` again.", stop: "tool_use", at: "2026-12-01T10:06:00.000Z"),
            ].joined(separator: "\n") + "\n", to: file)
            _ = Outputs.read([file], spec: spec)
            try FileManager.default.removeItem(atPath: work + "/gone.pdf")
            let reading = Outputs.read([file], spec: spec)
            #expect(reading.outputs.map { String($0.target.dropFirst(work.count + 1)) } == [
                "out/report.pdf", "out/chart.png", "earlier.pdf", "notes.md", "data.json", "passing.pdf", "out", "logs", "gone.pdf",
            ])
            #expect(reading.outputs.allSatisfy { $0.kind == .named })
            // Named in passing after an answer named it: still one the answer named.
            #expect(reading.outputs.first { $0.target.hasSuffix("notes.md") }?.answered == true)
        }
    }

    /// One file is one row, by whatever name: here a link to it.
    @Test func oneFileIsListedOnce() throws {
        try Scratch.folder { work in
            Scratch.write("# Report", to: work + "/out/report.md")
            try FileManager.default.createSymbolicLink(atPath: work + "/latest.md", withDestinationPath: work + "/out/report.md")
            let said = line(["type": "assistant", "cwd": work, "timestamp": "2026-12-01T10:05:00.000Z",
                             "message": ["role": "assistant", "content": [
                                 ["type": "text", "text": "The report is `latest.md`."],
                                 ["type": "tool_use", "id": "t1", "name": "Read", "input": ["file_path": work + "/out/report.md"]],
                             ]]])
            let wrote = line(["type": "user", "cwd": work, "timestamp": "2026-12-01T10:06:00.000Z",
                              "toolUseResult": ["type": "update", "filePath": work + "/out/report.md", "structuredPatch": [], "originalFile": "x"],
                              "message": ["role": "user", "content": []]])
            let file = work + "/s.jsonl"
            Scratch.write([said, wrote].joined(separator: "\n") + "\n", to: file)
            let reading = Outputs.read([file], spec: spec)
            #expect(reading.outputs.map { "\($0.kind) \($0.target)" } == ["named \(work)/latest.md"])
        }
    }

    @Test func aFileAddressNamesThisMacOnly() throws {
        try Scratch.folder { folder in
            Scratch.write("x", to: folder + "/a b.txt")
            let address = URL(fileURLWithPath: folder + "/a b.txt").absoluteString
            #expect(AgentOutput.named(address, in: nil, at: nil)?.target == folder + "/a b.txt")
            #expect(AgentOutput.named(address.replacingOccurrences(of: "file://", with: "file://other.example.com"), in: nil, at: nil) == nil)
            #expect(AgentOutput.named("a b.txt", in: nil, at: nil) == nil, "said nowhere: looked for nowhere")
            #expect(AgentOutput.named("a b.txt.", in: folder, at: nil)?.target == folder + "/a b.txt", "a sentence's full stop is not its name")
        }
    }

    @Test func filesByWhenTheyLastChanged() throws {
        try Scratch.folder { folder in
            let (early, late) = (folder + "/early.md", folder + "/late.md")
            Scratch.write("a", to: early)
            Scratch.write("b", to: late)
            let old = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: late)
            let file = folder + "/s.jsonl"
            Scratch.write([
                user(["type": "update", "filePath": early, "structuredPatch": [], "originalFile": "x"], at: "2026-12-01T10:00:00.000Z"),
                user(["type": "update", "filePath": late, "structuredPatch": [], "originalFile": "x"], at: "2026-12-01T11:00:00.000Z"),
            ].joined(separator: "\n") + "\n", to: file)
            let outputs = Outputs.read([file], spec: spec).outputs
            #expect(outputs.map(\.target) == [early, late], "changed on disk since: first")
            #expect(try #require(outputs.first?.at) > Date().addingTimeInterval(-60))
            #expect(outputs.last?.at == ISO8601DateFormatter().date(from: "2026-12-01T11:00:00Z"), "older on disk: when it was named")
        }
    }

    @Test func titlesFromASearch() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            let search = user(["query": "q", "searchCount": 1, "durationSeconds": 1, "results": [
                ["tool_use_id": "s1", "content": [["title": "Cover, Clutch Release", "url": "https://parts.example.com/p/11451293010"]]],
                "A summary in words.",
            ]])
            let reply = assistant([["type": "text", "text": "It is https://parts.example.com/p/11451293010."]], at: "2026-12-01T10:05:00.000Z")
            Scratch.write(search + "\n" + reply + "\n", to: file)
            let link = try #require(Outputs.read([file], spec: spec).outputs.first)
            #expect(link.title == "Cover, Clutch Release")
            #expect(OutputRow.describe(link) == ("Cover, Clutch Release", "parts.example.com"))
        }
    }

    @Test func notFromOtherConversations() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            let lines = [
                // It reads another session's conversation, which has a link
                // and a pull request, and repeats the link; Claude Code takes
                // the pull request as one the command made. Then it gives a
                // link of its own.
                assistant([["type": "tool_use", "id": "q1", "name": "Bash",
                            "input": ["command": "cd ~/.claude-personal/projects && grep -h 'gh pr create' */*.jsonl"]]]),
                line(["type": "user", "timestamp": "2026-12-01T10:01:00.000Z",
                      "toolUseResult": ["stdout": "https://github.com/acme/app/pull/1",
                                        "gitOperation": ["pr": ["number": 1, "url": "https://github.com/acme/app/pull/1", "action": "created"]]],
                      "message": ["role": "user", "content": [
                          ["type": "tool_result", "tool_use_id": "q1",
                           "content": "[eBay listing](https://www.ebay.com/itm/186398273026)\nhttps://github.com/acme/app/pull/1"],
                      ]]]),
                assistant([["type": "text", "text": "That session found https://www.ebay.com/itm/186398273026; see also https://docs.example.com/x."]],
                          at: "2026-12-01T10:02:00.000Z"),
                // A command that only mentions `gh pr create` and prints
                // other pull requests: Claude Code takes the last as made.
                user(["stdout": "# not gh pr create\nhttps://github.com/acme/app/pull/7\nhttps://github.com/acme/app/pull/8",
                      "gitOperation": ["pr": ["number": 8, "url": "https://github.com/acme/app/pull/8", "action": "created"]]]),
                line(["type": "pr-link", "prUrl": "https://github.com/acme/app/pull/8", "prNumber": 8, "timestamp": "2026-12-01T10:03:00.000Z"]),
                // One it made, printed with words around it, and one it merged.
                user(["stdout": "PR: https://github.com/acme/app/pull/9\nreviewers-ok",
                      "gitOperation": ["pr": ["number": 9, "url": "https://github.com/acme/app/pull/9", "action": "created"]]]),
                user(["stdout": "Merged", "gitOperation": ["pr": ["number": 2, "url": "https://github.com/acme/app/pull/2", "action": "merged"]]]),
            ]
            Scratch.write(lines.joined(separator: "\n") + "\n", to: file)
            let found = Set(Outputs.read([file], spec: spec).outputs.map(\.target))
            #expect(found == ["https://docs.example.com/x", "https://github.com/acme/app/pull/9", "https://github.com/acme/app/pull/2"])
        }
    }

    @Test func readsConversations() {
        #expect(ClaudeOutputs.readsConversations(["command": "cd ~/.claude-personal/projects && ls"]))
        #expect(ClaudeOutputs.readsConversations(["file_path": "/Users/u/.claude/projects/-x/abc.jsonl"]))
        #expect(ClaudeOutputs.readsConversations(["pattern": "ebay", "path": "/Users/u/.claude/sessions"]))
        #expect(!ClaudeOutputs.readsConversations(["command": "ls ~/.claude/settings.json"]))
        #expect(!ClaudeOutputs.readsConversations(["command": "cat projects/notes.jsonl"]))
        #expect(!ClaudeOutputs.readsConversations(["file_path": "/Users/u/.claude/projects/-x/abc/tool-results/b1.txt"]),
                "a long result of its own, saved aside")
        #expect(!ClaudeOutputs.readsConversations(["file_path": "/Users/u/.claude/projects/-x/memory/a-fact.md"]))
        #expect(!ClaudeOutputs.readsConversations(["file_path": "/work/app/.claude/worktrees/w/src/projects/a.swift"]))
        #expect(!ClaudeOutputs.readsConversations(["file_path": "/work/app/explainer.html",
                                                    "content": "Conversations are in ~/.claude/projects/<folder>/<id>.jsonl"]),
                "what it writes is not read")
    }

    @Test func publishingIsNotQuoting() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            let lines = [
                assistant([["type": "tool_use", "id": "p1", "name": "mcp__claude-artifacts__publish_files",
                            "input": ["files": [["as": "index.html", "path": "/tmp/x/index.html"]], "command": "see ~/.claude/projects"]]]),
                user(["url": "https://claude.ai/artifact/Pub1", "title": "How it reads ~/.claude/projects"],
                     content: [["type": "tool_result", "tool_use_id": "p1", "content": "Published https://claude.ai/artifact/Pub1"]]),
            ]
            Scratch.write(lines.joined(separator: "\n") + "\n", to: file)
            #expect(Outputs.read([file], spec: spec).outputs.map(\.target) == ["https://claude.ai/artifact/Pub1"])
        }
    }

    @Test func readsOnlyWhatWasAdded() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            let first = assistant([["type": "text", "text": "https://one.example.com"]])
            let second = assistant([["type": "text", "text": "https://two.example.com"]], at: "2026-12-01T11:00:00.000Z")
            // The second line is still being written.
            Scratch.write(first + "\n" + second.prefix(40), to: file)
            #expect(Outputs.read([file], spec: spec).outputs.map(\.target) == ["https://one.example.com"])
            let handle = try #require(FileHandle(forWritingAtPath: file))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((second.dropFirst(40) + "\n").utf8))
            try handle.close()
            #expect(Outputs.read([file], spec: spec).outputs.map(\.target) == ["https://two.example.com", "https://one.example.com"])
            // Written again from the start: read again from the start.
            Scratch.write(second + "\n", to: file)
            #expect(Outputs.read([file], spec: spec).outputs.map(\.target) == ["https://two.example.com"])
        }
    }

    @Test func ownFiles() throws {
        try Scratch.folder { folder in
            let environment = line(["type": "attachment", "timestamp": "2026-12-01T09:00:00.000Z",
                                    "attachment": ["type": "environment", "snapshot": ["scratchpadDirectory": "/private/tmp/claude-501/s/1/scratchpad"]]])
            func wrote(_ path: String) -> String { user(["type": "create", "filePath": path, "structuredPatch": []]) }
            let file = folder + "/s.jsonl"
            func read(_ path: String, _ id: String) -> String {
                assistant([["type": "tool_use", "id": id, "name": "Read", "input": ["file_path": path]]])
            }
            let memory = "/home/u/.claude/projects/-work-app/memory"
            Scratch.write([environment, wrote("/tmp/claude-501/s/1/scratchpad/probe.sh"), wrote("/home/u/.claude/plans/plan.md"),
                           wrote("/work/app/NOTES.md"), read("/private/tmp/claude-501/s/1/scratchpad/out.png", "r"),
                           wrote(memory + "/MEMORY.md"), read(memory + "/a-fact.md", "m"), read("/home/u/.claude/plans/old.md", "p"),
                           wrote("/home/u/.claude/settings.json")]
                .joined(separator: "\n") + "\n", to: file)
            let own = ClaudeOutputs.folders("/home/u/.claude/projects/-work-app/s.jsonl", root: "/home/u/.claude")
            #expect(own == [memory, "/home/u/.claude/plans"])
            let reading = Outputs.read([file], spec: spec, own: own + ["/home/u/.claude"])
            #expect(!reading.outputs.contains { $0.kind == .workspace }, "the workspace itself is not listed")
            #expect(reading.own == [
                "/tmp/claude-501/s/1/scratchpad/probe.sh": "/private/tmp/claude-501/s/1/scratchpad",
                "/private/tmp/claude-501/s/1/scratchpad/out.png": "/private/tmp/claude-501/s/1/scratchpad",
                // Changed or read, by the deepest of its own folders it is in.
                "/home/u/.claude/plans/plan.md": "/home/u/.claude/plans",
                "/home/u/.claude/plans/old.md": "/home/u/.claude/plans",
                memory + "/MEMORY.md": memory,
                memory + "/a-fact.md": memory,
                "/home/u/.claude/settings.json": "/home/u/.claude",
            ])
            #expect(OutputRow.describe(AgentOutput(kind: .read, target: memory + "/a-fact.md"), in: memory).detail == "memory")
            #expect(OutputRow.describe(AgentOutput(kind: .changed, target: "/home/u/.claude/plans/plan.md"), in: "/home/u/.claude/plans").detail == "plans")
            #expect(reading.own["/work/app/NOTES.md"] == nil)
            #expect(reading.code.isEmpty)
        }
        #expect(Outputs.path("/tmp/a/b", isIn: "/private/tmp/a"))
        #expect(Outputs.path("/private/tmp/a", isIn: "/tmp/a"))
        #expect(!Outputs.path("/tmp/ab", isIn: "/tmp/a"))
        #expect(OutputRow.describe(AgentOutput(kind: .changed, target: "/home/u/.claude/plans/plan.md"), in: "/home/u/.claude").detail == ".claude/plans")
        #expect(OutputRow.describe(AgentOutput(kind: .changed, target: "/tmp/c/s/scratchpad/probe.sh"), in: "/private/tmp/c/s/scratchpad").detail == "scratchpad")
    }

    @Test func artifactTitles() throws {
        try Scratch.folder { folder in
            func call(_ id: String, _ name: String, _ input: [String: Any], at time: String) -> String {
                assistant([["type": "tool_use", "id": id, "name": name, "input": input]], at: time)
            }
            func result(_ id: String, _ text: String, _ structured: Any, at time: String) -> String {
                line(["type": "user", "cwd": "/work/app", "timestamp": time, "toolUseResult": structured,
                      "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": text]]]])
            }
            let mcp = #"{"slug":"s1","title":"Field Notes","url":"https://claude.ai/artifact/Mcp1"}"#
            let conversation = [
                call("a1", "Artifact", ["action": "publish", "file_path": "/tmp/s/page.html"], at: "2026-12-01T10:00:00.000Z"),
                result("a1", "Published /tmp/s/page.html at https://claude.ai/artifact/Own1",
                       ["url": "https://claude.ai/artifact/Own1", "title": "Cover Dimensions", "path": "/tmp/s/page.html"], at: "2026-12-01T10:00:01.000Z"),
                call("m1", "mcp__claude-artifacts__publish_version", ["title": "Field Notes", "content": "<!DOCTYPE html>"], at: "2026-12-01T10:01:00.000Z"),
                // Its answer in two parts: the JSON, then a note.
                line(["type": "user", "cwd": "/work/app", "timestamp": "2026-12-01T10:01:01.000Z", "toolUseResult": [["type": "text", "text": mcp]],
                      "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "m1",
                                                                 "content": [["type": "text", "text": mcp], ["type": "text", "text": "Share it when ready."]]]]]]),
                // Published again, saying only the link: the title stays.
                call("a2", "Artifact", ["action": "publish", "file_path": "/tmp/s/page.html"], at: "2026-12-01T11:00:00.000Z"),
                result("a2", "Published at https://claude.ai/artifact/Own1", "Published", at: "2026-12-01T11:00:01.000Z"),
            ]
            let file = folder + "/s.jsonl"
            Scratch.write(conversation.joined(separator: "\n") + "\n", to: file)
            let artifacts = Outputs.read([file], spec: spec).outputs.filter { $0.kind == .artifact }
            #expect(artifacts.map(\.target) == ["https://claude.ai/artifact/Own1", "https://claude.ai/artifact/Mcp1"])
            #expect(artifacts.map(\.title) == ["Cover Dimensions", "Field Notes"])
            #expect(OutputRow.describe(artifacts[0]) == ("Cover Dimensions", "claude.ai"))
            #expect(OutputRow.describe(AgentOutput(kind: .artifact, target: "https://claude.ai/artifact/AbCdEfGhIj")).title == "Artifact AbCdEfGh")
        }
    }

    @Test func publishing() {
        #expect(ClaudeOutputs.publishes("Artifact", action: "publish"))
        #expect(!ClaudeOutputs.publishes("Artifact", action: "quickstart"), "its guide lists templates")
        #expect(!ClaudeOutputs.publishes("Artifact"))
        #expect(ClaudeOutputs.publishes("mcp__claude-artifacts__publish_files"))
        #expect(ClaudeOutputs.publishes("mcp__claude-artifacts__edit_version"))
        #expect(!ClaudeOutputs.publishes("mcp__claude-artifacts__read_artifact"))
        #expect(!ClaudeOutputs.publishes("mcp__claude-artifacts__list_artifacts"))
        #expect(!ClaudeOutputs.publishes("Bash"))
    }

    @Test func subAgents() throws {
        try Scratch.folder { folder in
            let file = folder + "/abc.jsonl"
            Scratch.write("", to: file)
            Scratch.write("", to: folder + "/abc/subagents/agent-1.jsonl")
            Scratch.write("{}", to: folder + "/abc/subagents/agent-1.meta.json")
            #expect(ClaudeOutputs.subAgents(of: file) == [folder + "/abc/subagents/agent-1.jsonl"])
        }
    }
}

/// Code the Git tab shows is left out of the outputs; what a person reads
/// or opens stays, in a repository or not.
@Suite struct CodeOrContent {
    @Test(arguments: ["a.swift", "a.ts", "a.tsx", "a.go", "a.rs", "a.json", "a.yaml", "a.html", "a.css", "Makefile", ".gitignore", "a.lock"])
    func code(_ name: String) {
        #expect(CodeChanges.isCode("/r/\(name)"))
    }

    @Test(arguments: ["README.md", "notes.txt", "data.csv", "shot.png", "icon.svg", "report.pdf", "film.mp4", "letter.docx",
                      "guide.rst", "part.stl", "bundle.zip", "Run.LOG"])
    func content(_ name: String) {
        #expect(!CodeChanges.isCode("/r/\(name)"))
    }

    /// What a file is, for the order of what an agent named.
    @Test func ranked() {
        for name in ["a.pdf", "a.png", "a.mp4", "a.docx", "a.xlsx", "a.zip", "a.svg"] { #expect(CodeChanges.rank("/r/\(name)") == 0, "\(name)") }
        for name in ["a.md", "a.txt", "a.rst", "A.MD"] { #expect(CodeChanges.rank("/r/\(name)") == 1, "\(name)") }
        for name in ["a.swift", "a.json", "a.toml", "a.html", "Makefile"] { #expect(CodeChanges.rank("/r/\(name)") == 2, "\(name)") }
    }

    @Test func inRepositories() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            let repo = folder + "/repo"
            func setUp(_ arguments: [String]) { Scratch.run(git, ["-c", "user.name=t", "-c", "user.email=t@t"] + arguments, in: repo) }
            Scratch.write("build/\n", to: repo + "/.gitignore")
            Scratch.write("x", to: repo + "/src/a.ts")
            Scratch.write("x", to: repo + "/build/out.js")
            Scratch.write("x", to: repo + "/build/kept.js")
            Scratch.write("x", to: folder + "/loose/tool.swift")
            setUp(["init", "-q"])
            setUp(["add", "-f", "build/kept.js"])
            #expect(Worktree.top(of: repo + "/src") == repo)
            #expect(Worktree.top(of: folder + "/loose") == nil)

            let paths = [repo + "/src/a.ts", repo + "/build/out.js", repo + "/build/kept.js", repo + "/README.md",
                         repo + "/src/gone.ts", folder + "/loose/tool.swift"]
            let code = CodeChanges.repositories(of: paths)
            #expect(code == [repo + "/src/a.ts": repo, repo + "/build/kept.js": repo, repo + "/src/gone.ts": repo],
                    "ignored, content and files in no repository are outputs; a tracked file is code even where ignored, a deleted one too")
            // Asked once: the answer is kept.
            try FileManager.default.removeItem(atPath: repo + "/.gitignore")
            #expect(CodeChanges.repositories(of: paths) == code)
        }
    }

    /// Every answer about code names some of it: code and folders in a
    /// repository are not what it made for the person, unless git ignores
    /// them, as it does what a build makes.
    @Test func namedInARepository() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            let repo = folder + "/repo"
            Scratch.write("dist/\n", to: repo + "/.gitignore")
            Scratch.write("x", to: repo + "/src/app.py")
            Scratch.write("x", to: repo + "/docs/guide.md")
            Scratch.write("x", to: repo + "/dist/site/index.html")
            Scratch.run(git, ["init", "-q"], in: repo)
            let text = "Changed `src/app.py` in `src/`, wrote `docs/guide.md`, and built `dist/site/index.html` into `dist/site/`."
            let object: [String: Any] = ["type": "assistant", "cwd": repo, "timestamp": "2026-12-01T10:00:00.000Z",
                                         "message": ["role": "assistant", "content": [["type": "text", "text": text],
                                                                                       ["type": "tool_use", "id": "t1", "name": "Read", "input": ["file_path": repo + "/src/app.py"]]]]]
            let file = folder + "/s.jsonl"
            Scratch.write(String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes), as: UTF8.self) + "\n", to: file)
            let reading = Outputs.read([file], spec: OutputsSpec.all[.claudeCode]!)
            #expect(Set(reading.outputs.map { "\($0.kind) \($0.target)" }) == [
                "named \(repo)/docs/guide.md",
                "named \(repo)/dist/site/index.html",
                "named \(repo)/dist/site",
                "read \(repo)/src/app.py",
            ], "the code it named is still what it read")
            #expect(reading.folders == [repo + "/dist/site"])
        }
    }

    @Test func leftOutOfTheReading() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            let repo = folder + "/repo"
            func wrote(_ path: String) -> String {
                let object: [String: Any] = ["type": "user", "cwd": repo, "timestamp": "2026-12-01T10:01:00.000Z",
                                             "toolUseResult": ["type": "create", "filePath": path, "structuredPatch": []]]
                return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes), as: UTF8.self)
            }
            Scratch.write("x", to: repo + "/app.py")
            Scratch.write("x", to: repo + "/CHANGES.md")
            Scratch.write("x", to: folder + "/report.html")
            Scratch.run(git, ["init", "-q"], in: repo)
            let file = folder + "/s.jsonl"
            Scratch.write([wrote(repo + "/app.py"), wrote(repo + "/CHANGES.md"), wrote(folder + "/report.html")].joined(separator: "\n") + "\n", to: file)
            let reading = Outputs.read([file], spec: OutputsSpec.all[.claudeCode]!)
            #expect(Set(reading.outputs.map(\.target)) == [repo + "/CHANGES.md", folder + "/report.html"])
            #expect(reading.code == [repo: 1])
        }
    }
}

/// The Git tab shows the terminal's repository and every one its agent
/// changed a file in.
@Suite struct InvolvedRepositories {
    @Test func listed() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            for name in ["beta", "alpha"] {
                Scratch.write("x", to: "\(folder)/\(name)/src/a.swift")
                Scratch.run(git, ["init", "-q"], in: "\(folder)/\(name)")
            }
            Scratch.write("", to: folder + "/plain/notes.txt")
            let involved: Set = [folder + "/beta", folder + "/alpha"]

            let outside = GitPanel.repositories(of: folder + "/plain", involved: involved)
            #expect(outside.map { ($0.root as NSString).lastPathComponent } == ["alpha", "beta"], "by name, when the folder is in none")

            let inside = GitPanel.repositories(of: folder + "/beta/src", involved: involved)
            #expect(inside.map { ($0.root as NSString).lastPathComponent } == ["beta", "alpha"], "the terminal's first, once")
        }
    }

    @Test func fromTheReading() throws {
        let git = try #require(Scratch.find("git"))
        try Scratch.folder { folder in
            let (docs, built) = (folder + "/docs", folder + "/built")
            Scratch.write("x", to: docs + "/GUIDE.md")
            Scratch.write("out/\n", to: built + "/.gitignore")
            Scratch.write("x", to: built + "/out/report.pdf")
            Scratch.run(git, ["init", "-q"], in: docs)
            Scratch.run(git, ["init", "-q"], in: built)
            func wrote(_ path: String) -> String {
                let object: [String: Any] = ["type": "user", "timestamp": "2026-12-01T10:01:00.000Z",
                                             "toolUseResult": ["type": "create", "filePath": path, "structuredPatch": []]]
                return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes), as: UTF8.self)
            }
            let file = folder + "/s.jsonl"
            Scratch.write(wrote(docs + "/GUIDE.md") + "\n" + wrote(built + "/out/report.pdf") + "\n", to: file)
            let reading = Outputs.read([file], spec: OutputsSpec.all[.claudeCode]!)
            #expect(reading.repositories == [docs], "a doc's repository is involved; one where only an ignored file changed is not")
            #expect(reading.code.isEmpty)
        }
    }
}

/// The Git tab's pull requests from the end of a conversation, without
/// reading the rest of it.
@Suite struct LatestPullRequests {
    private let spec = OutputsSpec.all[.claudeCode]!

    private func prLink(_ number: Int, at time: String = "2026-12-01T10:02:00.000Z") -> String {
        #"{"type":"pr-link","prNumber":\#(number),"prUrl":"https://github.com/acme/app/pull/\#(number)","prRepository":"acme/app","timestamp":"\#(time)"}"# + "\n"
    }

    /// A line of tool output, as most of a conversation is.
    private func filler(_ bytes: Int) -> String {
        #"{"type":"user","toolUseResult":{"stdout":""# + String(repeating: "x", count: max(0, bytes - 50)) + "\"}}\n"
    }

    @Test func fromTheEnd() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            // One far back, past what is read from the end, and the latest
            // with a few megabytes of tool output after it.
            var text = prLink(3) + String(repeating: filler(100_000), count: 50) + prLink(4, at: "2026-12-01T11:00:00.000Z")
            text += String(repeating: filler(100_000), count: 20)
            Scratch.write(text, to: file)
            #expect(LatestLog.shared.read(file, spec: spec).map(\.target) == ["https://github.com/acme/app/pull/4"])

            // What is added after is read, and only that.
            let handle = try #require(FileHandle(forWritingAtPath: file))
            handle.seekToEndOfFile()
            handle.write(Data(prLink(5, at: "2026-12-01T12:00:00.000Z").utf8))
            try handle.close()
            #expect(Set(LatestLog.shared.read(file, spec: spec).map(\.target))
                == ["https://github.com/acme/app/pull/4", "https://github.com/acme/app/pull/5"])
        }
    }

    /// A record across where one step back from the end begins is read
    /// whole, from the next step, not taken as found and left out.
    @Test func cutByAStep() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            // The first step begins one byte into the record, after its `{`:
            // its marker is in the step, but not its line's start.
            let record = prLink(7)
            let head = #"{"type":"user","toolUseResult":{"stdout":""#, tail = "\"}}\n"
            let room = Int(LatestLog.step) + 1 - record.utf8.count - head.utf8.count - tail.utf8.count
            let text = record + head + String(repeating: "x", count: room) + tail
            #expect(text.utf8.count == Int(LatestLog.step) + 1)
            Scratch.write(text, to: file)
            #expect(LatestLog.shared.read(file, spec: spec).map(\.target) == ["https://github.com/acme/app/pull/7"])
        }
    }

    @Test func noneWithin() throws {
        try Scratch.folder { folder in
            let file = folder + "/s.jsonl"
            Scratch.write(String(repeating: filler(100_000), count: 3), to: file)
            #expect(LatestLog.shared.read(file, spec: spec).isEmpty)
            // A line not ended yet is kept for the next look.
            let handle = try #require(FileHandle(forWritingAtPath: file))
            handle.seekToEndOfFile()
            let record = prLink(8)
            handle.write(Data(record.dropLast(40).utf8))
            #expect(LatestLog.shared.read(file, spec: spec).isEmpty)
            handle.write(Data(record.suffix(40).utf8))
            try handle.close()
            #expect(LatestLog.shared.read(file, spec: spec).map(\.target) == ["https://github.com/acme/app/pull/8"])
        }
    }
}
