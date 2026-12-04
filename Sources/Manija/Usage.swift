import CryptoKit
import Foundation
import Observation

/// The account an agent runs under, as far as its process says: which agent,
/// and where its configuration is. Two of these can turn out to be one
/// account (`AccountIdentity`), logged in from two folders.
struct AgentAccount: Hashable {
    /// `Agent.name`.
    let agent: String
    /// Its configuration folder.
    let root: String
    /// The variable that moved that folder, as it was set; nil when it is
    /// the agent's default one.
    let configured: String?
    let home: String
}

/// Who an account is, read from what the agent keeps of its login.
struct AccountIdentity: Equatable {
    /// The same for every folder logged in to the same account.
    let id: String
    /// What to call it: the login's email, else its folder.
    let label: String
    /// What tells it from another account under the same label: an organization.
    var detail: String?
    var plan: String?
}

/// One limit of a plan: how much of it is used, and when it starts over.
struct UsageLimit: Equatable, Identifiable {
    let id: String
    /// "Session", "Weekly", "Fable".
    let label: String
    /// 0 to 100.
    var percent: Double
    var resets: Date?
    /// The short window, the one the collapsed card sums an account up by.
    let isSession: Bool
}

/// What was last learnt of an account's limits.
struct UsageReading: Equatable {
    var limits: [UsageLimit] = []
    /// When those numbers were true.
    var read: Date?
    /// Why there are none, or why they are not fresh.
    var problem: String?
    /// The source asked not to be called again before this.
    var retryAfter: Date?
}

/// An account's usage as the card shows it.
struct AccountUsage: Identifiable, Equatable {
    let id: String
    let agent: String
    let label: String
    let plan: String?
    /// Nil until it has been read once.
    let reading: UsageReading?
}

/// Where one agent's plan limits can be read. Supporting another agent is
/// one more of these in `UsageSpec.all`; an agent without one has no usage
/// shown. `docs/agent-support.md` says what each source is.
struct UsageSpec {
    /// Who the account in a folder is. Reads files only.
    var identity: (AgentAccount) -> AccountIdentity?
    /// Its limits now.
    var read: (AgentAccount) async -> UsageReading
    /// Variables that, set, mean it runs on something other than its plan
    /// login: an API key, a token of its own, a cloud provider. The plan's
    /// limits then say nothing of it, and it has no account here.
    var offPlan: [String]

    static let all: [Agent: UsageSpec] = [
        .claudeCode: UsageSpec(
            identity: ClaudeUsage.identity, read: ClaudeUsage.read,
            offPlan: [
                "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
                "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
            ]
        ),
        .codex: UsageSpec(identity: CodexUsage.identity, read: CodexUsage.read, offPlan: ["OPENAI_API_KEY", "CODEX_API_KEY"]),
    ]
}

extension AgentAccount {
    /// The account an agent with this environment is using, for the agents
    /// whose usage can be read; nil when it runs off its plan (`offPlan`).
    static func running(_ agent: Agent, environment: [String: String]) -> AgentAccount? {
        guard let usage = UsageSpec.all[agent], let config = AgentConfig.all[agent],
              !usage.offPlan.contains(where: { !(environment[$0] ?? "").isEmpty }) else { return nil }
        return AgentAccount(
            agent: agent.name, root: config.root(in: environment),
            configured: config.accountVariable.flatMap { environment[$0] },
            home: environment["HOME"] ?? NSHomeDirectory()
        )
    }
}

// MARK: - The app's one collector

/// Reads usage for the whole app. Windows say which accounts their cards
/// are showing; the union is collected once, so an account is asked about
/// once however many agents, folders and windows it is in.
///
/// Throttled as claude-monitor is: a collection every two minutes while a
/// card is showing, never two within a minute whoever asks, a source's
/// Retry-After honoured, and the last good numbers kept when a read fails.
@MainActor
@Observable
final class UsageStore {
    static let shared = UsageStore()

    static let refreshInterval: TimeInterval = 120
    static let minimumInterval: TimeInterval = 60
    private static let stampKey = "usageLastCollect"
    private static let backoffKey = "usageBackoff"

    private(set) var identities: [AgentAccount: AccountIdentity] = [:]
    private(set) var readings: [String: UsageReading] = [:]

