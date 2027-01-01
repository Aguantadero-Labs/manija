import Foundation
@testable import Manija
import Testing

@Suite struct Quoting {
    /// Words that mean something to one shell or another.
    static let words = [
        "plain", "with space", "it's", "a\\", "back\\slash", "\\'", "'\\''", "'", "\\", "$HOME", "`id`", "$(id)",
        "!!", "!$", "Don't stop!", "*", "~", "=cmd", "a;b", "a|b", "a&b", "\"q\"", "{a,b}", "#hash", "--model=opus", "ünïcode ✳", "%1", "",
        #"{"statusLine":{"command":"printf \"%s\\n\""}}"#,
    ]

    /// Every word comes back as it was, in each shell the command may be typed into.
    @Test(arguments: ["zsh", "bash", "sh", "dash", "ksh", "tcsh", "fish"])
    func readsBackUnchanged(shell: String) throws {
        guard let path = Scratch.find(shell) else { return }
        let flags = ["zsh": ["-f"], "bash": ["--norc", "--noprofile"], "tcsh": ["-f"], "fish": ["--no-config"]][shell] ?? []
        let script = "printf '%s\\n' " + Self.words.map(AgentResume.quoted).joined(separator: " ")
        let output = try #require(Scratch.run(path, flags + ["-c", script]))
        #expect(output.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init) == Self.words)
    }

    /// A backslash closing a quoted part was enough for fish to run the next word.
    @Test func backslashDoesNotEndTheQuote() {
        #expect(AgentResume.quoted("a\\") == #"'a'\\''"#)
        #expect(AgentResume.quoted("it's") == #"'it'\''s'"#)
        #expect(AgentResume.quoted("--model=opus") == "--model=opus")
        #expect(AgentResume.quoted("=cmd") == "'=cmd'")
    }

    /// tcsh expands `!` as history even inside single quotes.
    @Test func bangIsOutsideTheQuotes() {
        #expect(AgentResume.quoted("hi!") == #"'hi'\!''"#)
    }
}

@Suite struct Starting {
    private func record(_ command: [String], environment: [String: String] = [:], unset: [String]? = nil, agent: String = "Claude Code") -> AgentResume {
        AgentResume(agent: agent, command: command, environment: environment, folder: "/tmp/work", secrets: nil, unset: unset)
    }

    @Test func soundCommands() {
        #expect(record(["claude", "--resume", "abc12345"]).isSound)
        #expect(record(["/Users/x/.local/share/claude/versions/2.1.0", "--resume", "abc12345"]).isSound)
        #expect(record(["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js", "--resume", "abc12345"]).isSound)
        #expect(record(["node", "--max-old-space-size=8192", "/usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js"] + resume).isSound)
        #expect(record(["node22", "/x/node_modules/@anthropic-ai/claude-code/cli.js"] + resume).isSound)
        #expect(record(["node", "/opt/homebrew/bin/npx", "@openai/codex", "resume", "abc12345"], agent: "Codex").isSound)
        #expect(record(["claude"] + resume, environment: ["CLAUDE_CONFIG_DIR": "/a", "HOME": "/h", "AWS_PROFILE": "p"], unset: ["CLAUDE_CONFIG_DIR"]).isSound)
        // The options each agent has passed again, with their values, where its resume puts them.
        #expect(record(["claude", "--model", "opus", "--add-dir", "/a", "/b", "--verbose", "--effort=high"] + resume).isSound)
        #expect(record(["claude", "--append-system-prompt", "--not an option", "--resume", "abc12345"]).isSound)
        #expect(record(["codex", "resume", "abc12345", "--model", "gpt", "-c", "a=b", "--yolo"], agent: "Codex").isSound)
        #expect(record(["pi", "--thinking", "high", "--session", "/Users/x/.pi/sessions/a.jsonl"], agent: "Pi").isSound)
    }

    /// The words that resume a Claude Code session.
    private let resume = ["--resume", "abc12345"]

