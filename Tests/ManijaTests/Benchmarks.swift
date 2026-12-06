import Darwin
import Foundation
@testable import Manija
import Testing

/// Timings of what the app does on its half-second timer and in the Agents
/// rows, against the processes and files of this Mac. Off unless
/// MANIJA_BENCH=1: they read the real agent folders, and say nothing a
/// test should check. They print counts and times only, never a path.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MANIJA_BENCH"] == "1"))
struct Benchmarks {
    /// The nearest ancestor of this process that is a coding agent: the one
    /// running these tests, when they are run from one.
    private func agentAncestor() -> (agent: Agent, pid: pid_t)? {
        var pid = getppid()
        while pid > 1 {
            if let agent = Agent.identify(pid: pid) { return (agent, pid) }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }

    private func time(_ label: String, _ times: Int = 200, _ work: () -> Void) {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< times { work() }
        let each = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(times) / 1000
        print("BENCH \(label): \(String(format: "%.1f", each)) µs")
    }

    @Test func hotPaths() {
        // A process that is no agent: the shell, as it is at its prompt.
        time("identify a shell") { _ = Agent.identify(pid: getppid()) }
        guard let (agent, pid) = agentAncestor() else {
            print("BENCH no agent among this process's ancestors")
            return
        }
        print("BENCH agent found: \(agent.name)")
        let environment = Agent.processDetails(pid).environment
        time("identify the agent") { _ = Agent.identify(pid: pid) }
        time("process name (what a look costs once a process is known)") { _ = Agent.processName(pid) }
        time("process details") { _ = Agent.processDetails(pid) }
        time("working folder") { _ = AgentResume.workingFolder(agent: agent, pid: pid, environment: environment) }
        time("sub-agents") { _ = SubAgents.running(under: agent, pid: pid, environment: environment) }
        time("capture for resume", 20) { _ = AgentResume.capture(agent: agent, pid: pid) }
        if agent == .claudeCode, let file = AgentResume.current(agent: agent, pid: pid)?.file {
            time("model, first look at this conversation", 50) {
                ClaudeModels.log.reset()
                _ = ClaudeModels.read(file, since: nil)
            }
            time("model, each later look") { _ = ClaudeModels.read(file, since: nil) }
            print("BENCH model now: \(ClaudeModels.read(file, since: ProcessFiles.started(pid))?.label ?? "none")")
        }
        if agent == .claudeCode, let root = AgentConfig.all[agent]?.root(in: environment) {
            let conversations = FileManager.default.enumerator(atPath: root + "/projects")?.compactMap { $0 as? String }
                .filter { $0.hasSuffix(".jsonl") && !$0.contains("/subagents/") }.map { "\(root)/projects/\($0)" } ?? []
            let sizes = conversations.map { ($0, (try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? NSNumber)?.intValue ?? 0) }
            if let (largest, size) = sizes.max(by: { $0.1 < $1.1 }) {
                print("BENCH largest conversation: \(size >> 20) MB")
                time("model, first look at the largest conversation", 50) {
                    ClaudeModels.log.reset()
                    _ = ClaudeModels.read(largest, since: nil)
                }
            }
        }

        // TerminalShell, against the terminal's own shell above the agent
        // (one started by `login`, when these run in a terminal).
        guard let shell = TerminalShell.shell(above: pid) else {
            print("BENCH no terminal shell above the agent")
            return
        }
        time("finding the shell, once per terminal") { _ = TerminalShell.shell(above: pid) }
        // Paid only by shells without job control (elvish, PowerShell, xonsh), and by the others
        // until their first command.
        time("shell at a prompt it does not mark, with a child (each look)") { _ = TerminalShell.command(of: shell, in: shell) }
        let idle = Process()
        idle.executableURL = URL(fileURLWithPath: "/bin/sh")
        idle.arguments = ["-c", "read line"]
        let input = Pipe()
        idle.standardInput = input
        if (try? idle.run()) != nil {
            usleep(100_000)
            time("shell at a prompt it does not mark, no child (each look)") { _ = TerminalShell.command(of: idle.processIdentifier, in: idle.processIdentifier) }
            idle.terminate()
        }
        time("shell's folder, when it does not report it (each look)") { _ = ProcessFiles.folder(of: shell) }
    }

    /// The emoji names a new space is named from, built on first use.
    @Test func emojiNames() {
        let start = DispatchTime.now().uptimeNanoseconds
        _ = Emoji.names
        print("BENCH emoji names, first use: \((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) ms")
    }
}
