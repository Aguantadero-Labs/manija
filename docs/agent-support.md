# What Manija supports for each agent

The one place that says, agent by agent, what Manija can do with it. Each
column is a table in the code; adding an agent to a column is one more entry
there, and one more mark here in the same change.

| Agent | Recognized, with status | Mode | Model | Sub-agents | Background tasks | Resume | Usage | Outputs |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Claude Code | yes | yes | yes ³ | yes | yes ⁴ | yes | yes | yes |
| Codex | yes ¹ | yes ¹ | yes ² | yes ¹ | yes ⁴ | yes ¹ | yes ² | – |
| Pi | yes ¹ | yes ¹ | yes ³ | yes ¹ | – | yes ¹ | – | – |
| OpenCode | yes ¹ | yes ¹ | yes ³ | yes ¹ | – | yes ¹ | – | – |
| Cursor Agent | yes | – | – | – | – | yes | – | – |
| Gemini CLI | yes | – | – | – | – | – | – | – |
| Amp | yes | – | – | – | – | – | – | – |
| Copilot CLI | yes | – | – | – | – | – | – | – |
| Aider | yes | – | – | – | – | – | – | – |
| Droid | yes | – | – | – | – | – | – | – |
| Qwen Code | yes | – | – | – | – | – | – | – |
| Goose | yes | – | – | – | – | – | – | – |
| Crush | yes | – | – | – | – | – | – | – |

¹ Checked against Codex 0.172.0, OpenCode 2.3.0 and Pi 1.5.2 run in a
terminal outside the app: what their screens show, the files they write and
the keys they take are as described here, but the app has not been seen
reading them. ² Read from files a real Codex wrote; not seen in the app.
³ Read from a real conversation (Claude Code 2.1.337), screen (OpenCode 2.3)
or the footer's source (Pi 1.7.0); not seen in the app.
⁴ The app's own code read a real Claude Code 2.1.340 and Codex 0.174.0 (app
server 0.175.0), each with tasks running; not seen in the app's window.
What is unverified, and every other limit, is in [gaps.md](gaps.md).

| Column | Where it is in the code | An entry says |
| --- | --- | --- |
| Recognized, with status | `Agent.known` and `AgentScreen` in `Sources/Manija/Agents.swift` | the names its program goes by, and the variables it sets for the programs it runs; status uses one set of rules for all |
| Mode | `ModeSpec.all` in `Sources/Manija/Modes.swift` | what its screen shows in a mode, the options that start it in one, and where its session's file says which it is in |
| Model | `ModelSpec.all` in `Sources/Manija/AgentModel.swift` | what its screen shows of its model and effort, the options that set them, and where its session's file says them |
| Sub-agents | `SubAgentSpec.all` in `Sources/Manija/SubAgents.swift` | where its running sub-agents are recorded, and how a person has it show one |
| Background tasks | `BackgroundSpec.all` in `Sources/Manija/Background.swift` | how the commands it runs are told from its other processes, and where it records which of them it left running |
| Resume | `ResumeSpec.all` in `Sources/Manija/Resume.swift` | where its sessions are, how the running one is found, where it says it works, what resumes it |
| Usage | `UsageSpec.all` in `Sources/Manija/Usage.swift` | who the account is, where its plan's limits are read, and the variables that mean it is not on its plan |
| Outputs | `OutputsSpec.all` in `Sources/Manija/Outputs.swift` | which lines of its conversation are worth parsing, what each holds, and the files besides the session's own that belong to it |

Each table is keyed by the agent's constant (`Agent.claudeCode`, `Agent.codex`
and so on), not by a name in quotes. Outputs also need the agent's Resume
entry, which finds the session's file. Sub-agents, Resume and Usage also need the
agent's entry in `AgentConfig.all` (`Sources/Manija/Agents.swift`): the
variable that moves its configuration, where that is otherwise, and the
prefixes of its settings. `swift test` fails when a table and the marks above,
or the README's list, disagree.

## Recognized, with status