    /// What follows the launcher is the session and the options passed
    /// again, and nothing the agent would act on when it is typed.
    @Test func onlyWhatARecordIsMadeOf() {
        #expect(!record(["claude"]).isSound, "no session to resume")
        #expect(!record(["claude", "--resume"]).isSound)
        #expect(!record(["claude", "delete everything here", "--resume", "abc12345"]).isSound, "a prompt")
        #expect(!record(["claude", "-p", "do it", "--resume", "abc12345"]).isSound, "an option it never passes again")
        #expect(!record(["claude", "--dangerously-skip-permissions", "rm -rf ~", "--resume", "abc12345"]).isSound)
        #expect(!record(["claude", "--model", "opus", "--", "a prompt", "--resume", "abc12345"]).isSound)
        #expect(!record(["claude", "--resume", "abc12345", "and more"]).isSound)
        #expect(!record(["claude", "--resume", "$(id)"]).isSound, "not a session's name")
        #expect(!record(["claude", "--session", "abc12345"]).isSound, "another agent's words")
        #expect(!record(["codex", "exec", "abc12345"], agent: "Codex").isSound)
        #expect(!record(["codex", "resume", "abc12345", "then a prompt"], agent: "Codex").isSound)
        #expect(!record(["codex", "--yolo", "resume", "abc12345"], agent: "Codex").isSound, "its session goes first")
        // By name or by its whole path, and never a word `env` would take for a variable.
        #expect(!record(["./claude"] + resume).isSound)
        #expect(!record(["bin/claude"] + resume).isSound)
        #expect(!record(["X=/claude"] + resume).isSound)
    }

    /// The state file is not a way to have anything but an agent typed.
    @Test func unsoundCommands() {
        #expect(!record([]).isSound)
        #expect(!record(["claude"], agent: "Nobody").isSound)
        #expect(!record(["claude"], agent: "Gemini CLI").isSound, "no resume for it, so nothing it would have written")
        #expect(!record(["sh", "-c", "touch /tmp/x", "claude"]).isSound)
        #expect(!record(["node", "/tmp/evil.js", "claude"]).isSound)
        #expect(!record(["node", "-e", "require('child_process')", "claude"]).isSound)
        #expect(!record(["node", "--require=/tmp/evil.js", "/x/node_modules/@anthropic-ai/claude-code/cli.js"]).isSound)
        #expect(!record(["node", "--import", "/x/node_modules/@anthropic-ai/claude-code/cli.js"]).isSound)
        #expect(!record(["node", "--inspect=0.0.0.0:9229", "/x/cli.js", "claude"]).isSound)
        #expect(!record(["python3", "-c", "evil", "claude"]).isSound)
        #expect(!record(["node", "claude"] + resume).isSound, "a name alone is a file of the folder to an interpreter")
        #expect(!record(["node", "npx", "@openai/codex", "resume", "abc12345"], agent: "Codex").isSound)
        #expect(!record(["claude", "--append-system-prompt", "--resume", "abc12345"]).isSound, "the option would take --resume for its value")
        #expect(!record(["claude", "--resume", "/tmp/any text"]).isSound, "a path is no session of an agent that goes by ids")
        #expect(!record(["pi", "--session", "/tmp/any text"], agent: "Pi").isSound)
        #expect(!record(["pi", "--session", "/Users/x/.pi/sessions/../../../../tmp/a.jsonl"], agent: "Pi").isSound)
        #expect(!record(["env", "claude"] + resume).isSound)
        #expect(!record(["claude"] + resume, environment: ["NODE_OPTIONS": "--require /tmp/evil.js"]).isSound)
        #expect(!record(["claude"] + resume, environment: ["PATH": "/tmp/evil"]).isSound)
        #expect(!record(["claude"] + resume, environment: ["DYLD_INSERT_LIBRARIES": "/tmp/x.dylib"]).isSound)
        #expect(!record(["claude"] + resume, environment: ["OPENAI_API_KEY": "sk"], agent: "Claude Code").isSound)
        #expect(!record(["claude"] + resume, environment: ["ANTHROPIC_API_KEY": "sk"]).isSound, "a credential's value is never saved")
        #expect(!record(["claude"] + resume, unset: ["PATH"]).isSound)
        #expect(record(["claude"] + resume).commandLine(from: "/") != nil)
        #expect(record(["sh", "-c", "x", "claude"] + resume).commandLine(from: "/") == nil)
    }

    @Test func commandLine() {
        let line = record(["claude", "--append-system-prompt", "it's \\", "--resume", "abc12345"],
                          environment: ["CLAUDE_CONFIG_DIR": "/Users/x/.claude work"], unset: ["CLAUDE_CONFIG_DIR"])
            .commandLine(from: "/elsewhere")
        #expect(line == #"cd /tmp/work && env -u CLAUDE_CONFIG_DIR CLAUDE_CONFIG_DIR='/Users/x/.claude work' claude --append-system-prompt 'it'\''s '\\'' --resume abc12345"#)
        #expect(record(["claude"] + resume).commandLine(from: "/tmp/work") == "claude --resume abc12345")
        #expect(record(["claude", "--model", "line\nbreak"] + resume).commandLine(from: "/") == nil)
        #expect(record(["claude", "--model", "a\u{2028}b"] + resume).commandLine(from: "/") == nil)
        #expect(record(["claude"] + resume, environment: ["CLAUDE_X": "a\u{1B}b"]).commandLine(from: "/") == nil)
    }

