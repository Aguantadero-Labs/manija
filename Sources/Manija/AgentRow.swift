import SwiftUI

/// What an agent's row says, read off its terminal and its space: values,
/// so that a row can be drawn from them alone.
struct AgentRowFacts: Equatable {
    /// The title the tab and the sidebar show, so the three agree.
    var title: String
    var agent: Agent?
    var status: AgentStatus?
    var folder: String
    /// The repository its folder is a git worktree of, when it is one.
    var worktreeOf: String?
    var emoji: String
    var space: String
    var mode: AgentMode?
    var model: AgentModel?
}

extension AgentRowFacts {
    @MainActor
    init(terminal: TerminalSession, space: Space) {
        self.init(
            title: terminal.tabTitle, agent: terminal.agent, status: terminal.agentStatus,
            folder: terminal.workingFolder, worktreeOf: terminal.worktreeOf,
            emoji: space.emoji, space: space.name, mode: terminal.agentMode, model: terminal.agentModel
        )
    }

    /// One way to write a row's second line.
    struct Line: Hashable {
        /// The space's name after its emoji, or the emoji alone.
        var spaceNamed: Bool
        /// What follows the agent's mark; empty for the mark alone.
        var agent: String
        /// What follows the mode's icon; empty for the icon alone.
        var mode: String
    }

    /// The second line, from all of it to the least of it: the row shows the
    /// first that fits its width. The space gives up its name first, keeping
    /// its emoji; then the mode its word, the model fast mode or ultracode,
    /// its effort, and its name. A mode of the agent's own keeps its word,
    /// its icon saying nothing.
    var lines: [Line] {
        // The agent's name stands in for a model not known yet, and goes
        // before one for an agent with no mark to tell it by.
        let name = agent.flatMap { AgentLogo.mark(for: $0) == nil || model?.model == nil ? $0.name : nil }
        // A model can be ultracode alone, switched on before the first
        // answer: without it nothing is left to say after the name.
        let said = { (model: String?) in [name, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        let word = mode?.label ?? ""
        let kept = mode?.kind == .other ? word : ""
        let full = said(model?.label)
        let all = [
            Line(spaceNamed: true, agent: full, mode: word),
            Line(spaceNamed: false, agent: full, mode: word),
            Line(spaceNamed: false, agent: full, mode: kept),
            Line(spaceNamed: false, agent: said(model?.short), mode: kept),
            Line(spaceNamed: false, agent: said(model?.model.map(AgentModel.display)), mode: kept),
            Line(spaceNamed: false, agent: "", mode: kept),
        ]
        // Without a model, or a mode, some of them say the same.
        var seen = Set<Line>()
        return all.filter { seen.insert($0).inserted }
    }
}

/// One agent, in two lines: what it is doing, in its terminal's title, and
/// its status; then its space, and after the agent's mark its model and its
/// mode. The row in front has its folder on a third. A click goes to its
/// terminal.
struct AgentRow: View {
    let space: Space
    let terminal: TerminalSession
    let active: Bool
    let select: () -> Void

    var body: some View {
        AgentRowView(facts: AgentRowFacts(terminal: terminal, space: space), active: active, select: select)
    }
}

struct AgentRowView: View {
    @Environment(\.theme) private var theme
    let facts: AgentRowFacts
    let active: Bool
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            if let agent = facts.agent, let status = facts.status {
                AgentStatusIcon(agent: agent, status: status)
                    .padding(.top, 2)
            } else {
                Color.clear.frame(width: 13, height: 13)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Text(facts.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    if let status = facts.status {
                        Text(status.label)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.color(for: status))
                            .lineLimit(1)
                            .layoutPriority(2)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    ForEach(facts.lines, id: \.self) { secondLine($0) }
                }
                // The path can be selected to be copied, and its icon opens it.
                if active {
                    HStack(spacing: 4) {
                        AgentFolderButton(folder: facts.folder, worktreeOf: facts.worktreeOf, rowHovered: hovered)
                        SelectableLabel(text: shortPath(facts.folder), color: theme.muted, click: select)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(active ? theme.selected : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help("\(facts.title)\n\(facts.folder)")
    }

    /// Where it is on the left, what it is on the right, a tone down.
    private func secondLine(_ line: AgentRowFacts.Line) -> some View {
        HStack(spacing: 0) {
            AgentBadge(emoji: facts.emoji, symbol: "square.stack", text: line.spaceNamed ? facts.space : "")
                .help("Space: \(facts.space)")
                // Not the spacer's least length, which is not counted in
                // the width `ViewThatFits` asks for: the mode's word was cut.
                .padding(.trailing, 12)
            Spacer(minLength: 0)
            if let agent = facts.agent {
                AgentBadge(agent: agent, symbol: "sparkles", text: line.agent, quiet: true)
                    .help(["Agent: \(agent.name)", facts.model?.help].compactMap { $0 }.joined(separator: "\n"))
                if let mode = facts.mode {
                    AgentBadge(symbol: mode.kind.symbol, text: line.mode, quiet: true)
                        .padding(.leading, 10)
                        .help("\(agent.name) mode: \(mode.label)" + (mode.kind == .other ? "" : " (\(mode.kind.summary))"))
                }
            }
        }
    }
}

/// The icon before an agent's folder, a branch for a git worktree. A click
/// on it, and not on the path beside it, opens the folder in Finder; with
/// Option held, a terminal there instead (`TerminalOpener`), and while
/// Option is down with the pointer on its row the icon is a terminal's.
private struct AgentFolderButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.openTerminal) private var openTerminal
    let folder: String
    let worktreeOf: String?
    /// The pointer is on its row: only then does it follow the Option key
    /// (`OptionKey`), which is not read otherwise.
    let rowHovered: Bool
    @State private var hovered = false

    var body: some View {
        // `Opening`, as for any path an agent names: a folder that is a
        // package (an app, a project) is selected in Finder, not opened, and
        // so is a file, which a terminal can report as its folder.
        Button {
            if TerminalOpener.asked { openTerminal(folder) } else { Opening.openFolder(folder) }
        } label: {
            Image(systemName: rowHovered && OptionKey.shared.held ? TerminalOpener.symbol
                : worktreeOf == nil ? "folder" : "arrow.triangle.branch")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(hovered ? theme.foreground : theme.dim)
                .frame(width: 12)
                // Short of the path beside it by a point.
                .markHighlight(hovered, diameter: 18, in: theme)
                // Easier to hit than the icon, in the room around it and
                // short of the path beside it.
                .padding(EdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 2))
                .contentShape(Rectangle())
                .padding(EdgeInsets(top: -5, leading: -5, bottom: -5, trailing: -2))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .onChange(of: rowHovered) { if rowHovered { OptionKey.shared.look() } }
        .help((worktreeOf.map { "Git worktree of \(shortPath($0))" } ?? "Folder") + " · click to open it in Finder\n\(TerminalOpener.hint)")
        .accessibilityLabel("Open folder in Finder")
    }
}
