# Agent resume

When state is saved, each terminal's foreground job is checked for an agent,
as for its status ([agent-support.md](agent-support.md#recognized-with-status)).
If it holds an agent with an entry in `ResumeSpec.all` (`Sources/Manija/Resume.swift`),
`AgentResume.captureAll` reads from the live process:

- its session (below);
- its command and the options worth passing again (model, permission mode,
  settings, added folders and the like). A prompt given on the command line is
  dropped, so it is not sent twice;
- its folder;
- the environment that selects its account: the agent's own config variable,
  `HOME` when it is not the user's own, and the agent's other variables that
  the app does not itself have.

At launch the restored terminal starts its shell as usual and, once the prompt
is up, the command is typed into it, for example:

```sh
env CLAUDE_CONFIG_DIR=/Users/me/.claude-work claude --model opus --resume <id>
```

So several accounts of the same agent each come back under their own, however
they were started: an alias, a wrapper script, an exported variable.

Which agents are resumed, each one's account variable, how its session is
found and the command that resumes it are in the table in
[agent-support.md](agent-support.md#resume).

A session named on the command line (`--resume <id>`, `codex resume <id>`) is
used when the agent does not say otherwise.

Pi, OpenCode and Cursor Agent do not record which process is in which
session, and Codex does not either unless run with `--no-daemon` (by default
its background server holds the session's file open, not the agent), so
theirs is matched: among the sessions for the process's folder and
account, the first one made since the process started, else the one touched
last. The process started last chooses first and no session is given to two
terminals, so two of the same agent in one folder each get their own.

Adding an agent is one more `ResumeSpec`: where its sessions are, how to find
the running one, which options to keep, and the words that resume it; and an
`AgentConfig` (`Sources/Manija/Agents.swift`) if it has none yet.

The state file is read back before anything is typed (`AgentResume.isSound`):
a record is typed only if it is the agent itself, or a JavaScript interpreter
running the agent's script with nothing before it but options that load no
other code (or a package runner, as in `node …/npx @openai/codex`), and if
the variables it sets are that agent's own settings, none of them a
credential. A record that names `sh -c …`, another script, `--require`,
`--inspect`, or a variable such as `NODE_OPTIONS` or `PATH` is dropped and the
terminal comes back as a shell. Every word is quoted so that zsh, bash, sh,
dash, ksh, tcsh and fish read it back unchanged. It is typed after a space, to
keep it out of the shell's history where the shell allows.

Its limits are listed in [gaps.md](gaps.md#agent-resume).

File > Resume Agents on Launch turns it off.
