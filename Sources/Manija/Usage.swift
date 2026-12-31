import CryptoKit
import Foundation
import Observation
import os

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

/// Paid credits an account is working on beyond its plan. There is one only
/// when it has them and is using them: one that could but does not has none.
struct UsageCredits: Equatable {
    /// "$12.40 of $50.00", "$12.40 used", "1,250 left".
    let amount: String
    /// 0 to 100 of the limit set on them; nil without one.
    var percent: Double?
    var resets: Date?
    /// The source says what is left, not what was used, so they are taken to
    /// be in use only while one of the plan's limits is spent.
    var onlyAtLimit = false

    /// Whether they are in use at a time, beside the limits as they are then.
    func inUse(beside limits: [UsageLimit], at now: Date) -> Bool {
        if let resets, resets <= now { return false }
        return !onlyAtLimit || limits.isEmpty || limits.contains { $0.percent >= 100 }
    }

    /// An amount of money as the person's region writes it.
    static func money(_ amount: Decimal, _ currency: String) -> String {
        amount.formatted(.currency(code: currency))
    }
}

/// What was last learnt of an account's limits.
struct UsageReading: Equatable {
    var limits: [UsageLimit] = []
    var credits: UsageCredits?
    /// When those numbers were true.
    var read: Date?
    /// Why there are none, or why they are not fresh.
    var problem: String?
    /// The source asked not to be called again before this.
    var retryAfter: Date?
    /// The source answered, and not with numbers: it is asked again less
    /// and less often (`UsageStore.wait(afterFailures:)`). Not for no
    /// answer at all, which is the network's doing.
    var failed = false

    /// It says nothing of the account's usage: the read failed.
    var isEmpty: Bool { limits.isEmpty && credits == nil }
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
/// Throttled as claude-monitor is, while a card can be read: a collection
/// every two minutes, never two within a minute whoever asks, a source's
/// Retry-After honoured, and the last good numbers kept when a read fails.
/// A card whose window cannot be watched (`Sight`) is read by nobody, and
/// its accounts are not collected: back in sight, they are at once if the
/// numbers are older than a collection apart. A source that fails is asked
/// again less and less often.
@MainActor
@Observable
final class UsageStore {
    static let shared = UsageStore()

    nonisolated static let refreshInterval: TimeInterval = 120
    nonisolated static let minimumInterval: TimeInterval = 60
    /// The longest a source that keeps failing, or says to wait, is left alone.
    static let longestWait: TimeInterval = 3600
    private static let stampKey = "usageLastCollect"
    private static let backoffKey = "usageBackoff"

    /// How long a source is left alone after it failed `failures` times in
    /// a row without saying how long to wait: twice the time between
    /// collections, doubling, up to half an hour.
    nonisolated static func wait(afterFailures failures: Int) -> TimeInterval {
        min(refreshInterval * pow(2, Double(min(max(failures, 1), 8))), 1800)
    }

    private(set) var identities: [AgentAccount: AccountIdentity] = [:]
    private(set) var readings: [String: UsageReading] = [:]

    /// The accounts each window's card is showing.
    @ObservationIgnored private var wanted: [UUID: [AgentAccount]] = [:]
    /// The windows whose card cannot be read now (`Sight`).
    @ObservationIgnored private var unwatched: Set<UUID> = []
    /// When each account was last in a collection, read or told to wait.
    @ObservationIgnored private var asked: [String: Date] = [:]
    /// How many times in a row each account's source has failed.
    @ObservationIgnored private var failures: [String: Int] = [:]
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

    /// A window's card can be read, or cannot: its window went out of
    /// sight, or its display to sleep. One that can again is read at once
    /// if an account of its own was last asked about longer ago than a
    /// collection apart, or never. Its own: another window's card may have
    /// been read all the while, which says nothing of this one's accounts.
    func watch(_ window: UUID, watched: Bool) {
        guard watched == unwatched.contains(window) else { return }
        if watched { unwatched.remove(window) } else { unwatched.insert(window) }
        guard watched else { return }
        let now = Date()
        let old = (wanted[window] ?? []).contains { account in
            guard let identity = identities[account], let last = asked[identity.id] else { return true }
            return now.timeIntervalSince(last) >= Self.refreshInterval
        }
        if old { collect(asked: true) }
    }

