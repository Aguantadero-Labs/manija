import Darwin

/// A terminal's own shell, as the kernel sees it. libghostty starts it through
/// `login`, or else as this app's own child: it is the process there whose
/// parent is one or the other. `login` runs as root, which `proc_pidinfo` and
/// `proc_name` cannot read: it is read with `sysctl` (`ProcessFiles.family`).
///
/// Whether a program is running, and which folder the shell is in, come first
/// from what the shell itself reports: prompt marks (OSC 133) and its folder
/// (OSC 7), which zsh, bash 4 or later, fish 4 or later and nushell send. The
/// shells that send neither, such as macOS's own bash 3.2, sh, dash, ksh,
/// tcsh, elvish, PowerShell and xonsh, are read from here instead. Each
/// terminal finds its shell once (`TerminalSession.shell`); at a prompt they
/// mark, the shells that report pay nothing more.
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

    /// The terminal's shell, given the leader of the group in front: the
    /// shell itself, a program under it, or `login`. A shell without job
    /// control (elvish, PowerShell, xonsh) stays in `login`'s group, and any
    /// shell goes back to it before it `exec`s another program.
    static func shell(inFront group: pid_t) -> pid_t? {
        if ProcessFiles.family(of: group)?.name == "login" {
            return ProcessFiles.children(of: group).first(where: isShell)
        }
        return shell(above: group)
    }

    /// The command a shell in front is running, if any: its child in
    /// `group`, the group in front. With job control a command gets a group
    /// of its own, and leads the foreground in the shell's place; without it,
    /// the command stays in the shell's group (or `login`'s), and only its
    /// children tell.
    static func command(of shell: pid_t, in group: pid_t) -> pid_t? {
        ProcessFiles.children(of: shell).first { ProcessFiles.family(of: $0)?.group == group }
    }
}