    /// The accounts each window's card is showing.
    @ObservationIgnored private var wanted: [UUID: [AgentAccount]] = [:]
    @ObservationIgnored private var collecting = false
    /// An account came on show while a collection was under way.
    @ObservationIgnored private var missed = false
    /// A collection put off by the throttle, for when it lifts.
    @ObservationIgnored private var queued: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// A window's card is showing these accounts.
    func want(_ accounts: [AgentAccount], by window: UUID) {
        wanted[window] = accounts
        // One not seen before is worth a collection of its own, when allowed.
        let new = accounts.contains { identities[$0] == nil }
        if timer == nil {
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    self?.collect(asked: false)
                    try? await Task.sleep(for: .seconds(Self.refreshInterval))
                }
            }
        }
        if new { collect(asked: true) }
    }

    /// A window's card is gone. With none left, nothing is read any more.
    func drop(_ window: UUID) {
        wanted[window] = nil
        guard wanted.isEmpty else { return }
        timer?.cancel()
        timer = nil
        queued?.cancel()
        queued = nil
    }

    /// The accounts among these, each once, with what is known of them.
    func usage(for accounts: [AgentAccount], at now: Date) -> [AccountUsage] {
        var rows: [AccountUsage] = []
        for account in accounts {
            let identity = identities[account] ?? Self.unknown(account)
            guard !rows.contains(where: { $0.id == identity.id }) else { continue }
            var reading = readings[identity.id]
            // A window that has started over since it was read is empty again.
            let limits = (reading?.limits ?? []).map { limit in
                var limit = limit
                if let resets = limit.resets, resets <= now { limit.percent = 0; limit.resets = nil }
                return limit
            }
            reading?.limits = limits
            rows.append(AccountUsage(id: identity.id, agent: account.agent, label: identity.label, plan: identity.plan, reading: reading))
        }
        // Two accounts under one email are told apart by their organization.
        return rows.map { row in
            guard rows.contains(where: { $0.id != row.id && $0.agent == row.agent && $0.label == row.label }),
                  let detail = identities.values.first(where: { $0.id == row.id })?.detail else { return row }
            return AccountUsage(id: row.id, agent: row.agent, label: "\(row.label) · \(detail)", plan: row.plan, reading: row.reading)
        }
    }

    private static func unknown(_ account: AgentAccount) -> AccountIdentity {
        AccountIdentity(id: "\(account.agent)\n\(account.root)", label: shortPath(account.root, home: account.home))
    }

    /// `asked`: something new is on show; a collection the throttle refuses
    /// then waits for it to lift. A periodic one is skipped: the next catches up.
    private func collect(asked: Bool) {
        guard Settings.usageShown, queued == nil else { return }
        // One is under way: what it was started without is read after it.
        guard !collecting else { missed = missed || asked; return }
        var accounts: [AgentAccount] = []
        for account in wanted.values.flatMap({ $0 }) where !accounts.contains(account) { accounts.append(account) }
        guard !accounts.isEmpty else { return }

        let defaults = UserDefaults.standard
        let now = Date()
        let wait = defaults.double(forKey: Self.stampKey) + Self.minimumInterval - now.timeIntervalSince1970
        if wait > 0, wait <= Self.minimumInterval {
            guard asked else { return }
            queued = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait + 0.25))
                guard let self, !Task.isCancelled else { return }
                self.queued = nil
                self.collect(asked: true)
            }
            return
        }
        // Claimed before reading, so a failed collection counts too.
        defaults.set(now.timeIntervalSince1970, forKey: Self.stampKey)
        collecting = true
        Task {
            await self.read(accounts)
            self.collecting = false
            if self.missed, !self.wanted.isEmpty { self.collect(asked: true) }
            self.missed = false
        }
    }

    private func read(_ accounts: [AgentAccount]) async {
        var groups: [(id: String, members: [AgentAccount])] = []
        for account in accounts {
            guard let spec = UsageSpec.all[named: account.agent] else { continue }
            let identity = await Task.detached { spec.identity(account) }.value ?? Self.unknown(account)
            if identities[account] != identity { identities[account] = identity }
            if let at = groups.firstIndex(where: { $0.id == identity.id }) {
                groups[at].members.append(account)
            } else {
                groups.append((identity.id, [account]))
            }
        }
        let backoff = UserDefaults.standard.dictionary(forKey: Self.backoffKey) as? [String: Double] ?? [:]
        let now = Date()
        let fresh = await withTaskGroup(of: (String, UsageReading).self) { tasks in
            for group in groups {
                // Told to wait: what is known stands until then.
                if let until = backoff[group.id], until > now.timeIntervalSince1970 { continue }
                guard let spec = UsageSpec.all[named: group.members[0].agent] else { continue }
                tasks.addTask {
                    // One account, one question: another folder of it is
                    // tried only when the first had no login to ask with.
                    var reading = UsageReading(problem: "Nothing to read")
                    for account in group.members {
                        reading = await spec.read(account)
                        if !reading.limits.isEmpty || reading.retryAfter != nil { break }
                    }
                    return (group.id, reading)
                }
            }
            var all: [(String, UsageReading)] = []
            for await result in tasks { all.append(result) }
            return all
        }
        var waits = backoff.filter { $0.value > now.timeIntervalSince1970 }
        for (id, reading) in fresh {
            var reading = reading
            if let until = reading.retryAfter { waits[id] = until.timeIntervalSince1970 }
            // A failed read falls back on the last good one, marked as old.
            if reading.limits.isEmpty, let last = readings[id], !last.limits.isEmpty {
                reading.limits = last.limits
                reading.read = last.read
            }
            if readings[id] != reading { readings[id] = reading }
        }
        UserDefaults.standard.set(waits, forKey: Self.backoffKey)
    }
}