    /// A window's card is gone. With none left, nothing is read any more.
    func drop(_ window: UUID) {
        wanted[window] = nil
        unwatched.remove(window)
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
            if let credits = reading?.credits, !credits.inUse(beside: limits, at: now) { reading?.credits = nil }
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
        for (window, shown) in wanted where !unwatched.contains(window) {
            for account in shown where !accounts.contains(account) { accounts.append(account) }
        }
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
        for group in groups { asked[group.id] = now }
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
                        if !reading.isEmpty || reading.retryAfter != nil { break }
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
            failures[id] = reading.failed ? (failures[id] ?? 0) + 1 : nil
            // As long as it says, within reason; saying nothing, longer
            // each time it fails.
            if let until = reading.retryAfter {
                waits[id] = min(until.timeIntervalSince1970, now.timeIntervalSince1970 + Self.longestWait)
            } else if let failed = failures[id] {
                waits[id] = now.timeIntervalSince1970 + Self.wait(afterFailures: failed) - Self.refreshInterval / 2
            }
            // A failed read falls back on the last good one, marked as old.
            if reading.isEmpty, let last = readings[id], !last.isEmpty {
                reading.limits = last.limits
                reading.credits = last.credits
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
        guard let data = fileStart(path, limit: 64 << 20),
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
            plan: login(account)?.plan
        )
    }

    /// What is used of a stored login, and when it was read.
    private struct Login {
        let token: String?
        /// In milliseconds since 1970, as it is kept.
        let expires: Double?
        let plan: String?
        let read = Date()
    }

    /// The login just read for each account, by its entry's name and
    /// folder: a collection asks for it twice, for the plan and for the
    /// numbers, and each read of the Keychain starts a program.
    private static let logins = OSAllocatedUnfairLock(initialState: [String: Login]())
    /// How long one is kept: less than the least time between collections.
    private static let loginKept: TimeInterval = 30

    /// The stored login: in the Keychain, under a name that carries a digest
    /// of the folder when it is not the default one, else in a file.
    private static func login(_ account: AgentAccount) -> Login? {
        var service = "Claude Code-credentials"
        if let configured = account.configured {
            service += "-" + SHA256.hash(data: Data(configured.utf8)).map { String(format: "%02x", $0) }.joined().prefix(8)
        }
        let key = service + "\n" + account.root
        if let kept = logins.withLock({ $0[key] }), kept.read.timeIntervalSinceNow > -loginKept { return kept }
        // Through `security`, which wrote the entry and so is not asked for
        // a password to read it back.
        let keychain = Subprocess.run("/usr/bin/security", ["find-generic-password", "-s", service, "-w"], timeout: 5, limit: 1 << 20)
        let stored = keychain.flatMap { $0.status == 0 && !$0.cut && !$0.output.isEmpty ? $0.output : nil }
            ?? fileStart(account.root + "/.credentials.json", limit: 1 << 20)
        guard let stored, let file = try? JSONSerialization.jsonObject(with: stored) as? [String: Any],
              let found = file["claudeAiOauth"] as? [String: Any] else {
            logins.withLock { $0[key] = nil }
            return nil
        }
        let login = Login(token: found["accessToken"] as? String, expires: found["expiresAt"] as? Double, plan: found["subscriptionType"] as? String)
        logins.withLock { all in
            all = all.filter { $0.value.read.timeIntervalSinceNow > -loginKept }
            all[key] = login
        }
        return login
    }

    /// One for every request: a session is never freed until it is
    /// invalidated, so one made per request was kept for good, every two
    /// minutes per account.
    private static let session = URLSession(configuration: .ephemeral)

