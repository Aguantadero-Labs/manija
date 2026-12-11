import Foundation
@testable import Manija
import Testing

@Suite struct Background {
    /// The script Claude Code 2.1 gives `zsh -c` for each command, as `ps` showed it.
    private func script(_ quoted: String, snapshot: String = "/Users/x/.claude/shell-snapshots/snapshot-zsh-1-a.sh") -> String {
        "source \(snapshot) 2>/dev/null || true && \\builtin setopt NO_EXTENDED_GLOB 2>/dev/null || true && "
            + "{ \\builtin unalias -- 'which'; \\builtin unset -f -- 'which'; } >/dev/null 2>&1 || true && "
            + "eval \(quoted) < /dev/null && pwd -P >| /tmp/claude-3753-cwd"
    }

    @Test func theCommandIsTheWordHandedToEval() {
        #expect(ClaudeBackground.command(inScript: script("'while true; do sleep 300; echo tick; done'"))
            == "while true; do sleep 300; echo tick; done")
        // A quote in the command is closed, given in double quotes, and opened again.
        #expect(ClaudeBackground.command(inScript: script(#"'echo '"'"'it'"'"'s'"#)) == "echo 'it's")
        #expect(ClaudeBackground.command(inScript: script(#"'a && eval b'"#)) == "a && eval b")
        #expect(ClaudeBackground.firstWord(#""say \"hi\" \$HOME" rest"#) == #"say "hi" $HOME"#)
        #expect(ClaudeBackground.firstWord("'not closed") == nil)
        #expect(ClaudeBackground.command(inScript: "zsh -c 'sleep 1'") == nil)
    }

    @Test func aTaskIsNamedByItsOutputFile() {
        #expect(ClaudeBackground.taskID("/private/tmp/claude-501/-Users-x/abc/tasks/b8vp92q7e.output") == "b8vp92q7e")
        #expect(ClaudeBackground.taskID("/private/tmp/claude-501/-Users-x/abc/b8vp92q7e.output") == nil)
        #expect(ClaudeBackground.taskID("/private/tmp/tasks/notes.txt") == nil)
    }

    /// Lines as Claude Code writes them, cut to what is read.
    private let lines = [
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Bash","input":{"command":"sleep 600","description":"Wait for the build","run_in_background":true}}]}}"#,
        #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_1","type":"tool_result","content":"Command running in background with ID: b8vp92q7e."}]},"toolUseResult":{"stdout":"","backgroundTaskId":"b8vp92q7e"}}"#,
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_2","name":"Monitor","input":{"command":"tail -f log | grep --line-buffered ERROR","description":"errors in the log","timeout_ms":900000}}]}}"#,
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_3","name":"Bash","input":{"command":"ls","description":"List"}}]}}"#,
    ]

    private func launches() -> ClaudeBackground.Launches {
        var launches = ClaudeBackground.Launches()
        for line in lines { ClaudeBackground.fold(&launches, Data(line.utf8)) }
        return launches
    }

    @Test func theConversationSaysWhatWasSentToTheBackground() {
        let launches = launches()
        #expect(launches.calls.isEmpty)
        #expect(launches.tasks.values == ["b8vp92q7e": .init(command: "sleep 600", description: "Wait for the build")])
        #expect(launches.monitors == [.init(command: "tail -f log | grep --line-buffered ERROR", description: "errors in the log")])
    }

    @Test func aShellIsTakenForWhatTheConversationSaysItIs() {
        let launches = launches()
        let started = Date()
        let command = ClaudeBackground.task(
            pid: 1, shell: .init(command: "sleep 600", taskID: "b8vp92q7e", started: started), launches: launches
        )
        #expect(command.kind == .command && command.known && command.title == "Wait for the build")

        let monitor = ClaudeBackground.task(
            pid: 2, shell: .init(command: "tail -f log | grep --line-buffered ERROR", taskID: nil, started: started),
            launches: launches
        )
        #expect(monitor.kind == .monitor && monitor.known && monitor.title == "errors in the log")

        // The command a turn is waiting on: not known, and named by its command.
        let foreground = ClaudeBackground.task(
            pid: 3, shell: .init(command: "make test", taskID: "bzzz", started: started), launches: launches
        )
        #expect(foreground.kind == .command && !foreground.known && foreground.title == "make test")
    }

    /// A command the conversation does not record counts as left in the
    /// background only while nothing can be waiting on it: the agent's own
    /// turn, or a sub-agent, whose commands run under the agent while the
    /// agent itself is at its prompt.
    @Test func aCommandSomethingMayWaitOnIsNotLeftInTheBackground() {
        let started = Date()
        let recorded = BackgroundTask(id: 1, kind: .command, title: "Wait for the build", command: "sleep 600", started: started, known: true)
        let other = BackgroundTask(id: 2, kind: .command, title: "make test", command: "make test", started: started, known: false)
        let running = [recorded, other]

        // At its prompt, alone: both were left running.
        #expect(BackgroundTask.left(of: running, screen: .idle, subAgents: 0) == running)
        #expect(BackgroundTask.left(of: running, screen: .error, subAgents: 0) == running)
        // In a turn, the other one may be what the turn waits on.
        #expect(BackgroundTask.left(of: running, screen: .working, subAgents: 0) == [recorded])
        #expect(BackgroundTask.left(of: running, screen: .waiting, subAgents: 0) == [recorded])
        // At its prompt with a sub-agent at work, it may be the sub-agent's.
        #expect(BackgroundTask.left(of: running, screen: .idle, subAgents: 1) == [recorded])
        #expect(BackgroundTask.left(of: [other], screen: .idle, subAgents: 2).isEmpty)
    }

    /// One launch more than is kept drops the oldest, not all of them
    /// with the one just made.
    @Test func theNewestLaunchesAreKept() {
        var launches = ClaudeBackground.Launches()
        for n in 1 ... 129 {
            let call = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_\#(n)","name":"Bash","input":{"command":"sleep \#(n)","description":"Wait \#(n)","run_in_background":true}}]}}"#
            let result = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_\#(n)","type":"tool_result","content":"Running."}]},"toolUseResult":{"stdout":"","backgroundTaskId":"task\#(n)"}}"#
            ClaudeBackground.fold(&launches, Data(call.utf8))
            ClaudeBackground.fold(&launches, Data(result.utf8))
        }
        #expect(launches.tasks.count == 128)
        #expect(launches.tasks["task129"] == .init(command: "sleep 129", description: "Wait 129"))
        #expect(launches.tasks["task2"] != nil)
        #expect(launches.tasks["task1"] == nil)
        #expect(launches.calls.isEmpty)
        // Calls whose result never came: the newest wait on.
        for n in 200 ... 328 {
            let call = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_\#(n)","name":"Bash","input":{"command":"sleep \#(n)","run_in_background":true}}]}}"#
            ClaudeBackground.fold(&launches, Data(call.utf8))
        }
        #expect(launches.calls.count == 128)
        #expect(launches.calls["toolu_328"] != nil && launches.calls["toolu_200"] == nil)
    }

    @Test func aTitleAndATipAreTheStartOfACommand() {
        #expect(BackgroundTask.heading("npm run dev") == "npm run dev")
        #expect(BackgroundTask.heading("\n  npm run dev  \n") == "npm run dev")
        // A script in a heredoc goes by its first line.
        let script = "cat > build.sh <<'EOF'\n" + String(repeating: "echo step\n", count: 5000) + "EOF"
        #expect(BackgroundTask.heading(script) == "cat > build.sh <<'EOF'…")
        #expect(BackgroundTask.heading(String(repeating: "a", count: 500)) == String(repeating: "a", count: 120) + "…")
        #expect(BackgroundTask.heading("") == "" && BackgroundTask.heading(" \n ") == "")
        #expect(BackgroundTask.brief("a\nb\nc\nd", lines: 3, length: 100) == "a\nb\nc…")
        #expect(BackgroundTask.brief("a\nb\nc\n", lines: 3, length: 100) == "a\nb\nc")
        #expect(BackgroundTask.brief("👩‍💻👩‍💻👩‍💻", lines: 1, length: 2) == "👩‍💻👩‍💻…")

        func task(_ title: String, _ command: String) -> BackgroundTask {
            BackgroundTask(id: 1, kind: .command, title: title, command: command, started: Date(), known: true)
        }
        // Its command once when it has no other name, its name before it otherwise.
        #expect(task("npm run dev", "npm run dev").tip == "npm run dev\nbackground command · click to show its agent's terminal")
        #expect(task("Dev server", "npm run dev").tip
            == "Dev server\nnpm run dev\nbackground command · click to show its agent's terminal")
        let tip = task(BackgroundTask.heading(script), script).tip
        #expect(tip.hasPrefix("cat > build.sh <<'EOF'\necho step\n"))
        #expect(tip.split(separator: "\n").count == BackgroundTask.tipLines + 1)
        #expect(tip.count < BackgroundTask.tipLength + 80)
    }

    @Test func theNewestOfAnythingAreKept() {
        var kept = Newest<String, Int>(limit: 2)
        kept["a"] = 1
        kept["b"] = 2
        // Set again, it keeps its place: the first in is still the first out.
        kept["a"] = 3
        kept["c"] = 4
        #expect(kept.values == ["b": 2, "c": 4])
        #expect(kept.removeValue(forKey: "b") == 2 && kept.removeValue(forKey: "b") == nil)
        kept["d"] = 5
        kept["c"] = nil
        kept["e"] = 6
        #expect(kept.values == ["d": 5, "e": 6] && kept.count == 2 && !kept.isEmpty)
    }

    /// Lines as Codex 0.174 wrote them, cut to what is read.
    private let rollout = [
        #"{"timestamp":"t","type":"response_item","payload":{"type":"custom_tool_call","status":"completed","call_id":"call_1","name":"exec","input":"const r = await tools.exec_command({cmd:\"sleep 901 && echo \\\"done\\\"\",tty:false,yield_time_ms:250});\ntext(JSON.stringify(r));\n"}}"#,
        #"{"timestamp":"t","type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"call_1","output":[{"type":"input_text","text":"Script completed\n"},{"type":"input_text","text":"{\"chunk_id\":\"52517e\",\"session_id\":28999,\"output\":\"\"}"}]}}"#,
        #"{"timestamp":"t","type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"npm run dev\",\"tty\":true}","call_id":"call_2"}}"#,
        #"{"timestamp":"t","type":"response_item","payload":{"type":"function_call_output","call_id":"call_2","output":"Process running with session ID 55041"}}"#,
        #"{"timestamp":"t","type":"world_state","payload":{"full":false,"state":{"command_sessions":{"sessions":{"28999":{"session_id":28999,"status":"Running","in_use":false},"55041":{"session_id":55041,"status":"Running","in_use":false}},"omitted":0}}}}"#,
    ]

    private func sessions(_ lines: [String]) -> CodexBackground.Sessions {
        var sessions = CodexBackground.Sessions()
        for line in lines { CodexBackground.fold(&sessions, Data(line.utf8)) }
        return sessions
    }

    @Test func codexRecordsEachSessionsCommandAndState() {
        let running = sessions(rollout).running
        #expect(running.map(\.id) == [28999, 55041])
        #expect(running.map(\.command) == [#"sleep 901 && echo "done""#, "npm run dev"])

        // A later part of the state says one has exited; a whole state with none ends both.
        let exited = #"{"timestamp":"t","type":"world_state","payload":{"full":false,"state":{"command_sessions":{"sessions":{"55041":{"status":"Exited"}}}}}}"#
        #expect(sessions(rollout + [exited]).running.map(\.id) == [28999])
        let whole = #"{"timestamp":"t","type":"world_state","payload":{"full":true,"state":{"command_sessions":{"sessions":{}}}}}"#
        #expect(sessions(rollout + [whole]).running.isEmpty)
    }

    /// A whole state is all there is, and any other is a merge patch on
    /// the one before, where null takes away (Codex 0.174.0's source).
    @Test func codexsStatesAreWholeOrPatches() throws {
        func state(_ full: Bool, _ sections: String) -> String {
            #"{"timestamp":"t","type":"world_state","payload":{"full":\#(full),"state":{\#(sections)}}}"#
        }
        // Whole, with no sessions in it, as a conversation starts: none run.
        let start = state(true, #""model":{"slug":"gpt"},"tools":{"hash":"1f"}"#)
        #expect(CodexBackground.tells(Data(start.utf8)))
        #expect(sessions(rollout + [start]).running.isEmpty)
        // Whole, with one: that one only.
        let one = state(true, #""command_sessions":{"sessions":{"55041":{"session_id":55041,"status":"Running","in_use":false}},"omitted":0}"#)
        #expect(sessions(rollout + [one]).running.map(\.id) == [55041])
        // A patch that takes one session away, and one that takes them all.
        let gone = state(false, #""command_sessions":{"sessions":{"28999":null}}"#)
        #expect(sessions(rollout + [gone]).running.map(\.id) == [55041])
        #expect(sessions(rollout + [state(false, #""command_sessions":null"#)]).running.isEmpty)
        // One of something else, or of a session's other fields, changes nothing.
        let other = state(false, #""environments":{"cwd":"/Users/x/git/manija"}"#)
        #expect(!CodexBackground.tells(Data(other.utf8)))
        let busy = state(false, #""command_sessions":{"sessions":{"28999":{"in_use":true}},"omitted":1}"#)
        #expect(sessions(rollout + [other, busy]).running.map(\.id) == [28999, 55041])

        // As read from its file, where a line is found by its markers.
        try Scratch.folder { folder in
            let file = folder + "/rollout.jsonl"
            Scratch.write((rollout + [other]).joined(separator: "\n") + "\n", to: file)
            #expect(CodexBackground.log.read(file)?.running.map(\.id) == [28999, 55041])
            let handle = try #require(FileHandle(forWritingAtPath: file))
            handle.seekToEndOfFile()
            handle.write(Data((start + "\n").utf8))
            try handle.close()
            #expect(CodexBackground.log.read(file)?.running.isEmpty == true)
        }
    }

    /// A command that ends within its call has an output that names no
    /// session, which is not read, so its call is never answered here.
    @Test func aCodexCallStillToBeAnsweredOutlastsTheOlderOnes() {
        var known = CodexBackground.Sessions()
        for n in 1 ... 65 {
            let call = #"{"timestamp":"t","type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"echo \#(n)\"}","call_id":"call_\#(n)"}}"#
            CodexBackground.fold(&known, Data(call.utf8))
        }
        #expect(known.calls.count == 64)
        #expect(known.calls["call_1"] == nil)
        let output = #"{"timestamp":"t","type":"response_item","payload":{"type":"function_call_output","call_id":"call_65","output":"Process running with session ID 7"}}"#
        CodexBackground.fold(&known, Data(output.utf8))
        #expect(known.commands[7] == "echo 65")
        #expect(known.calls.count == 63)
    }

    /// Lines the markers let through that say nothing of a session, made
    /// up to the kinds found in real rollouts: the list of tools, whose
    /// text has the words "session ID", a patch, another tool's call, and
    /// a message that quotes a line.
    @Test func codexParsesOnlyTheLinesThatCanSayAnything() {
        for line in rollout { #expect(CodexBackground.tells(Data(line.utf8))) }
        let others = [
            #"{"timestamp":"t","type":"response_item","payload":{"type":"additional_tools","tools":[{"type":"function","name":"exec_command","description":"Runs a command, returning output or a session ID for ongoing interaction."}]}}"#,
            #"{"timestamp":"t","type":"response_item","payload":{"type":"custom_tool_call","status":"completed","call_id":"call_3","name":"exec","input":"await tools.apply_patch(\"*** Begin Patch\\n*** End Patch\");"}}"#,
            #"{"timestamp":"t","type":"response_item","payload":{"type":"function_call","name":"spawn_agent","arguments":"{\"message\":\"find the session ID\"}","call_id":"call_4"}}"#,
            #"{"timestamp":"t","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"It wrote {\"type\":\"world_state\"} and {\"type\":\"function_call_output\"} for exec_command, session ID 7."}]}}"#,
        ]
        var known = sessions(rollout)
        let before = known
        for line in others {
            // Each is a line of JSON, as the ones read are.
            #expect((try? JSONSerialization.jsonObject(with: Data(line.utf8))) != nil)
            #expect(!CodexBackground.tells(Data(line.utf8)))
            CodexBackground.fold(&known, Data(line.utf8))
        }
        #expect(known == before)
    }

    @Test func codexsCommandsInOneCallAreToldApartByOrder() {
        #expect(CodexBackground.commandLiterals(in: #"await tools.exec_command({cmd:"a"}); await tools.exec_command({ "cmd": "b \"c\"" })"#)
            == ["a", #"b "c""#])
        #expect(CodexBackground.sessionIDs(in: #"{"session_id":1} … Process running with session ID 2"#) == [1, 2])
    }

    /// As `ps` showed them under its app server.
    @Test func aCodexSessionIsFoundByItsProcessArguments() {
        #expect(CodexBackground.runs(["/bin/zsh", "-c", "sleep 901 && echo done"], "sleep 901 && echo done"))
        #expect(CodexBackground.runs(["sleep", "900"], "sleep 900"))
        #expect(CodexBackground.runs(["echo", "a b"], "echo 'a b'"))
        #expect(!CodexBackground.runs(["sleep", "900"], "sleep 901"))
        #expect(!CodexBackground.runs(["/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node_repl"], "sleep 900"))
    }

    @Test func kindsAreCounted() {
        #expect(BackgroundTask.summary([.monitor]) == "1 monitor")
        #expect(BackgroundTask.summary([.command, .command]) == "2 background commands")
        #expect(BackgroundTask.summary([.command, .monitor, .command]) == "1 monitor and 2 background commands")
    }

    /// The test stands in for Claude Code: the shells are its own children,
    /// one writing to a task's output file and one to a pipe, as a Monitor's
    /// writes to a socket.
    @Test func shellsUnderTheAgentAreFound() throws {
        try Scratch.folder { folder in
            let snapshot = folder + "/shell-snapshots/snapshot-zsh-1-a.sh"
            Scratch.write("", to: snapshot)
            let output = folder + "/session/tasks/b8vp92q7e.output"
            Scratch.write("", to: output)
            let conversation = folder + "/session.jsonl"
            Scratch.write(lines.joined(separator: "\n") + "\n", to: conversation)
            Scratch.write("", to: folder + "/log")

            func start(_ quoted: String, writingTo out: Any) throws -> Process {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", script(quoted, snapshot: snapshot)]
                process.standardOutput = out
                process.currentDirectoryURL = URL(fileURLWithPath: folder)
                try process.run()
                return process
            }
            let command = try start("'sleep 600'", writingTo: try FileHandle(forWritingTo: URL(fileURLWithPath: output)))
            let monitor = try start("'tail -f log | grep --line-buffered ERROR'", writingTo: Pipe())
            // Their commands too, or `tail -f` outlives the test.
            defer {
                for shell in [command, monitor] {
                    for child in ProcessFiles.children(of: shell.processIdentifier) { kill(child, SIGTERM) }
                    shell.terminate()
                }
            }
            // Until the shells have their arguments and files in place.
            var found: [BackgroundTask] = []
            for _ in 0 ..< 50 {
                found = ClaudeBackground.running(pid: getpid()) { LiveSession(id: "s", root: folder, file: conversation) }
                if found.count == 2 { break }
                usleep(20000)
            }
            let byKind = Dictionary(uniqueKeysWithValues: found.map { ($0.kind, $0) })
            #expect(byKind[.command]?.title == "Wait for the build")
            #expect(byKind[.command]?.known == true)
            #expect(byKind[.monitor]?.title == "errors in the log")
            #expect(byKind[.monitor]?.known == true)
        }
    }
}
