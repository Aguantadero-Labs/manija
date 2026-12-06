import Darwin
import Foundation
@testable import Manija
import Testing

/// Telling a shell at its prompt from one running a command, from the kernel
/// alone, as for shells that mark no prompt. A child of the tests stands for
/// a terminal's shell: libghostty's are children of the app (or of `login`).
@Suite(.serialized) struct Shells {
    /// Starts `/bin/sh -c script` leading its own process group, as a
    /// terminal's shell does, with its input a pipe kept open.
    private func spawnShell(_ script: String) throws -> (pid: pid_t, input: Pipe) {
        let input = Pipe()
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, 0)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)
        var pid: pid_t = 0
        let arguments = ["/bin/sh", "-c", script].map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        try #require(posix_spawn(&pid, "/bin/sh", &actions, &attributes, arguments, environ) == 0)
        return (pid, input)
    }

    private func end(_ pid: pid_t) {
        kill(-pid, SIGKILL)
        var status: Int32 = 0
        waitpid(pid, &status, 0)
    }

    /// Waits up to two seconds for `check` to hold.
    private func eventually(_ check: () -> Bool) -> Bool {
        for _ in 0 ..< 40 {
            if check() { return true }
            usleep(50000)
        }
        return check()
    }

    @Test func waitingShellRunsNothing() throws {
        let shell = try spawnShell("read line")
        defer { end(shell.pid) }
        #expect(eventually { TerminalShell.isShell(shell.pid) })
        #expect(TerminalShell.command(of: shell.pid, in: shell.pid) == nil)
        #expect(TerminalShell.shell(inFront: shell.pid) == shell.pid)
        #expect(TerminalShell.shell(above: shell.pid) == shell.pid)
    }

    /// Without job control (sh -c, ksh) the command stays in the shell's
    /// group, so the shell leads the group in front while it runs.
    @Test func commandInTheShellsOwnGroup() throws {
        let shell = try spawnShell("/bin/sleep 30; :")
        defer { end(shell.pid) }
        var command: pid_t?
        #expect(eventually {
            command = TerminalShell.command(of: shell.pid, in: shell.pid)
            return command != nil
        })
        let sleep = try #require(command)
        #expect(Agent.processName(sleep) == "sleep")
        // The command itself is not a shell, and runs under the shell.
        #expect(!TerminalShell.isShell(sleep))
        #expect(TerminalShell.shell(above: sleep) == shell.pid)
        #expect(ProcessFiles.family(of: sleep)?.group == shell.pid)
        #expect(ProcessFiles.family(of: sleep)?.name == "sleep")
    }

    /// `login`, a terminal shell's parent, runs as root: its name is still read.
    @Test func otherUsersProcess() {
        #expect(ProcessFiles.family(of: 1)?.name == "launchd")
    }

    @Test func goneProcess() {
        #expect(!TerminalShell.isShell(99999))
        #expect(TerminalShell.shell(above: 99999) == nil)
    }
}