    /// An option whose value holds a login is named and left out, as a
    /// credential in the environment is.
    @Test func optionsThatHoldALoginAreLeftOut() {
        let flags = Flags.parse(
            ["--model", "opus", "--settings", #"{"env":{"ANTHROPIC_API_KEY":"sk-ant-api03-aaaaaaaaaaaaaaaaaaaa"}}"#,
             "--mcp-config", "/Users/x/mcp.json", #"{"mcpServers":{"a":{"url":"https://a","headers":{"X":"y"}}}}"#,
             "--append-system-prompt", "Mind the token budget", "--add-dir=/a"],
            keeping: Flags.claude
        )
        let (kept, withheld) = AgentResume.withoutSecrets(flags.groups)
        #expect(kept == ["--model", "opus", "--append-system-prompt", "Mind the token budget", "--add-dir=/a"])
        #expect(withheld == ["--settings", "--mcp-config"])

        #expect(AgentResume.holdsSecret("model_providers.mine.api_key=abc"))
        #expect(AgentResume.holdsSecret("Authorization: Bearer abcdefghijklmnop"))
        #expect(AgentResume.holdsSecret("https://user:hunter2@example.com/mcp"))
        #expect(AgentResume.holdsSecret("ghp_abcdefghijklmnopqrstuvwxyz0123456789"))
        #expect(AgentResume.holdsSecret(#"{"accessToken": "x"}"#))
        #expect(!AgentResume.holdsSecret("model_reasoning_effort=high"))
        #expect(!AgentResume.holdsSecret(#"{"max_tokens": 4000, "statusLine": {"command": "x"}}"#))
        #expect(!AgentResume.holdsSecret("/Users/x/keys/token.json"), "a file is named, not read")
        #expect(!AgentResume.holdsSecret("https://example.com/mcp"))
        #expect(!AgentResume.holdsSecret("opus"))
        #expect(AgentResume.holdsSecret("token=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.c2lnbmF0dXJlLWhlcmU"))
        #expect(AgentResume.holdsSecret("--proxy=socks5://me:hunter2@10.0.0.1:1080"))
        // A long value with nothing in it is gone over once, not once for
        // every place in it: this took minutes.
        let long = String(repeating: "0123456789abcdef-eyJ.", count: 20000)
        let clock = ContinuousClock()
        var held = true
        let taken = clock.measure { held = AgentResume.holdsSecret(long) }
        #expect(!held)
        #expect(taken < .seconds(5))
    }

    /// The state says which folders are worked in and how each agent is
    /// started: it is its owner's alone to read.
    @Test func stateIsWrittenForItsOwnerAlone() throws {
        try Scratch.folder { folder in
            let file = URL(fileURLWithPath: folder + "/state.json")
            #expect(AppSnapshot.write(Data("one".utf8), to: file))
            #expect(AppSnapshot.write(Data("two".utf8), to: file), "over the one before")
            #expect(try String(contentsOf: file, encoding: .utf8) == "two")
            let mode = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
            #expect(mode == 0o600)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder) == ["state.json"], "nothing left beside it")
        }
    }
}

@Suite struct Capturing {
    private let claude = AgentConfig.all[.claudeCode]!

    @Test func credentialsAreKnownByTheirWords() {
        #expect(AgentConfig.isCredential("ANTHROPIC_API_KEY"))
        #expect(AgentConfig.isCredential("ANTHROPIC_AUTH_TOKEN"))
        #expect(AgentConfig.isCredential("CLAUDE_CODE_OAUTH_TOKEN"))
        #expect(AgentConfig.isCredential("ANTHROPIC_CUSTOM_HEADERS"))
        #expect(AgentConfig.isCredential("CURSOR_API_KEY"))
        #expect(!AgentConfig.isCredential("CLAUDE_CODE_MAX_OUTPUT_TOKENS"))
        #expect(!AgentConfig.isCredential("CLAUDE_CONFIG_DIR"))
        #expect(!AgentConfig.isCredential("CLAUDE_CODE_KEYCHAIN_SERVICE"))
    }

