# What Manija supports for each agent

The one place that says, agent by agent, what Manija can do with it. Each
column is a table in the code; adding an agent to a column is one more entry
there, and one more mark here in the same change.

| Agent | Recognized, with status | Mode | Sub-agents | Resume | Usage |
| --- | :---: | :---: | :---: | :---: | :---: |
| Claude Code | yes | yes | yes | yes | yes |
| Codex | yes ¹ | yes ¹ | yes ¹ | yes ¹ | yes ² |
| Pi | yes ¹ | yes ¹ | yes ¹ | yes ¹ | – |
| OpenCode | yes ¹ | yes ¹ | yes ¹ | yes ¹ | – |
| Cursor Agent | yes | – | – | yes | – |
| Gemini CLI | yes | – | – | – | – |
| Amp | yes | – | – | – | – |
| Copilot CLI | yes | – | – | – | – |
| Aider | yes | – | – | – | – |
| Droid | yes | – | – | – | – |
| Qwen Code | yes | – | – | – | – |
| Goose | yes | – | – | – | – |
| Crush | yes | – | – | – | – |

¹ Checked against Codex 0.172.0, OpenCode 2.3.0 and Pi 1.5.2 run in a
terminal outside the app: what their screens show, the files they write and
the keys they take are as described here, but the app has not been seen
reading them. ² Read from files a real Codex wrote; not seen in the app.
What is unverified, and every other limit, is in [gaps.md](gaps.md).

| Column | Where it is in the code | An entry says |
| --- | --- | --- |
| Recognized, with status | `Agent.known` and `AgentScreen` in `Sources/Manija/Agents.swift` | the names its program goes by, and the variables it sets for the programs it runs; status uses one set of rules for all |
| Mode | `ModeSpec.all` in `Sources/Manija/Modes.swift` | what its screen shows in a mode, the options that start it in one, and where its session's file says which it is in |
| Sub-agents | `SubAgentSpec.all` in `Sources/Manija/SubAgents.swift` | where its running sub-agents are recorded, and how a person has it show one |
| Resume | `ResumeSpec.all` in `Sources/Manija/Resume.swift` | where its sessions are, how the running one is found, where it says it works, what resumes it |
| Usage | `UsageSpec.all` in `Sources/Manija/Usage.swift` | who the account is, where its plan's limits are read, and the variables that mean it is not on its plan |

Each table is keyed by the agent's constant (`Agent.claudeCode`, `Agent.codex`
and so on), not by a name in quotes. Sub-agents, Resume and Usage also need the
agent's entry in `AgentConfig.all` (`Sources/Manija/Agents.swift`): the
variable that moves its configuration, where that is otherwise, and the
prefixes of its settings. `swift test` fails when a table and the marks above,
or the README's list, disagree.

## Recognized, with status

An agent is recognized by the program in the terminal's foreground: its
name, its executable's path or, under a runtime such as node, its script. Its
status (working, waiting for you, done, idle, error) is read off its window
title and the bottom of its screen.

## Mode

| Agent | Modes shown | Read from |
| --- | --- | --- |
| Claude Code | manual, accept edits, plan, auto, bypass permissions | its footer |
| Codex | plan; read only, approve for me, full access (nothing for its default, ask for approval) | its screen for plan; for the rest, the permissions it writes to its rollout, else its command line |
| OpenCode | build, plan, with "auto" when it accepts permissions itself | its footer |
| Pi | plan, when its plan-mode extension is loaded | its footer |

## Sub-agents

An agent's running sub-agents are listed under it in the Agents tab, each
with what it was asked to do, its kind and how long it has run. A click has
the agent show that sub-agent in its terminal, with the keys a person would
press, each chosen from what the screen shows then; nothing is pressed while
the agent is asking a question.

| Agent | Read from | A click |
| --- | --- | --- |
| Claude Code | the `subagents/agent-<id>.meta.json` files it keeps under a conversation | walks the list it draws under its prompt, and checks the description it puts over the prompt for the one it opens |
| Codex | each sub-agent's own rollout, whose header names the conversation that started it; at work from its turn's start to its end | ⌥→ until the end of its status line names it (`/root/<name>`) |
| OpenCode | the sessions under the current one in `opencode.db` (`session_v2`, OpenCode 2), busy since they were last idle | ctrl+x ↓, its Subagents tab, the row and enter; back to the main one with escape |
| Pi | the `pi` processes running under it, which its example `subagent` extension starts, named from that tool's calls in the session file | shows its terminal only: Pi has no view of them |

## Resume

A terminal that was running one of these when state was saved gets its
conversation back at launch, under the account it was using. How it works is
in the [agent-resume.md](agent-resume.md).

| Agent | Account variable | How its session is found | Resumed with |
| --- | --- | --- | --- |
| Claude Code | `CLAUDE_CONFIG_DIR` | `sessions/<pid>.json`, which it keeps per process | `claude --resume <id>` |
| Codex | `CODEX_HOME` | the `rollout-…-<id>.jsonl` it holds open, run with `--no-daemon`; else matched among the folder's rollouts, leaving out its sub-agents' | `codex resume <id>` |
| Pi | `PI_CODING_AGENT_DIR` | matched among `sessions/<folder>/*.jsonl` | `pi --session <file>` |
| OpenCode | `XDG_DATA_HOME` | matched among the folder's sessions in `opencode.db` (`session_v2`, or `session` before OpenCode 2) | `opencode --session <id>` |
| Cursor Agent | `HOME` | the chat's `store.db` if held open, else matched among `chats/*/*` | `cursor-agent --resume <id>` |

## Usage

The card at the bottom of the Agents tab shows, for each account the
window's agents run under, how much of its plan's limits is used and when
each starts over. Nothing else: no cost, no tokens, no history.

| Agent | Limits shown | Account told apart by | Read from | Asks the network |
| --- | --- | --- | --- | --- |
| Claude Code | Session, Weekly, and a weekly limit per model (Fable) | the account and organization in `.claude.json` | the endpoint Claude Code's own `/usage` reads, with the login it keeps in the Keychain (or `.credentials.json`) | yes, `api.anthropic.com` |
| Codex | the windows its plan has: Session, Weekly or Monthly | `account_id` in `auth.json` | the last `rate_limits` Codex wrote into its newest rollout files | no |

How accounts are counted: each agent's account is the configuration folder
its process runs with (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, or the default under
its `HOME`). Folders logged in to the same account are one account, so ten
Claude Code agents under two logins are two rows. An agent running on an API
key, a token of its own or a cloud provider is left out: the plan's limits say
nothing of it.

How it is read: once for the whole app, not per window or per agent
(`UsageStore`). Only the accounts of cards that are on screen are read, every
two minutes, never twice within one minute whoever asks, and not before the
time a source says to wait until. A read that fails keeps the last numbers
and says why underneath. The Claude Code login is only read, never renewed.

The other agents have no usage shown. Pi, OpenCode, Aider, Goose and Crush run
on whichever provider's key they are given, which has no plan to be a share
of (Pi and OpenCode can also log in to a subscription; its limits are not
read, for the reason in [gaps.md](gaps.md#decisions)); Gemini CLI, Cursor Agent, Copilot CLI, Amp, Droid and Qwen Code have
quotas, but none was found in a file or behind a documented endpoint that the
agent's stored login can ask.

With "Show usage in the Agents tab" off in Settings (⌘,) the card is gone
and nothing above is read or asked.