An agent is recognized by the program in the terminal's foreground: its
name, its executable's path or, under a runtime such as node, its script.
Every process of the foreground job is looked at, not only the first, so an
agent started by a launcher, a script or a pipeline (`ollama launch pi`,
`npx codex`, `cat notes | claude -p`) is recognized too, as is one in front of
a terminal that a program of the job opened (`script`, `expect`). When
the job holds more than one agent, the one nearest the top is taken: an
agent comes before the agents it runs itself. Its
status (working, waiting for you, done, in background, idle, error) is read
off its window title and the bottom of its screen, and off what it has
running: an agent at its prompt is working while one of its sub-agents is,
and in background while it has a [background task](#background-tasks) going.
When more than one applies, the first of these is shown: error, waiting for
you, working, done, in background, idle.

## Mode

| Agent | Modes shown | Read from |
| --- | --- | --- |
| Claude Code | manual, accept edits, plan, auto, bypass permissions | its footer |
| Codex | plan; read only, approve for me, full access (nothing for its default, ask for approval) | its screen for plan; for the rest, the permissions it writes to its rollout, else its command line |
| OpenCode | build, plan, with "auto" when it accepts permissions itself | its footer |
| Pi | plan, when its plan-mode extension is loaded | its footer |

## Model

The model the agent answers with and its effort, after the agent's mark in
its row ("Opus 5.5 · high"), with "fast" or "ultracode" after them when on. A Claude
model is named as people say it; any other as the agent names it, which the
tooltip always gives. Before the agent has said anything, the options it was
started with are shown, if any.

| Agent | Shown | Read from |
| --- | --- | --- |
| Claude Code | model, effort, fast mode, ultracode | the newest answer of the main conversation in its `<session>.jsonl` (`message.model`, `effort`, `message.usage.speed`), read back from the end once and then only what is added; ultracode from what `/effort ultracode on` and `off` print, since its process started |
| Codex | model, reasoning effort, fast service tier | the latest `turn_context` or `thread_settings_applied` in its rollout, the same line its permissions are read from |
| Pi | model, thinking level | its footer: `qwen3:1.7b • medium` |
| OpenCode | model | the line under its prompt: `Build · qwen3:1.7b` |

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

## Background tasks

What an agent started and left running when its turn ended: a command sent
to the background, or a monitor, a command whose output the agent is given
line by line as it comes. While one runs and the agent is at its prompt, its
status is "in background" rather than idle, and each is listed under it in
the Agents tab with what the agent called it, its kind and how long it has
run: one line, the first of its command when the agent gave it no name,
with the start of the command under the pointer. Quitting with one running
asks first, as for an agent at work: the
agent's conversation comes back at the next launch, but what it left running
does not. Closing its terminal says so too.

| Agent | Found by | Named from |
| --- | --- | --- |
| Claude Code | the shells directly under its process that source its shell snapshot (`shell-snapshots/snapshot-…`) and `eval` the command; one writing to `tasks/<id>.output` is a command, one writing elsewhere (a socket) a Monitor | its `<session>.jsonl`: a Bash call with `run_in_background` and the `backgroundTaskId` its result gives, or a Monitor call, with their `description`; read back 4 MB the first time, then only what is added |
| Codex | its rollout: the sessions its `world_state` lines leave as `Running` in `command_sessions` (a whole state, then the patches on it), each found still running as a process under Codex's app server (or under Codex, with `--no-daemon`) whose arguments are its command | the `cmd` of the `exec_command` call whose output gave its `session_id`, read as for Claude Code |

For Claude Code, a command the conversation does not record as sent to the
background, as one moved there with ctrl+b, or one recorded further back
than was read, is counted only while the agent is at its prompt with no
sub-agent at work, since until then it may be the command its turn, or a
sub-agent's, is waiting on. It goes by its command.

Codex calls these background terminals; its `/ps` lists them and `/stop`
ends them. It writes to its rollout only while it works, so one that ends
while it is at its prompt is still recorded as running: its process is what
says it has ended. Every Codex shares one app server, so a process under it
is taken as a session's only when its command is that session's.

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
each starts over, and the paid credits it is using beyond the plan, when it
is. Nothing else: no other cost, no tokens, no history.

| Agent | Limits shown | Account told apart by | Read from | Asks the network |
| --- | --- | --- | --- | --- |
| Claude Code | Session, Weekly, and a weekly limit per model (Fable) | the account and organization in `.claude.json` | the endpoint Claude Code's own `/usage` reads, with the login it keeps in the Keychain (or `.credentials.json`) | yes, `api.anthropic.com` |
| Codex | the windows its plan has: Session, Weekly or Monthly | `account_id` in `auth.json` | the last `rate_limits` Codex wrote into its newest rollout files | no |

Credits come with the limits, in the same answer or the same line of the
rollout, so they take no reading of their own. An account that has none, or
has them and is not using them, shows no Credits line:

| Agent | Shown when | Shows | From |
| --- | --- | --- | --- |
| Claude Code | usage credits are turned on and some were spent | what was spent, of the spend limit if one is set | `spend` in the endpoint's answer: `enabled`, `used`, `limit`, `percent` |
| Codex, with a limit of the person's own in a workspace | some of it was spent | what was spent of it | `rate_limits.individual_limit` |
| Codex, otherwise | there are credits and one of the plan's limits is at 100%, or the plan has none | the credits left | `rate_limits.credits` |

How accounts are counted: each agent's account is the configuration folder
its process runs with (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, or the default under
its `HOME`). Folders logged in to the same account are one account, so ten
Claude Code agents under two logins are two rows. An agent running on an API
key, a token of its own or a cloud provider is left out: the plan's limits say
nothing of it.

How it is read: once for the whole app, not per window or per agent
(`UsageStore`). Only the accounts of cards that are on screen, in a window
that can be seen, are read, every
two minutes, never twice within one minute whoever asks, and not before the
time a source says to wait until. A read that fails keeps the last numbers
and says why underneath, and an account whose source answers with anything
but numbers is asked again after longer each time, up to half an hour. The
Claude Code login is only read, never renewed.

The other agents have no usage shown. Pi, OpenCode, Aider, Goose and Crush run
on whichever provider's key they are given, which has no plan to be a share
of (Pi and OpenCode can also log in to a subscription; its limits are not
read, for the reason in [gaps.md](gaps.md#decisions)); Gemini CLI, Cursor Agent, Copilot CLI, Amp, Droid and Qwen Code have
quotas, but none was found in a file or behind a documented endpoint that the
agent's stored login can ask.

With "Show plan usage" off in Settings (⌘,) the card is gone
and nothing above is read or asked.

## Outputs

The Outputs tab of the right panel lists what the agent in the terminal you
are in has made and pointed at in its current conversation: pull requests,
published artifacts, the files and folders it named, files it changed,
links, and files it read. A link opens
in the browser; a file opens, and its folder button or menu shows it in
Finder. A conversation is found as for resuming it, and read from where the
last look stopped, at most 8 MB a look, parsing only the lines that can hold
an output. Only while the tab is showing.

What it named is under "Named", after the pull requests and the artifacts:
a file or a folder that what the agent says to you names in a code span
(`` `out/report.pdf` ``) or as where a Markdown link leads, when one by
that name is on disk (`AgentOutput.named`). What a command of its made, a
PDF a script built or the folder it is in, is in no record of a tool, and
is listed only this way. A name that does not start at the root is looked
for in the folder it was said in. A file it named is listed once, there,
whatever else it did with it, and a folder opens in Finder. They are in
the order of what the work was for (`Outputs.ranked`): files before
folders, what an answer that ended a turn named before what was named in
passing, a document or a picture before text and text before code, then
the newest. Left out: code
it named in a repository and a repository's own folders, as every answer
about code names some; the folder it works in and those above it; and what
a sub-agent names, which is for the agent.

Code it changed in a repository is left out, as the Git tab's to show, and
counted under a "Code" heading, a line per repository it worked in
("billing-api · 12 files changed"; a click, or its branch button on hover,
has the Git tab show that repository; two of one name show the folder
above). The Git tab lists every repository the agent changed a file in that
git does not ignore, code or not (`OutputsReading.repositories`), after the
terminal's own, to pick from its header. Under the header it lists the pull
requests the conversation named for that repository: those whose GitHub
`owner/name` is one of its remotes (`Git.gitHubRepositories(in:)`). The
latest is read from the end of the conversation at once
(`OutputsSpec.recurring`, Claude Code's `pr-link`), the others as the
reading catches up, and that latest one is dropped once the reading has
gone through and not found it. Both tabs leave out a pull request already
merged into the remote's default branch, as the clone last fetched it
(`Git.mergedPullRequests`). Code is a file
in a work tree that git does not ignore, of a type that is not content
(`CodeChanges` in `Sources/Manija/Outputs.swift`): one whose extension has
a source-code type, or a type the system does not know or that is not text
to read, a picture, a film, a PDF, a document, a spreadsheet, a slide deck,
a 3D model or an archive. So a Markdown file or a picture in a repository
stays an output, and so does anything git ignores, such as build output, or
that is in no repository.

Then the files it read of anyone else's, and last the
agent's own files, under "Agent": what it changed or read in its
configuration folder, or in a folder its conversation names as its own
(Claude Code's scratchpad, from the `scratchpadDirectory` of its
`environment` record). Each goes by its folder: Claude Code's read
"scratchpad", "memory" (`projects/<folder>/memory`, beside the session's
file) and "plans" (`plans` in the configuration folder),
`OutputsSpec.folders`. Every section folds under its
heading; these two start closed, the rest open.

| Agent | Read from | What is taken |
| --- | --- | --- |
| Claude Code | its `<session>.jsonl` and its sub-agents' `<session>/subagents/agent-*.jsonl` | pull requests from Bash's `gitOperation` (one it says was created only when it is the one pull request address the command printed), and the latest from `pr-link` until the reading catches up; files changed from Write and Edit results (`structuredPatch`) and Bash's `bashEditDiff`; files read from Read calls; links from WebFetch calls and from what it says, with the words of a Markdown link or a web search's page title as their title, but not those in what it read of other conversations; artifacts, with their titles, from the results of calls that publish one: the Artifact tool's `url` and `title`, or the JSON an artifacts MCP server answers with; failing those, the `claude.ai/artifact/` links in them; files and folders named from the code spans and Markdown links of what it says, not a sub-agent's (`isSidechain`), each looked for on disk |