    static func read(_ account: AgentAccount) async -> UsageReading {
        guard let login = login(account), let token = login.token, !token.isEmpty else {
            return UsageReading(problem: "No plan login in \(shortPath(account.root, home: account.home))")
        }
        if let expires = login.expires, expires < Date().timeIntervalSince1970 * 1000 {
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
                                    retryAfter: retry > 0 ? Date().addingTimeInterval(retry) : nil, failed: true)
            }
            var reading = parse(data)
            reading.read = Date()
            if reading.isEmpty { reading.problem = "No limits on this plan" }
            return reading
        } catch {
            // No answer at all, as with no network: not the source failing,
            // so it is asked again at the usual pace and the numbers are
            // back within one collection of the network.
            return UsageReading(problem: "Usage endpoint unreachable")
        }
    }

    /// `limits`: one entry per window, with its kind, percent and reset.
    /// `spend`: the usage credits, in the same answer.
    static func parse(_ data: Data) -> UsageReading {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return UsageReading() }
        let limits = (body["limits"] as? [[String: Any]] ?? []).enumerated().compactMap { index, limit -> UsageLimit? in
            guard let kind = limit["kind"] as? String, let percent = (limit["percent"] as? NSNumber)?.doubleValue else { return nil }
            let scope = limit["scope"] as? [String: Any]
            let scoped = (scope?["model"] as? [String: Any])?["display_name"] as? String ?? scope?["surface"] as? String
            let label = kind == "session" ? "Session" : kind == "weekly_all" ? "Weekly" : scoped ?? "Weekly, scoped"
            return UsageLimit(id: "\(index) \(kind) \(scoped ?? "")", label: label, percent: percent,
                              resets: (limit["resets_at"] as? String).flatMap(timestamp), isSession: kind == "session")
        }
        return UsageReading(limits: limits, credits: (body["spend"] as? [String: Any]).flatMap(credits))
    }

    /// Turned on, and something spent of them. `percent` is 0, not absent,
    /// when no limit is set, so it counts only beside a limit.
    private static func credits(_ spend: [String: Any]) -> UsageCredits? {
        guard spend["enabled"] as? Bool == true, let used = money(spend["used"]), used.amount > 0 else { return nil }
        let text = UsageCredits.money(used.amount, used.currency)
        guard let limit = money(spend["limit"]) else { return UsageCredits(amount: "\(text) used") }
        return UsageCredits(amount: "\(text) of \(UsageCredits.money(limit.amount, limit.currency))",
                            percent: (spend["percent"] as? NSNumber)?.doubleValue)
    }

    /// `{"amount_minor": 1240, "currency": "USD", "exponent": 2}` is $12.40.
    private static func money(_ value: Any?) -> (amount: Decimal, currency: String)? {
        guard let value = value as? [String: Any], let minor = value["amount_minor"] as? NSNumber,
              let currency = value["currency"] as? String,
              let exponent = (value["exponent"] as? NSNumber)?.intValue, 0 ... 6 ~= exponent else { return nil }
        return (minor.decimalValue / pow(10, exponent), currency)
    }
}

// MARK: - Codex

/// Codex's plan limits, from its own notes: each turn it writes what the
/// service said of them into the session's rollout file. Nothing is asked
/// of anyone, so the numbers are as old as the account's last turn.
enum CodexUsage {
    static func identity(_ account: AgentAccount) -> AccountIdentity? {
        guard let data = fileStart(account.root + "/auth.json", limit: 1 << 20),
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
        // `sessions/<year>/<month>/<day>/rollout-….jsonl`: the latest days,
        // and in them the files written to last.
        let days = folderEntries(account.root + "/sessions").prefix(2).flatMap(folderEntries).prefix(3).flatMap(folderEntries).prefix(6)
        let rollouts = days.flatMap(folderEntries).filter { $0.hasSuffix(".jsonl") }
            .compactMap { path in fileDates(path).map { (path, $0.modified) } }
            .sorted { $0.1 > $1.1 }
        for (path, written) in rollouts.prefix(12) {
            if let reading = latest(inRollout: path, written: written) { return reading }
        }
        return UsageReading(problem: "No limits recorded yet")
    }

    /// The last `rate_limits` a rollout holds, looking at its end only.
    static func latest(inRollout path: String, written: Date) -> UsageReading? {
        guard let handle = regularFile(path) else { return nil }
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
            let reading = UsageReading(limits: found, credits: credits(limits), read: read)
            if !reading.isEmpty { return reading }
        }
        return nil
    }

    /// What was spent of the limit a workspace sets on a person, when there
    /// is one; else the credits left, which Codex notes without saying what
    /// was used. Its amounts are text.
    private static func credits(_ limits: [String: Any]) -> UsageCredits? {
        func amount(_ value: Any?) -> Decimal? { (value as? String).flatMap { Decimal(string: $0) } }
        func count(_ amount: Decimal) -> String { amount.formatted(.number.precision(.fractionLength(0 ... 2))) }
        if let own = limits["individual_limit"] as? [String: Any], let used = amount(own["used"]), used > 0,
           let limit = amount(own["limit"]) {
            let isMoney = own["unit"] as? String == "usd"
            return UsageCredits(
                amount: isMoney ? "\(UsageCredits.money(used, "USD")) of \(UsageCredits.money(limit, "USD"))" : "\(count(used)) of \(count(limit))",
                percent: (own["remaining_percent"] as? NSNumber).map { 100 - $0.doubleValue },
                resets: (own["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            )
        }
        guard let credits = limits["credits"] as? [String: Any], credits["has_credits"] as? Bool == true else { return nil }
        if credits["unlimited"] as? Bool == true { return UsageCredits(amount: "unlimited", onlyAtLimit: true) }
        guard let left = amount(credits["balance"]), left > 0 else { return nil }
        return UsageCredits(amount: "\(count(left)) left", onlyAtLimit: true)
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
    let plain = fractions.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    return isoDates.date(from: plain)
}

/// Made once: a rollout is read a line at a time, each with a time in it.
private let fractions = try! NSRegularExpression(pattern: #"\.\d+"#)
/// Safe to share between threads, as its class says.
private nonisolated(unsafe) let isoDates = ISO8601DateFormatter()
