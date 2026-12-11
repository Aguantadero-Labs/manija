@testable import Manija
import Testing

@Suite struct Quitting {
    private func agent(
        _ status: AgentStatus?, subAgents: Int = 0, background: [BackgroundTask.Kind] = [], name: String = "Claude Code"
    ) -> QuitCandidate {
        QuitCandidate(name: name, title: "Fix it", isAgent: true, status: status, subAgents: subAgents, background: background)
    }

    @Test func closingSaysWhatAnAgentLeftRunning() {
        #expect(closingText(agent: "Claude Code", working: true, background: [.monitor], what: "tab")
            == "Claude Code is working in it and will be stopped mid-task.")
        #expect(closingText(agent: "Codex", working: false, background: [], what: "terminal")
            == "Codex is running in it and will be stopped.")
        // One task is "it", more are "them".
        #expect(closingText(agent: "Claude Code", working: false, background: [.monitor], what: "tab")
            == "Claude Code is running in it, with 1 monitor still going. Closing the tab stops it.")
        #expect(closingText(agent: "Claude Code", working: false, background: [.command, .monitor, .command], what: "space")
            == "Claude Code is running in it, with 1 monitor and 2 background commands still going. Closing the space stops them.")
    }

    /// Its conversation comes back at the next launch; what it left running does not.
    @Test func agentsWithWorkInTheBackgroundAreInterrupted() {
        let warning = QuitWarning([agent(.background, background: [.monitor, .command, .command])])
        #expect(warning?.interruptsAgents == true)
        #expect(warning?.text ==
            "Its ongoing work will be interrupted:\n\n• Claude Code: 1 monitor and 2 background commands running — Fix it")
        #expect(
            QuitWarning([agent(.working, subAgents: 1, background: [.monitor])])?.text ==
            "Its ongoing work will be interrupted:\n\n• Claude Code: working, 1 sub-agent running, 1 monitor running — Fix it"
        )
    }

    @Test func nothingRunningAsksNothing() {
        #expect(QuitWarning([]) == nil)
    }

    /// They come back at the next launch, so they are not programs to kill.
    @Test func agentsWithNoWorkUnderWayAskNothing() {
        #expect(QuitWarning([agent(.idle), agent(.done), agent(.error), agent(nil)]) == nil)
    }

    @Test func programsAreKilledAndIdleAgentsAreNotAmongThem() {
        let one = QuitWarning([QuitCandidate(name: "vim"), agent(.idle)])
        #expect(one?.interruptsAgents == false)
        #expect(one?.text == "“vim” is still running and will be killed.")

        let two = QuitWarning([QuitCandidate(name: "vim"), QuitCandidate(name: "npm"), agent(.done)])
        #expect(two?.text == "2 programs are still running (npm, vim) and will be killed.")

        #expect(QuitWarning([QuitCandidate(name: "")])?.text == "A program is still running and will be killed.")
    }

    @Test func busyAgentsAreInterrupted() {
        for busy in [agent(.working), agent(.waiting), agent(.idle, subAgents: 1), agent(.done, subAgents: 2)] {
            let warning = QuitWarning([busy])
            #expect(warning?.interruptsAgents == true)
            #expect(warning?.title == "Interrupt Claude Code and quit?")
        }
        #expect(
            QuitWarning([agent(.working, subAgents: 2)])?.text ==
            "Its ongoing work will be interrupted:\n\n• Claude Code: working, 2 sub-agents running — Fix it"
        )
    }

    @Test func busyAgentsWithProgramsNameBothAndLeaveIdleAgentsOut() {
        let warning = QuitWarning([agent(.working), agent(.waiting, name: "Codex"), agent(.idle, name: "Pi"), QuitCandidate(name: "vim")])
        #expect(warning?.title == "Interrupt 2 agents and quit?")
        #expect(warning?.text == """
        Their ongoing work will be interrupted:

        • Claude Code: working — Fix it
        • Codex: waiting for your answer — Fix it

        “vim” is also running and will be killed.
        """)
    }
}
