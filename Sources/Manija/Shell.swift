import Darwin

/// A terminal's own shell, as the kernel sees it. libghostty starts it through
/// `login`, or else as this app's own child: it is the process there whose
/// parent is one or the other.
///
/// Whether a program is running, and which folder the shell is in, come first
/// from what the shell itself reports: prompt marks (OSC 133) and its folder
/// (OSC 7), which zsh, bash 4 or later and fish 4 or later send. The shells
/// that send neither, such as macOS's own bash 3.2, sh, dash, ksh and tcsh,
/// are read from here instead. Each terminal finds its shell once
/// (`TerminalSession.shellPID`); the shells that report pay nothing more.
enum TerminalShell {
    /// Whether `pid` is a terminal's own shell.
    static func isShell(_ pid: pid_t) -> Bool {
        guard pid > 1, let own = ProcessFiles.family(of: pid), own.name != "login" else { return false }
        return own.parent == getpid() || ProcessFiles.family(of: own.parent)?.name == "login"
    }

    /// The shell `pid` runs under: itself, or the nearest of its parents
    /// that is a terminal's shell.
    static func shell(above pid: pid_t) -> pid_t? {
        var pid = pid
        for _ in 0 ..< 32 {
            if isShell(pid) { return pid }
            guard pid > 1, let parent = ProcessFiles.family(of: pid)?.parent else { return nil }
            pid = parent
        }
        return nil
    }

    /// The command a shell in front is running, if any. With job control a
    /// command gets a group of its own, and leads the foreground in the
    /// shell's place; without it (ksh) the command stays in the shell's group
    /// while the shell leads it, and is the one of its children there.
    static func command(of shell: pid_t) -> pid_t? {
        ProcessFiles.children(of: shell).first { ProcessFiles.family(of: $0)?.group == shell }
    }
}