// MARK: - Claude Code

/// Claude Code's plan limits: the endpoint its own `/usage` reads, asked
/// with the login the agent keeps. The login is only read, never renewed:
/// renewing it here would take it from under the running agent.
enum ClaudeUsage {
    /// `.claude.json` is beside the default folder, and inside any other.
    private static func profile(_ account: AgentAccount) -> [String: Any]? {
        let path = account.configured == nil ? account.home + "/.claude.json" : account.root + "/.claude.json"
        guard let data = FileManager.default.contents(atPath: path),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return file["oauthAccount"] as? [String: Any]
    }

    static func identity(_ account: AgentAccount) -> AccountIdentity? {
        guard let profile = profile(account), let user = profile["accountUuid"] as? String else { return nil }
        let organization = profile["organizationUuid"] as? String ?? ""
        return AccountIdentity(
            id: "\(account.agent)\n\(user)\n\(organization)",
            label: profile["emailAddress"] as? String ?? shortPath(account.root, home: account.home),
            detail: profile["organizationName"] as? String,
            plan: login(account)?["subscriptionType"] as? String
        )
    }

    /// The stored login: in the Keychain, under a name that carries a digest
    /// of the folder when it is not the default one, else in a file.
    private static func login(_ account: AgentAccount) -> [String: Any]? {
        var service = "Claude Code-credentials"
        if let configured = account.configured {
            service += "-" + SHA256.hash(data: Data(configured.utf8)).map { String(format: "%02x", $0) }.joined().prefix(8)
        }
        // Through `security`, which wrote the entry and so is not asked for
        // a password to read it back.
        let keychain = Subprocess.run("/usr/bin/security", ["find-generic-password", "-s", service, "-w"], timeout: 5)
        let stored = keychain.flatMap { $0.status == 0 && !$0.output.isEmpty ? $0.output : nil }
            ?? FileManager.default.contents(atPath: account.root + "/.credentials.json")
        guard let stored, let file = try? JSONSerialization.jsonObject(with: stored) as? [String: Any] else { return nil }
        return file["claudeAiOauth"] as? [String: Any]
    }

    /// One for every request: a session is never freed until it is
    /// invalidated, so one made per request was kept for good, every two
    /// minutes per account.
    private static let session = URLSession(configuration: .ephemeral)