    @Test func accountEnvironment() {
        let process = [
            "CLAUDE_CONFIG_DIR": "/Users/x/.claude-work",
            "CLAUDE_CODE_MAX_OUTPUT_TOKENS": "64000",
            "ANTHROPIC_API_KEY": "sk-secret",
            "ANTHROPIC_CUSTOM_HEADERS": "Authorization: Bearer secret",
            "ANTHROPIC_MODEL": "same-as-app",
            "CLAUDECODE": "1",
            "CLAUDE_CODE_SESSION_ID": "s",
            "OPENAI_API_KEY": "not-claude's",
            "PATH": "/bin",
            "HOME": "/Users/other",
        ]
        let own = ["ANTHROPIC_MODEL": "same-as-app", "PATH": "/bin"]
        let (kept, secrets, unset) = AgentResume.accountEnvironment(process, for: claude, own: own, home: "/Users/x")
        #expect(kept == [
            "CLAUDE_CONFIG_DIR": "/Users/x/.claude-work",
            "CLAUDE_CODE_MAX_OUTPUT_TOKENS": "64000",
            "HOME": "/Users/other",
        ])
        #expect(secrets == ["ANTHROPIC_API_KEY", "ANTHROPIC_CUSTOM_HEADERS"])
        #expect(unset.isEmpty)
        // Under the default account while the app has another one set.
        let (_, _, cleared) = AgentResume.accountEnvironment([:], for: claude, own: ["CLAUDE_CONFIG_DIR": "/a"], home: "/h")
        #expect(cleared == ["CLAUDE_CONFIG_DIR"])
    }

    @Test func flags() {
        let flags = Flags.parse(
            ["--model", "opus", "--resume", "abc12345", "--add-dir", "a", "b", "--verbose", "--effort=high", "hello", "--", "--model", "x"],
            keeping: Flags.claude, valued: ["--resume"]
        )
        #expect(flags.kept == ["--model", "opus", "--add-dir", "a", "b", "--verbose", "--effort=high"])
        #expect(flags.positionals == ["hello"])
        #expect(flags.value("--resume") == "abc12345")
        #expect(flags.value("--effort") == "high")
        #expect(flags.has("--verbose"))
        #expect(!flags.has("--print"))
    }

    @Test func sessionNames() {
        #expect(AgentResume.sessionID("0b7c3c5e-1f6f-4a51-9d6e-0d6c3f1f2a3b") != nil)
        #expect(AgentResume.sessionID("short") == nil)
        #expect(AgentResume.sessionID("-rf-something-long") == nil)
        #expect(AgentResume.sessionID("a/../../etc/passwd") == nil)
        #expect(Stores.codexSession(inRollout: "/h/.codex/sessions/2026/12/01/rollout-2026-12-01T10-00-00-0b7c3c5e-1f6f-4a51-9d6e-0d6c3f1f2a3b.jsonl")
            == "0b7c3c5e-1f6f-4a51-9d6e-0d6c3f1f2a3b")
        #expect(Stores.cursorChat(inStore: "/h/.cursor/chats/ws/0b7c3c5e-1f6f-4a51/store.db-wal") == "0b7c3c5e-1f6f-4a51")
        #expect(Stores.claudeProjectName("/Users/x/git/manija/.claude/worktrees/a b") == "-Users-x-git-manija--claude-worktrees-a-b")
    }

    @Test func claudeProjectIsFoundAndKept() {
        Scratch.folder { root in
            let session = "0b7c3c5e-1f6f-4a51-9d6e-0d6c3f1f2a3b"
            #expect(Stores.claudeProject(of: session, root: root) == nil)
            // Filed under a name that is not the folder's, so it has to be looked for.
            Scratch.write("{}\n", to: "\(root)/projects/elsewhere/\(session).jsonl")
            #expect(Stores.claudeProject(of: session, root: root) == nil, "a miss is kept for a while")
            #expect(Stores.claudeProject(of: session, root: root, fresh: true) == "\(root)/projects/elsewhere")
            #expect(Stores.claudeProject(of: session, root: root) == "\(root)/projects/elsewhere")
            // Where the agent ran is tried first.
            let other = "1b7c3c5e-1f6f-4a51-9d6e-0d6c3f1f2a3b"
            Scratch.write("{}\n", to: "\(root)/projects/-work-app/\(other).jsonl")
            #expect(Stores.claudeProject(of: other, root: root, near: ["/work/app"]) == "\(root)/projects/-work-app")
        }
    }

    /// The kernel's layout of a process's arguments, and one cut short.
    @Test func processArguments() {
        var bytes = withUnsafeBytes(of: Int32(2).littleEndian, Array.init)
        bytes += Array("/bin/tool\0\0\0tool\0--flag\0A=1\0B=two=2\0\0junk".utf8)
        let details = ProcessDetails(procArgs: bytes)
        #expect(details.executable == "/bin/tool")
        #expect(details.arguments == ["tool", "--flag"])
        #expect(details.environment == ["A": "1", "B": "two=2"])

        var short = withUnsafeBytes(of: Int32(5).littleEndian, Array.init)
        short += Array("/bin/tool".utf8)
        #expect(ProcessDetails(procArgs: short).executable == "/bin/tool")
        #expect(ProcessDetails(procArgs: [1, 0]).isEmpty)
    }

    /// Pi, as node, renames itself "pi": its arguments are written over with
    /// that name and zeros, and its environment is past them.
    @Test func argumentsWrittenOver() {
        var bytes = withUnsafeBytes(of: Int32(4).littleEndian, Array.init)
        bytes += Array("/opt/node\0pi".utf8) + [UInt8](repeating: 0, count: 40)
        bytes += Array("PI_CODING_AGENT_DIR=/x/pi\0TERM=xterm\0\0".utf8)
        let details = ProcessDetails(procArgs: bytes)
        #expect(details.executable == "/opt/node")
        #expect(details.arguments == ["pi"])
        #expect(details.environment == ["PI_CODING_AGENT_DIR": "/x/pi", "TERM": "xterm"])

        var empty = withUnsafeBytes(of: Int32(2).littleEndian, Array.init)
        empty += Array("/bin/tool\0tool\0--flag\0\0".utf8)
        #expect(ProcessDetails(procArgs: empty).arguments == ["tool", "--flag"], "an empty environment")
    }

    @Test func thisProcessCanBeRead() {
        let details = Agent.processDetails(getpid())
        #expect(!details.isEmpty)
        #expect(details.environment["HOME"] != nil)
        #expect(Agent.processDetails(-1).isEmpty)
    }
}

