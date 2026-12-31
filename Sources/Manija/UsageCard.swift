import SwiftUI

/// The card at the bottom of the right panel, under the Agents tab or
/// every tab (`Settings.usageInEveryTab`): how much of its plan each
/// account in the window has used, and when that starts over, with the paid
/// credits it is using beyond it, if any. It folds down to one line. While
/// it is on screen its window's accounts are among those the app reads
/// (`UsageStore`); the card itself reads nothing.
struct UsageCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.sight) private var sight
    let window: UUID
    let accounts: [AgentAccount]
    @AppStorage(Settings.usageCollapsedKey) private var collapsed = false
    @State private var hovered = false

    var body: some View {
        let store = UsageStore.shared
        // Read here, so the card follows the store.
        let _ = (store.identities, store.readings)
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let rows = store.usage(for: accounts, at: time.date)
            VStack(spacing: 0) {
                header(rows)
                if !collapsed {
                    theme.border.frame(height: 1)
                    details(rows, now: time.date)
                }
            }
            .background(theme.raised, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.border, lineWidth: 1))
            .padding(8)
            // As tall as what it holds and as wide as the panel, no more.
            .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: accounts) {
            // Its window out of sight, the card is read by nobody: said
            // first, so that it is not read once for having come up.
            store.watch(window, watched: sight?.watched ?? true)
            store.want(accounts, by: window)
            guard let sight else { return }
            while !Task.isCancelled {
                await sight.change()
                store.watch(window, watched: sight.watched)
            }
        }
        .onDisappear { store.drop(window) }
    }

    /// The one line: its name and, folded, each account's session in a word.
    private func header(_ rows: [AccountUsage]) -> some View {
        // On the chevron and the name, not the whole line: there it would be
        // over the accounts' own tooltips.
        let hint = collapsed ? "Show each account's limits" : "Fold to one line"
        return HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.dim)
                .rotationEffect(.degrees(collapsed ? 0 : 90))
                .frame(width: 13, height: 13)
                .help(hint)
            Text("Usage")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovered ? theme.foreground : theme.muted)
                .help(hint)
            Spacer(minLength: 6)
            if collapsed {
                HStack(spacing: 7) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        // A dot between one agent's accounts and the next agent's.
                        if index > 0, rows[index - 1].agent != row.agent {
                            Text("·").foregroundStyle(theme.dim)
                        }
                        HStack(spacing: 3) {
                            // An agent is shown once, before the first of its
                            // accounts: by its mark, else by its first word.
                            if index == 0 || rows[index - 1].agent != row.agent {
                                if let agent = Agent.named(row.agent), AgentLogo.mark(for: agent) != nil {
                                    AgentIcon(agent: agent, size: 11)
                                        .foregroundStyle(theme.muted)
                                } else {
                                    Text(row.agent.split(separator: " ").first.map(String.init) ?? row.agent)
                                        .foregroundStyle(theme.dim)
                                }
                            }
                            let limit = row.reading?.limits.first(where: \.isSession) ?? row.reading?.limits.first
                            let percent = limit?.percent ?? row.reading?.credits?.percent
                            Text(percent.map { "\(Int($0.rounded()))%" } ?? (row.reading == nil ? "…" : "–"))
                                .foregroundStyle(percent.map { color(for: $0) } ?? theme.dim)
                        }
                        // The line's whole height, easier to hit than the figure.
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        // Which account the figure is of: two of one agent
                        // look the same here.
                        .help("\(row.agent) · \(row.label)" + (row.reading?.credits.map { "\nCredits: \($0.amount)" } ?? ""))
                    }
                }
                .font(.system(size: 11.5).monospacedDigit())
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { collapsed.toggle() } }
        .onHover { hovered = $0 }
    }

    private func details(_ rows: [AccountUsage], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                // The folded line's dot, here between every account and the next:
                // two logins of one agent are as separate as two agents.
                if index > 0 {
                    Text("·")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(theme.dim)
                        .frame(maxWidth: .infinity, maxHeight: 6)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        AgentIcon(agent: Agent.named(row.agent), size: 12)
                            .foregroundStyle(theme.muted)
                        Text(row.agent)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.foreground)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text(row.label)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    ForEach(row.reading?.limits ?? []) { limit in
                        meter(limit.label, detail: limit.resets.map { Self.resetText($0, now: now) }, percent: limit.percent)
                    }
                    if let credits = row.reading?.credits {
                        meter("Credits", detail: credits.amount, percent: credits.percent)
                    }
                    if let note = note(row) {
                        Text(note)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .help(summary(row))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One line with its bar; without a percent, the line alone.
    private func meter(_ label: String, detail: String?, percent: Double?) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(label)
                    .foregroundStyle(theme.muted)
                Spacer(minLength: 4)
                if let detail {
                    Text(detail)
                        .foregroundStyle(theme.dim)
                }
                if let percent {
                    Text("\(Int(percent.rounded()))%")
                        .foregroundStyle(color(for: percent))
                        .frame(minWidth: 30, alignment: .trailing)
                }
            }
            .font(.system(size: 11.5).monospacedDigit())
            .lineLimit(1)
            if let percent {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.muted.opacity(0.16))
                        Capsule().fill(color(for: percent))
                            .frame(width: bar.size.width * min(max(percent, 0), 100) / 100)
                    }
                }
                .frame(height: 3)
            }
        }
    }

    /// What is wrong or not yet known, under an account's limits.
    private func note(_ row: AccountUsage) -> String? {
        guard let reading = row.reading else { return "Reading…" }
        return reading.problem
    }

    private func summary(_ row: AccountUsage) -> String {
        var lines = ["\(row.agent) · \(row.label)" + (row.plan.map { " · \($0)" } ?? "")]
        for limit in row.reading?.limits ?? [] {
            lines.append("\(limit.label): \(Int(limit.percent.rounded()))%"
                + (limit.resets.map { ", \(Self.resetText($0, now: Date()))" } ?? ""))
        }
        if let credits = row.reading?.credits {
            lines.append("Credits: \(credits.amount)"
                + (credits.percent.map { ", \(Int($0.rounded()))%" } ?? "")
                + (credits.resets.map { ", \(Self.resetText($0, now: Date()))" } ?? ""))
        }
        if let read = row.reading?.read {
            lines.append("as of " + read.formatted(date: .omitted, time: .shortened))
        }
        if let problem = row.reading?.problem { lines.append(problem) }
        return lines.joined(separator: "\n")
    }

    /// Calm until a limit is nearly spent.
    private func color(for percent: Double) -> Color {
        percent >= 90 ? theme.color(for: .error) : percent >= 70 ? theme.color(for: .waiting) : theme.muted
    }

    /// "resets in 3h 12m" within a day, else the day and the time.
    static func resetText(_ resets: Date, now: Date) -> String {
        let minutes = max(Int(resets.timeIntervalSince(now) / 60), 0)
        if minutes < 60 { return "resets in \(max(minutes, 1))m" }
        if minutes < 24 * 60 { return "resets in \(minutes / 60)h \(minutes % 60)m" }
        let far = minutes >= 7 * 24 * 60
        return "resets " + resets.formatted(far ? .dateTime.day().month(.abbreviated) : .dateTime.weekday(.abbreviated).hour().minute())
    }
}