    static func read(_ account: AgentAccount) async -> UsageReading {
        guard let login = login(account), let token = login["accessToken"] as? String, !token.isEmpty else {
            return UsageReading(problem: "No plan login in \(shortPath(account.root, home: account.home))")
        }
        if let expires = login["expiresAt"] as? Double, expires < Date().timeIntervalSince1970 * 1000 {
            return UsageReading(problem: "Login expired; the agent renews it when it next works")
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let retry = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 0
                return UsageReading(problem: status == 429 ? "Asked too often; trying again later" : "Usage endpoint returned HTTP \(status)",
                                    retryAfter: retry > 0 ? Date().addingTimeInterval(retry) : nil)
            }
            let limits = parse(data)
            return UsageReading(limits: limits, read: Date(), problem: limits.isEmpty ? "No limits on this plan" : nil)
        } catch {
            return UsageReading(problem: "Usage endpoint unreachable")
        }
    }

    /// `limits`: one entry per window, with its kind, percent and reset.
    static func parse(_ data: Data) -> [UsageLimit] {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limits = body["limits"] as? [[String: Any]] else { return [] }
        return limits.enumerated().compactMap { index, limit in
            guard let kind = limit["kind"] as? String, let percent = (limit["percent"] as? NSNumber)?.doubleValue else { return nil }
            let scope = limit["scope"] as? [String: Any]
            let scoped = (scope?["model"] as? [String: Any])?["display_name"] as? String ?? scope?["surface"] as? String
            let label = kind == "session" ? "Session" : kind == "weekly_all" ? "Weekly" : scoped ?? "Weekly, scoped"
            return UsageLimit(id: "\(index) \(kind) \(scoped ?? "")", label: label, percent: percent,
                              resets: (limit["resets_at"] as? String).flatMap(timestamp), isSession: kind == "session")
        }
    }
}

// MARK: - Codex

/// Codex's plan limits, from its own notes: each turn it writes what the
/// service said of them into the session's rollout file. Nothing is asked
/// of anyone, so the numbers are as old as the account's last turn.
enum CodexUsage {
    static func identity(_ account: AgentAccount) -> AccountIdentity? {
        guard let data = FileManager.default.contents(atPath: account.root + "/auth.json"),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = file["tokens"] as? [String: Any], let id = tokens["account_id"] as? String else { return nil }
        // The id token's middle part is its claims, the email among them.
        var email: String?
        if let token = tokens["id_token"] as? String, let claims = token.split(separator: ".")[safe: 1] {
            var text = claims.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            text += String(repeating: "=", count: (4 - text.count % 4) % 4)
            if let data = Data(base64Encoded: text) {
                email = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["email"] as? String
            }
        }
        return AccountIdentity(id: "\(account.agent)\n\(id)", label: email ?? shortPath(account.root, home: account.home))
    }

    static func read(_ account: AgentAccount) async -> UsageReading {
        let files = FileManager.default
        // `sessions/<year>/<month>/<day>/rollout-….jsonl`: the latest days,
        // and in them the files written to last.
        let days = folderEntries(account.root + "/sessions").prefix(2).flatMap(folderEntries).prefix(3).flatMap(folderEntries).prefix(6)
        let rollouts = days.flatMap(folderEntries).filter { $0.hasSuffix(".jsonl") }
            .compactMap { path in ((try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date).map { (path, $0) } }
            .sorted { $0.1 > $1.1 }
        for (path, written) in rollouts.prefix(12) {
            if let reading = latest(inRollout: path, written: written) { return reading }
        }
        return UsageReading(problem: "No limits recorded yet")
    }

    /// The last `rate_limits` a rollout holds, looking at its end only.
    static func latest(inRollout path: String, written: Date) -> UsageReading? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 1 << 19 ? size - 1 << 19 : 0)
        let tail = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        for line in tail.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let limits = (event["payload"] as? [String: Any])?["rate_limits"] as? [String: Any] else { continue }
            let read = (event["timestamp"] as? String).flatMap(timestamp) ?? written
            let found = ["primary", "secondary"].compactMap { name -> UsageLimit? in
                guard let window = limits[name] as? [String: Any],
                      let percent = (window["used_percent"] as? NSNumber)?.doubleValue else { return nil }
                let minutes = (window["window_minutes"] as? NSNumber)?.intValue ?? 0
                var resets = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                if resets == nil, let seconds = (window["resets_in_seconds"] as? NSNumber)?.doubleValue {
                    resets = read.addingTimeInterval(seconds)
                }
                return UsageLimit(id: name, label: label(minutes: minutes), percent: percent, resets: resets, isSession: name == "primary")
            }
            if !found.isEmpty { return UsageReading(limits: found, read: read) }
        }
        return nil
    }

    private static func label(minutes: Int) -> String {
        switch minutes {
        case 1 ... 1440: "Session"
        case 10080: "Weekly"
        case 40320 ... 44640: "Monthly"
        case 0: "Limit"
        default: "\(minutes / 1440) days"
        }
    }
}

// MARK: - Helpers

/// A time as the services write it, with or without fractions of a second.
private func timestamp(_ text: String) -> Date? {
    let plain = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    return ISO8601DateFormatter().date(from: plain)
}