/// Claude Code's `procStart`, which tells a stale `sessions/<pid>.json` from
/// the live one.
@Suite struct ClaudeProcessStart {
    @Test func parsed() {
        let date = Stores.processStart("Fri Dec  4 23:08:59 2026")
        #expect(date == ISO8601DateFormatter().date(from: "2026-12-04T23:08:59Z"))
        #expect(Stores.processStart("Sat Nov 7 03:11:05 2026") == ISO8601DateFormatter().date(from: "2026-11-07T03:11:05Z"))
        #expect(Stores.processStart("yesterday") == nil)
    }
}

@Suite struct FileLooks {
    /// One `lstat` says of a file what `FileManager` says of it.
    @Test func datesAreTheFileManagers() throws {
        try Scratch.folder { folder in
            let path = folder + "/file.json"
            Scratch.write("twelve bytes", to: path)
            let dates = try #require(fileDates(path))
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            #expect(dates.size == 12)
            #expect(dates.size == (attributes[.size] as? NSNumber)?.uint64Value)
            let made = try #require(attributes[.creationDate] as? Date)
            let modified = try #require(attributes[.modificationDate] as? Date)
            #expect(abs(dates.made.timeIntervalSince(made)) < 0.001)
            #expect(abs(dates.modified.timeIntervalSince(modified)) < 0.001)
            #expect(fileDates(folder + "/none") == nil)
        }
    }

    /// A link is looked at itself, as `attributesOfItem` does: one to
    /// nothing is still there.
    @Test func aLinkIsNotFollowed() throws {
        try Scratch.folder { folder in
            try FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: folder + "/gone")
            #expect(fileDates(folder + "/link") != nil)
            #expect((try? FileManager.default.attributesOfItem(atPath: folder + "/link")) != nil)
        }
    }

    /// A process's start is read the same the second time, kept or not.
    @Test func processStartIsKept() {
        let start = Stores.processStart("Fri Dec  4 23:08:59 2026")
        #expect(start != nil)
        #expect(Stores.processStart("Fri Dec  4 23:08:59 2026") == start)
        #expect(Stores.processStart("Fri Dec 4 23:08:59 2026") == start)
        #expect(Stores.processStart("not a date") == nil)
        #expect(Stores.processStart("not a date") == nil)
    }
}
