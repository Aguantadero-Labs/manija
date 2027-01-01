import AppKit
import Combine
import GhosttyKit
import GhosttyTerminal
import Observation

/// The terminal's view. libghostty binds keys of its own (⌘T, ⌘D, ⌘N…) and
/// would take them first; the app's menu gets the first look instead.
///
/// It also tells its terminal's `WrappedLinks` where the pointer is and
/// which keys are held, and keeps from libghostty a click that opens a path
/// found there.
final class TerminalHostView: TerminalView {
    /// The paths broken over rows under its pointer; set by its terminal.
    var links: WrappedLinks?
    /// Whether the press under way was on one of those.
    private var onLink = false

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    // libghostty first: it says which link of its own is under the pointer.
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        links?.moved(to: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        links?.moved(to: nil, flags: event.modifierFlags)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        links?.moved(to: window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }, flags: event.modifierFlags)
    }

    override func scrollWheel(with event: NSEvent) {
        links?.clear()
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onLink = links?.pressed(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags) == true
        guard onLink else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)
    }

    override func mouseDragged(with event: NSEvent) {
        if !onLink { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard onLink else { return super.mouseUp(with: event) }
        onLink = false
        links?.released()
    }
}

/// One terminal: a libghostty surface running the user's shell.
@MainActor
@Observable
final class TerminalSession: Identifiable {
    let id = UUID()
    @ObservationIgnored let state: TerminalViewState

    /// The coding agent running in it, and what that agent is doing.
    private(set) var agent: Agent?
    private(set) var agentStatus: AgentStatus? {
        didSet { if agentStatus != oldValue { statusSince = Date() } }
    }
    /// When its agent's status last changed: the latest goes first in its group.
    private(set) var statusSince = Date()
    /// The mode that agent is in, for the agents that have and show one.
    private(set) var agentMode: AgentMode?
    /// The model that agent answers with and its effort, for the agents
    /// that say so on screen or in their session's file.
    private(set) var agentModel: AgentModel?
    /// The account that agent runs under, when its usage can be read and
    /// usage is on in Settings; read once per process.
    private(set) var agentAccount: AgentAccount?
    @ObservationIgnored private var accountPID: pid_t?
    /// The program in its foreground, when that is neither an agent nor the
    /// shell waiting for a command.
    private(set) var process: RunningProcess?
    /// The helpers its agent has at work, read every other look.
    private(set) var subAgents: [SubAgent] = []
    /// What its agent left running in the background, read with the
    /// sub-agents: those its conversation records, and while it is at its
    /// prompt with no sub-agent at work any other command of its own still
    /// going (`BackgroundTask.left`).
    private(set) var backgroundTasks: [BackgroundTask] = []
    /// Every command of its agent's still running, as last read.
    @ObservationIgnored private var readBackground: [BackgroundTask] = []
    /// What the screen said last, once said twice, and whether the person
    /// had the terminal in front of them then.
    @ObservationIgnored private var screenStatus: AgentStatus?
    @ObservationIgnored private var lastSeen = true
    /// The folder its agent says it works in, read with the sub-agents.
    private(set) var agentFolder: String?
    /// When its agent works in a git worktree, the main folder of the
    /// repository it belongs to. Looked up off the main thread each time
    /// the folder changes.
    private(set) var worktreeOf: String?
    @ObservationIgnored private var checkedFolder: String?
    @ObservationIgnored private var looks = 0
    /// What was read of each process of the job in its foreground.
    @ObservationIgnored private var jobRead: [pid_t: ProcessRead] = [:]
    /// The agent found in that job last time, and its process.
    @ObservationIgnored private var found: (agent: Agent, pid: pid_t)?
    /// Reading its agent's files off the main thread, and for which process.
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var readPID: pid_t?
    /// What the screen said last time, kept until it says it twice.
    @ObservationIgnored private var pendingStatus: AgentStatus?
    /// The mode the agent's command line started it in, read once per process.
    @ObservationIgnored private var launchedMode: (pid: pid_t, mode: AgentMode?)?
    /// The mode its session's file says it is in, read with the sub-agents.
    @ObservationIgnored private var storedMode = ModeReading.unknown
    /// The model its command line started it on, read once per process.
    @ObservationIgnored private var launchedModel: (pid: pid_t, model: AgentModel?)?
    /// The model its session's file says, read with the sub-agents; kept
    /// while a new conversation (`/clear`) has not answered yet.
    @ObservationIgnored private var storedModel: AgentModel?
    /// The model its screen last showed, kept while something covers it.
    @ObservationIgnored private var shownModel: AgentModel?
    /// Keeps its tab's focus in step with the keyboard; set by the space.
    @ObservationIgnored var focusObserver: AnyCancellable?
    /// Shows a file in the viewer; set by the space.
    @ObservationIgnored var onOpenFile: ((String) -> Void)?
    /// Its find bar (⌘F), shown or not.
    let find = TerminalFind()
    /// The paths its program broke over rows, underlined and opened under
    /// the pointer while Command is held.
    @ObservationIgnored let links: WrappedLinks

    /// Its AppKit view, once SwiftUI has made it.
    @ObservationIgnored private weak var hostView: TerminalHostView?
    /// That view, held while its space is on its way to another window. Its
    /// surface, and so its shell and screen, live in the view, and the
    /// window it leaves lets go of it. The window it arrives in takes it.
    @ObservationIgnored private let carried = MainReleased<TerminalHostView>()
    /// Whether its tab is the one on screen.
    @ObservationIgnored private var shown = true

    /// The title its program set, and the folder its shell reports (OSC 7),
    /// copied from `state` as they change. Views read these and not `state`,
    /// which also publishes its scrollbar, grid size, focus and bell: while
    /// output streams that is once a turn of the run loop, and every row,
    /// tab and header watching it would be drawn again for nothing.
    ///
    /// The title is shown at a pace (`TitlePace`): agents animate a spinner
    /// in it, about ten frames a second each, and every frame redraws its
    /// rows. The status is read off `state.title`, which is never held back.
    private(set) var title = ""
    private(set) var reportedFolder: String?
    @ObservationIgnored private var watching: [AnyCancellable] = []
    /// The title not shown yet, when one was last shown, and whether it
    /// waits its turn with `TitlePace`.
    @ObservationIgnored private var heldTitle: String?
    @ObservationIgnored private var titleShown = Date.distantPast
    @ObservationIgnored private var titleQueued = false

    /// What it is called wherever it is listed, in the tab bar, the sidebar
    /// and the Agents tab: the title its program set, or "Terminal" until one does.
    var tabTitle: String { title.isEmpty ? "Terminal" : title }

    /// The folder its header shows: the one its shell reports, else where it started.
    var headerFolder: String? { reportedFolder ?? state.configuration.workingDirectory }

    /// Shows a new title now if none was shown in the last `TitlePace.interval`
    /// and no other waits, else in its turn (`TitlePace`). The latest title
    /// is always the one shown in the end.
    private func retitle(_ next: String) {
        heldTitle = next
        guard !titleQueued else { return }
        if titleReady, TitlePace.takeTurnNow() { return showHeldTitle() }
        titleQueued = true
        TitlePace.queue(self)
    }

    /// When the title held back may be shown.
    fileprivate var titleReadyAt: Date { titleShown.addingTimeInterval(TitlePace.interval) }
    fileprivate var titleReady: Bool { titleReadyAt <= Date() }

    /// Shows the title held back; `TitlePace` calls it in its turn.
    fileprivate func showHeldTitle() {
        titleQueued = false
        guard let next = heldTitle else { return }
        heldTitle = nil
        titleShown = Date()
        if next != title { title = next }
    }

    init(folder: String, controller: TerminalController) {
        state = TerminalViewState(controller: controller)
        links = WrappedLinks(state: state)
        state.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: folder
        )
        // `@Published` tells before it sets: the value comes with it.
        watching = [
            state.$title.removeDuplicates().sink { [weak self] title in
                MainActor.assumeIsolated { self?.retitle(title) }
            },
            state.$workingDirectory.removeDuplicates().sink { [weak self] folder in
                MainActor.assumeIsolated { self?.reportedFolder = folder }
            },
        ]
        state.makePlatformView = { [weak self] in
            // The view it has, when it has one: SwiftUI asks again when its
            // space has moved to another window, and a new view would be a
            // new surface with a new shell.
            if let view = self?.carried.value ?? self?.hostView {
                self?.carried.value = nil
                return view
            }
            let view = TerminalHostView(frame: .zero)
            view.isHidden = self?.shown == false
            view.links = self?.links
            self?.links.attach(to: view)
            self?.hostView = view
            view.setResizeThrottle(milliseconds: ResizePace.throttle(for: self?.agent))
            return view
        }
        // A path broken over rows is a link here, where libghostty has a
        // piece of one or none (`WrappedLinks`).
        links.folders = { [weak self] in self.map { [$0.agentFolder, $0.cwd].compactMap { $0 } } ?? [] }
        links.open = { [weak self] path in self?.openFile([path]) }
        state.onHoverLink = { [weak self] link in self?.links.hovers(link) }
        // A link on its screen clicked with Command held (with Shift too
        // while a program there takes the mouse). Taken here, or libghostty's
        // own opener refuses it: a web or mail address in the browser or the
        // mail app, a file the viewer shows in a tab, any other file or
        // folder as `Opening` says. A path that does not start at the root
        // is looked for where its agent works, then where its shell is.
        state.onOpenURL = { [weak self] link, kind in
            guard let self else { return false }
            // Each opens once libghostty is done with the click.
            if let url = ViewerLink.address(link) {
                DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                return true
            }
            // A link the program named (OSC 8): its words are the program's
            // and so is where it leads, which the screen does not show. As a
            // link in a page (`ViewerPane.follow`): no app is given the file.
            if kind == .osc8 { return self.openFile([link], named: true) }
            // A path found in the text may be one row's piece of a longer
            // one (`WrappedPath`). The rows are read a turn later too:
            // libghostty may hold the screen's lock during the click.
            if kind == .unknown, let view = self.hostView, let point = self.clickPoint(in: view) {
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self else { return }
                    let cell = view?.viewportCell(at: point)
                    self.openFile(cell.map { self.wrappedPaths(link, at: $0) } ?? [link])
                }
                return true
            }
            return self.openFile([link])
        }
        // An unsafe paste and a program writing the clipboard ask first.
        state.onClipboardConfirmationRequest = { [weak self] request in
            confirmClipboard(request, on: self?.hostView?.window)
        }
        // The find bar asks libghostty's search for what is typed in it and
        // shows what the search reports. libghostty's own keys ask for the
        // bar too (⌘F, and ⌘E with the selection) and end the search
        // (Escape): a request for the bar is answered a turn later, once
        // libghostty is done with the key, since the bar searches at once.
        find.perform = { [weak self] action in self?.state.performBindingAction(action) ?? false }
        find.onClose = { [weak self] in self?.state.requestFocus() }
        state.onSearch = { [weak self] event in
            guard let find = self?.find else { return }
            guard case .started = event else { return find.report(event) }
            DispatchQueue.main.async { find.report(event) }
        }
    }

    /// Keeps its view until another window shows it (`carried`).
    func carryView() {
        if let hostView { carried.value = hostView }
    }

    /// The config of the window it is in, while its surface has yet to take
    /// it, and the one its surface last took by itself.
    @ObservationIgnored private var look: String?
    @ObservationIgnored private var worn: String?

    /// Takes the colors of the window it is in, given as that window's
    /// config. Its surface belongs for good to the libghostty app of the
    /// window it was opened in, and takes every config that app is given;
    /// in another window it is given that window's by itself. `appChanged`:
    /// its own app has just been given a config, so its surface has that one.
    func wear(_ config: String, appChanged: Bool = false) {
        if appChanged { worn = nil }
        look = config
        dress()
    }

    /// Gives its surface the config it is to wear, once it has a surface.
    private func dress() {
        guard let look else { return }
        guard look != worn ?? state.controller.renderedConfig else { return self.look = nil }
        guard let raw = rawSurface else { return }
        // Asked once: this is called again on a timer while it has a look
        // to take, and a config that cannot be made would be made each time.
        self.look = nil
        // The surface takes what it needs from the config before this
        // returns, so the same one can go on to the next terminal.
        guard TerminalLook.with(look, { ghostty_surface_update_config(raw, $0) }) else { return }
        worn = look
    }

    /// Shows or hides it as its tab comes and goes. Every terminal stays
    /// mounted, stacked over the others; AppKit must not see the ones out of
    /// view, or the topmost takes the drops and pointer meant for the one
    /// showing. Its shell and screen are untouched. `focus`: it is the one
    /// that should have the keyboard once shown.
    func setShown(_ shown: Bool, focus: Bool) {
        self.shown = shown
        drawIfSeen()
        find.setInView(shown)
        if let view = hostView {
            // Hiding the first responder has AppKit hand the keyboard to
            // whichever view is next; give it up first instead.
            if !shown, view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
            view.isHidden = !shown
        }
        if shown, focus { state.requestFocus() }
    }

    /// Whether its window can be seen at all: not minimized, hidden with the
    /// app, on another desktop or wholly covered. Set by the app delegate.
    @ObservationIgnored private var windowSeen = true

    /// The package stops drawing a window it hears go out of sight, but
    /// takes a window to be in sight until it hears otherwise: one restored
    /// to another desktop, or covered before it was first shown, would draw
    /// its terminal at the display's rate for nobody. So a terminal draws
    /// only while its tab is showing and its window can be seen.
    func setWindowSeen(_ seen: Bool) {
        guard seen != windowSeen else { return }
        windowSeen = seen
        drawIfSeen()
    }

    private func drawIfSeen() {
        let draw = shown && windowSeen
        if state.isSurfaceVisible != draw { state.isSurfaceVisible = draw }
    }

    /// libghostty's own handle. The Swift wrapper keeps it private and has
    /// no call for what is asked of it below, so it is read by reflection.
    private var rawSurface: ghostty_surface_t? {
        guard let surface = state.surface else { return nil }
        return Mirror(reflecting: surface).children.first { $0.label == "surface" }?.value as? ghostty_surface_t
    }

    /// The program running in it, if the shell is not just waiting at its
    /// prompt; "" when it has no name.
    var runningProgram: String? {
        guard let raw = rawSurface else { return nil }
        let group = foregroundGroup(raw)
        guard isBusy(raw, group) else { return nil }
        return program(inFront: group, raw).map(Agent.processName) ?? ""
    }

    /// The leader of its foreground process group; 0 when there is none.
    private func foregroundGroup(_ raw: ghostty_surface_t) -> pid_t {
        pid_t(truncatingIfNeeded: ghostty_surface_foreground_pid(raw))
    }

    /// Its shell, found once: its process, `login` above it, and its name.
    /// `exec` keeps the number, and the terminal closes when the shell ends.
    @ObservationIgnored private var shell: (pid: pid_t, login: pid_t, name: String)?
    /// Times it was looked for and not found, up to `shellLookLimit`: in the
    /// first moment `login` has not started it yet. Past that, the process in
    /// front is taken for a program, as libghostty's word has it.
    @ObservationIgnored private var shellLooks = 0
    private static let shellLookLimit = 20

    private func findShell(_ group: pid_t) -> (pid: pid_t, login: pid_t, name: String)? {
        if shell == nil, group > 0, shellLooks < Self.shellLookLimit {
            shellLooks += 1
            if let pid = TerminalShell.shell(inFront: group), let family = ProcessFiles.family(of: pid) {
                shell = (pid, family.parent, family.name)
            }
        }
        return shell
    }

    /// Whether its shell has been seen giving a command a group of its own
    /// (job control): from then on, the shell leading the group in front is
    /// running nothing, and its children need not be listed, which takes the
    /// kernel a look at every process there is.
    @ObservationIgnored private var shellHasJobControl = false

    /// The program in front, given the foreground group's leader: that
    /// process, unless it is the shell. Nil when the shell is at its prompt.
    private func program(inFront group: pid_t, _ raw: ghostty_surface_t) -> pid_t? {
        guard group > 0 else { return nil }
        guard let shell = findShell(group) else { return group }
        if group != shell.pid, group != shell.login {
            shellHasJobControl = true
            return group
        }
        // Its own group or `login`'s, which a shell without job control
        // (elvish, PowerShell, xonsh) never leaves. A shell that marks its
        // prompt (OSC 133) says when it is at it.
        guard ghostty_surface_needs_confirm_quit(raw) else {
            shellMarksPrompt = true
            return nil
        }
        // A shell that `exec`d a program is that program now, in the same
        // process: zsh and bash move it to `login`'s group first, fish not.
        if ProcessFiles.family(of: shell.pid)?.name != shell.name { return shell.pid }
        // Past a prompt it marked, in front, it is busy with a builtin
        // (`read`, a loop).
        if shellMarksPrompt { return shell.pid }
        // One that marks none never says: it is at it, unless it runs a
        // command in the group in front.
        if group == shell.pid, shellHasJobControl { return nil }
        return TerminalShell.command(of: shell.pid, in: group)
    }

    /// Whether its shell has been seen at a prompt it marked: from then on,
    /// libghostty's word is taken for it.
    @ObservationIgnored private var shellMarksPrompt = false

    /// Whether something other than the shell at its prompt has the terminal.
    private func isBusy(_ raw: ghostty_surface_t, _ group: pid_t) -> Bool {
        guard ghostty_surface_needs_confirm_quit(raw) else { return false }
        return group <= 0 || program(inFront: group, raw) != nil
    }

    /// The visible screen, as text.
    private func screenText(_ raw: ghostty_surface_t) -> String {
        String(decoding: screenBytes(raw), as: UTF8.self)
    }

    /// The visible screen, as the bytes of its text: what a look compares
    /// with the last one's before it reads anything in them (`readScreen`).
    private func screenBytes(_ raw: ghostty_surface_t) -> Data {
        let corner = { (coord: ghostty_point_coord_e) in ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: coord, x: 0, y: 0) }
        let all = ghostty_selection_s(top_left: corner(GHOSTTY_POINT_COORD_TOP_LEFT), bottom_right: corner(GHOSTTY_POINT_COORD_BOTTOM_RIGHT), rectangle: false)
        return bytes(raw, all)
    }

    private func text(_ raw: ghostty_surface_t, _ selection: ghostty_selection_s) -> String {
        String(decoding: bytes(raw, selection), as: UTF8.self)
    }

    private func bytes(_ raw: ghostty_surface_t, _ selection: ghostty_selection_s) -> Data {
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(raw, selection, &text) else { return Data() }
        defer { ghostty_surface_free_text(raw, &text) }
        guard let bytes = text.text else { return Data() }
        return Data(bytes: bytes, count: Int(text.text_len))
    }

    /// Opens the first of `links` that names a file or folder that is there:
    /// in the viewer when it shows it, else as `Opening` says. `named`: the
    /// link is one whose words are not its path, so the person has not read
    /// what they open: a folder still opens in Finder, and any other file
    /// is only selected there.
    @discardableResult
    private func openFile(_ links: [String], named: Bool = false) -> Bool {
        let folders = [agentFolder, cwd].compactMap { $0 }
        for link in links {
            if let open = onOpenFile, let file = ViewerLink.file(link, in: folders) {
                DispatchQueue.main.async { open(file) }
                return true
            }
            if let path = ViewerLink.existing(link, in: folders) {
                DispatchQueue.main.async { if named { Opening.openFolder(path) } else { Opening.open(path) } }
                return true
            }
        }
        return false
    }

    /// Where the click being handled is, in `view`.
    private func clickPoint(in view: NSView) -> NSPoint? {
        guard let window = view.window else { return nil }
        let event = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp && $0.window === window ? $0 : nil }
        return view.convert(event?.locationInWindow ?? window.mouseLocationOutsideOfEventStream, from: nil)
    }

    /// What `link`, clicked at `cell`, may be with the rows around it.
    private func wrappedPaths(_ link: String, at cell: TerminalViewportCell) -> [String] {
        guard let raw = rawSurface else { return [link] }
        let size = ghostty_surface_size(raw)
        let columns = Int(size.columns)
        guard cell.row >= 0, cell.row < Int(size.rows), cell.column >= 0, cell.column < columns else { return [link] }
        let first = max(cell.row - WrappedPath.reach, 0)
        let last = min(cell.row + WrappedPath.reach, Int(size.rows) - 1)
        return WrappedPath.candidates(
            link,
            rows: (first ... last).map { rowText(raw, $0, through: columns - 1) },
            row: cell.row - first,
            // Counted in characters: a wide one before it takes two columns.
            character: max(rowText(raw, cell.row, through: cell.column).count - 1, 0),
            columns: columns
        )
    }

    /// One row of the visible screen, to a column. Read alone, since a read
    /// of several joins the rows the terminal itself wrapped.
    private func rowText(_ raw: ghostty_surface_t, _ row: Int, through column: Int) -> String {
        let point = { (x: Int) in ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(x), y: UInt32(row)) }
        return text(raw, ghostty_selection_s(top_left: point(0), bottom_right: point(column), rectangle: false))
    }

    /// What was read of a process of its foreground job. It is read again
    /// only when the same process has become another program: its name is
    /// cheap to check, its arguments are not.
    private struct ProcessRead {
        let name: String
        let agent: Agent?
        var details: ProcessDetails?
    }

    /// The agent in the job of process group `group`, however it was
    /// started, and its process (`ForegroundJob`).
    private func agentInFront(_ group: pid_t) -> (agent: Agent, pid: pid_t)? {
        // The one found last time, while it is still there as the same program.
        // Its own group is asked for: listing a group's processes has the
        // kernel go through every process there is, twice a second an agent.
        if let found, getpgid(found.pid) == group,
           jobRead[found.pid]?.name == Agent.processName(found.pid) { return found }
        // And a job no agent was found in is not listed at every look
        // either (`JobPace`): a server or an editor stays in front for hours.
        if let missed, missed.group == group, !JobPace.isDue(look: looks, first: missed.first, listed: missed.listed) {
            found = nil
            return nil
        }
        let job = ForegroundJob.processes(group: group)
        jobRead = jobRead.filter { job.contains($0.key) }
        found = job.lazy.compactMap { pid in self.identify(pid).map { (agent: $0, pid: pid) } }.first
        missed = found == nil ? (group, missed?.group == group ? missed?.first ?? looks : looks, looks) : nil
        return found
    }

    /// The job in front that no agent was found in: its group, the look it
    /// was first listed at and the one it was last.
    @ObservationIgnored private var missed: (group: pid_t, first: Int, listed: Int)?

    /// The agent `pid` is, if any.
    private func identify(_ pid: pid_t) -> Agent? {
        let name = Agent.processName(pid)
        if let read = jobRead[pid], read.name == name { return read.agent }
        var details: ProcessDetails?
        let agent = Agent.identify(name: name) {
            let read = Agent.processDetails(pid)
            details = read
            return read
        }
        // One just started may not be readable yet: it is looked at again.
        jobRead[pid] = name.isEmpty || details?.isEmpty == true ? nil : ProcessRead(name: name, agent: agent, details: details)
        return agent
    }

    /// How `pid` was started, read once per process.
    private func details(of pid: pid_t) -> ProcessDetails {
        if let details = jobRead[pid]?.details { return details }
        let details = Agent.processDetails(pid)
        if jobRead[pid] != nil, !details.isEmpty { jobRead[pid]?.details = details }
        return details
    }

    /// Looks at which program has the terminal and, if it is an agent, at
    /// its screen. Called on a timer. `seen`: the person has it in front of them.
    func refreshAgent(seen: Bool) {
        guard let raw = rawSurface else { return }
        // Moved to another window before it had a surface to color.
        if look != nil { dress() }
        let group = foregroundGroup(raw)
        refreshShellFolder(group)
        typeResume(raw, group)
        // The program in front: nil while the shell is at its prompt, when
        // there is no job to look through. Its job's leader need not be the agent.
        let front = program(inFront: group, raw)
        // Back at the prompt: the next job is a new one, whatever its number.
        if front == nil { missed = nil }
        let inFront = front != nil ? agentInFront(group) : nil
        let agent = inFront?.agent
        if agent != self.agent {
            self.agent = agent
            hostView?.setResizeThrottle(milliseconds: ResizePace.throttle(for: agent))
        }
        let running = agent == nil ? front.flatMap { foregroundProcess($0, raw) } : nil
        if running != process { process = running }
        looks += 1
        guard let agent, let pid = inFront?.pid else {
            pendingStatus = nil
            screenStatus = nil
            screenRead = nil
            launchedMode = nil
            if agentStatus != nil { agentStatus = nil }
            if agentMode != nil { agentMode = nil }
            accountPID = nil
            if agentAccount != nil { agentAccount = nil }
            readPID = nil
            storedMode = .unknown
            launchedModel = nil
            storedModel = nil
            shownModel = nil
            if agentModel != nil { agentModel = nil }
            if !subAgents.isEmpty { subAgents = [] }
            readBackground = []
            if !backgroundTasks.isEmpty { backgroundTasks = [] }
            if agentFolder != nil { agentFolder = nil }
            return
        }
        let details = details(of: pid)
        if !Settings.usageShown {
            accountPID = nil
            if agentAccount != nil { agentAccount = nil }
        } else if accountPID != pid {
            accountPID = pid
            let account = AgentAccount.running(agent, environment: details.environment)
            if account != agentAccount { agentAccount = account }
        }
        let screen = readScreen(raw, of: agent)
        if readPID != pid || filesAreDue { readFiles(of: agent, pid: pid, environment: details.environment) }
        checkWorktree()

        refreshMode(of: agent, pid: pid, shown: screen.mode, arguments: details.arguments)
        refreshModel(of: agent, pid: pid, shown: screen.model, arguments: details.arguments)
        let read = screen.status
        // A redraw can blank the busy line for a frame: calming down has to
        // show twice in a row, while starting work or asking shows at once.
        if read == .idle || read == .error, read != pendingStatus, screenStatus == .working || screenStatus == .waiting {
            pendingStatus = read
            return
        }
        pendingStatus = read
        screenStatus = read
        lastSeen = seen
        settleStatus()
    }

    /// What an agent's screen and title said at a look, kept for as long as
    /// both stay as they were.
    private struct ScreenRead {
        let agent: Agent
        let screen: Data
        let title: String
        let mode: ModeReading
        let model: AgentModel?
        let status: AgentStatus
    }

    @ObservationIgnored private var screenRead: ScreenRead?
    /// The look its agent's screen or title last changed at.
    @ObservationIgnored private var screenChanged = 0

    /// What its agent's screen says of its status, mode and model. An agent
    /// at rest shows the same screen for hours, and the same screen says the
    /// same: it is read again only when its bytes or the title differ from
    /// the last look's. Reading it was most of what a look cost, 1 ms an
    /// agent twice a second (`Benchmarks.look`).
    private func readScreen(_ raw: ghostty_surface_t, of agent: Agent) -> ScreenRead {
        let screen = screenBytes(raw)
        let title = state.title
        if let screenRead, screenRead.agent == agent, screenRead.screen == screen, screenRead.title == title { return screenRead }
        let recent = AgentScreen.recent(String(decoding: screen, as: UTF8.self))
        let read = ScreenRead(
            agent: agent, screen: screen, title: title,
            mode: ModeSpec.all[agent]?.read(recent) ?? .unknown,
            model: ModelSpec.all[agent]?.read(recent),
            status: AgentScreen.status(title: title, recent: recent)
        )
        screenRead = read
        screenChanged = looks
        return read
    }

    /// Which of a quiet agent's looks is its own (`FilesPace`).
    @ObservationIgnored private let quietTurn = Int.random(in: 0 ..< FilesPace.quietLooks)

    /// Whether its agent's files are to be read at this look (`FilesPace`).
    private var filesAreDue: Bool {
        let busy = screenRead?.status == .working || !subAgents.isEmpty || !readBackground.isEmpty
        return FilesPace.isDue(look: looks, changed: screenChanged, busy: busy, turn: quietTurn)
    }

    /// The status to show, from what the screen says and what was read of
    /// the agent's files, in the order the person needs to know it: a
    /// failure, a question, work under way (its own or a sub-agent's), a turn
    /// that ended unseen, work left running in the background, and only
    /// then nothing.
    private func settleStatus() {
        guard let screen = screenStatus else { return }
        let background = BackgroundTask.left(of: readBackground, screen: screen, subAgents: subAgents.count)
        if background != backgroundTasks { backgroundTasks = background }
        var next = screen
        if next == .idle, !subAgents.isEmpty { next = .working }
        if next == .idle {
            // A turn that ended unwatched stays "done" until it is looked at.
            if agentStatus == .working || agentStatus == .done, !lastSeen {
                next = .done
            } else if !background.isEmpty {
                next = .background
            }
        }
        if next != agentStatus { agentStatus = next }
    }

    /// Reads what its agent keeps on disk about itself, its sub-agents, the
    /// folder it works in and the mode it is in, off the main thread:
    /// listing and parsing files every second for every agent would hold up
    /// drawing. One read at a time; what comes back is kept only if the
    /// same agent is there.
    private func readFiles(of agent: Agent, pid: pid_t, environment: [String: String]) {
        guard reading == nil else { return }
        if readPID != pid {
            storedMode = .unknown
            storedModel = nil
        }
        readPID = pid
        // Held for the few milliseconds the reading takes, no longer.
        reading = Task.detached(priority: .utility) { [self] in
            let files = AgentFiles.read(agent: agent, pid: pid, environment: environment)
            await took(files, for: agent, pid: pid)
        }
    }

    /// Looks up whether the folder it works in is a git worktree, once per
    /// folder. What comes back is kept only if the folder is still the same.
    private func checkWorktree() {
        let folder = workingFolder
        guard folder != checkedFolder else { return }
        checkedFolder = folder
        Task.detached(priority: .utility) { [self] in
            let main = Worktree.mainFolder(of: folder)
            await took(worktreeOf: main, for: folder)
        }
    }

    private func took(worktreeOf main: String?, for folder: String) {
        guard checkedFolder == folder, worktreeOf != main else { return }
        worktreeOf = main
    }

    private func took(_ files: AgentFiles, for agent: Agent, pid: pid_t) {
        reading = nil
        guard readPID == pid, found?.pid == pid, self.agent == agent else { return }
        if files.subAgents != subAgents { subAgents = files.subAgents }
        readBackground = files.background
        settleStatus()
        if files.folder != agentFolder { agentFolder = files.folder }
        storedMode = files.mode
        if let read = files.model {
            // A conversation that has not answered yet says nothing of the
            // model, and one that has not switched ultracode nothing of that.
            var next = read.model != nil ? read : storedModel ?? read
            next.ultracode = read.ultracode ?? storedModel?.ultracode
            storedModel = next
        }
    }

    // MARK: Its agent's sub-agents

    @ObservationIgnored private var walk: Task<Void, Never>?

    /// Has its agent put a sub-agent on screen, or its main conversation
    /// again (nil), by pressing the keys a person would: each key is chosen
    /// from what the screen shows then. Nothing is pressed while the agent
    /// has a question up, where the same keys would answer it, or when the
    /// screen is not what the keys are meant for. The question is looked
    /// for before each key, on the screen as it is then: one can come up
    /// in the middle of a walk, which takes seconds.
    func show(_ subAgent: SubAgent?) {
        walk?.cancel()
        guard let agent, agentStatus != .waiting else { return }
        switch SubAgentSpec.all[agent]?.showing {
        case .panel: walkPanel(to: subAgent)
        case .cycle: cycleCodex(to: subAgent)
        case .picker: pickOpenCode(subAgent)
        case .unavailable, nil: return
        }
    }

    /// Codex: ⌥→ until its status line names the one wanted. A press that
    /// changes nothing means the prompt has text, where ⌥→ moves the cursor.
    private func cycleCodex(to subAgent: SubAgent?) {
        let target = subAgent?.handle ?? (subAgent == nil ? "main" : nil)
        guard let target else { return }
        walk = Task { [weak self] in
            var last: String?
            for _ in 0 ..< ((self?.subAgents.count ?? 0) + 2) {
                guard let self, !Task.isCancelled, let text = self.screenNow(), !self.asks(text),
                      let viewed = CodexThreads.viewed(screen: text),
                      viewed != target, viewed != last else { return }
                last = viewed
                _ = self.state.sendKey(.arrowRight, modifiers: .alt)
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// OpenCode: from the main session, ctrl+x ↓ opens its picker; ← or →
    /// to the Subagents tab, ctrl+a if it lists those done, ↓ to the row and
    /// enter. Back to the main session, escape closes the picker, which a
    /// sub-agent's session keeps open, as many times as it takes.
    private func pickOpenCode(_ subAgent: SubAgent?) {
        walk = Task { [weak self] in
            // Out of whichever sub-agent is on screen, to the main session.
            for _ in 0 ..< 4 {
                guard let self, !Task.isCancelled, let text = self.screenNow() else { return }
                guard OpenCodePicker(screen: text) != nil else { break }
                guard await self.press(.escape, wait: 500) else { return }
            }
            guard let self, let subAgent, !Task.isCancelled, let text = self.screenNow(),
                  OpenCodePicker(screen: text) == nil else { return }
            guard await self.press(.x, .ctrl, wait: 150), await self.press(.arrowDown, wait: 400) else { return }
            for _ in 0 ..< 6 {
                guard !Task.isCancelled, let text = self.screenNow(), let picker = OpenCodePicker(screen: text) else { return }
                switch picker.tab {
                case .other: guard await self.press(.arrowLeft) else { return }
                case .subAgents(active: false): guard await self.press(.a, .ctrl) else { return }
                case .subAgents(active: true):
                    guard let row = picker.index(of: subAgent, among: self.subAgents) else {
                        await self.press(.escape)
                        return
                    }
                    for _ in 0 ..< row { guard await self.press(.arrowDown, wait: 120) else { return } }
                    await self.press(.enter)
                    return
                }
            }
        }
    }

    private func screenNow() -> String? {
        rawSurface.map(screenText)
    }

    /// Whether its agent has a question up on `screen`, read as the timer
    /// reads it, but now: its own reading is up to a look old.
    private func asks(_ screen: String) -> Bool {
        AgentScreen.status(title: state.title, recent: AgentScreen.recent(screen)) == .waiting
    }

    /// Presses a key of a walk and waits for the screen to follow; false,
    /// and nothing pressed, when the agent has a question up by then, or
    /// the walk was called off.
    @discardableResult
    private func press(_ key: TerminalKey, _ modifiers: TerminalInputModifiers = [], wait: Int = 300) async -> Bool {
        guard !Task.isCancelled, let text = screenNow(), !asks(text) else { return false }
        _ = state.sendKey(key, modifiers: modifiers)
        try? await Task.sleep(for: .milliseconds(wait))
        return true
    }

    /// Claude Code: the list it draws under its prompt, walked with the
    /// arrows. A sub-agent's row is known for sure only once it is open, by
    /// the description over the prompt: a row that turns out to be another's
    /// is left for the next likeliest. Where the border says nothing, the row
    /// opened is taken as the one.
    private func walkPanel(to subAgent: SubAgent?) {
        walk = Task { [weak self] in
            var outside = 0
            var others: Set<Int> = []
            for _ in 0 ..< 64 {
                guard let self, !Task.isCancelled, let text = self.screenNow(), !self.asks(text),
                      let panel = SubAgentPanel(screen: text)
                else { return }
                var target = 0
                if let subAgent {
                    if let viewed = panel.viewed, viewed > 0, let label = panel.label,
                       let named = SubAgentPanel.label(label, names: subAgent.title) {
                        if named { return }
                        others.insert(viewed)
                    }
                    guard let next = panel.candidates(for: subAgent, among: self.subAgents)
                        .first(where: { !others.contains($0) }) else { return }
                    target = next
                }
                var key = TerminalKey.arrowDown
                switch panel.step(to: target) {
                case .arrived: return
                case let .press(next): key = next
                case .enter:
                    // Down did not reach the list: the prompt is using it.
                    outside += 1
                    if outside > 4 { return }
                }
                _ = self.state.sendKey(key)
                try? await Task.sleep(for: .milliseconds(key == .enter ? 350 : 120))
            }
        }
    }

    /// Reads the agent's mode off its screen, or failing that off its
    /// session's file, or off how it was started.
    private func refreshMode(of agent: Agent, pid: pid_t, shown: ModeReading, arguments: [String]) {
        let spec = ModeSpec.all[agent]
        var held = agentMode
        if launchedMode?.pid != pid {
            // Another process: what the last one showed says nothing of it.
            launchedMode = (pid, spec?.launched(arguments))
            held = nil
        }
        let next: AgentMode?
        switch (shown, storedMode) {
        case let (.mode(mode), _): next = mode
        case (.none, _): next = nil
        case let (.unknown, .mode(mode)): next = mode
        case (.unknown, .none): next = nil
        case (.unknown, .unknown): next = (spec?.alwaysShown == true ? held : nil) ?? launchedMode?.mode
        }
        if next != agentMode { agentMode = next }
    }

    /// Reads the agent's model off its screen, or failing that off its
    /// session's file, or off how it was started.
    private func refreshModel(of agent: Agent, pid: pid_t, shown: AgentModel?, arguments: [String]) {
        guard let spec = ModelSpec.all[agent] else {
            if agentModel != nil { agentModel = nil }
            return
        }
        if launchedModel?.pid != pid {
            launchedModel = (pid, spec.launched(arguments))
            shownModel = nil
        }
        if let shown { shownModel = shown }
        let next = (shownModel ?? storedModel ?? launchedModel?.model).flatMap { $0.isEmpty ? nil : $0 }
        if next != agentModel { agentModel = next }
    }

    /// `pid`: the program in front (`program(inFront:)`), so never the shell
    /// waiting for a command.
    private func foregroundProcess(_ pid: pid_t, _ raw: ghostty_surface_t) -> RunningProcess? {
        // A shell that marks its prompt has the last word: it is at it.
        guard ghostty_surface_needs_confirm_quit(raw) else { return nil }
        if let process, process.pid == pid { return process }
        guard ProcessFiles.family(of: pid) != nil else { return nil }
        let details = details(of: pid)
        let fallback = (details.arguments.first.map { ($0 as NSString).lastPathComponent }) ?? "process"
        let name = Agent.processName(pid)
        return RunningProcess(
            pid: pid,
            name: name.isEmpty ? fallback : name,
            command: ([fallback] + details.arguments.dropFirst()).joined(separator: " "),
            fullCommand: details.arguments.joined(separator: " "),
            started: ProcessFiles.started(pid)
        )
    }

    // MARK: Resuming its agent

    /// The agent it had when state was saved, until it is running again.
    @ObservationIgnored private var restored: AgentResume?
    /// Whether that agent's command still has to be typed.
    @ObservationIgnored private var resumePending = false
    @ObservationIgnored private var resumeTicks = 0

    /// Has the saved agent started again once the shell is ready.
    func restore(_ agent: AgentResume) {
        restored = agent
        resumePending = AgentResume.isEnabled
    }

    /// How to resume the agent running in it now. Just after a restore, when
    /// that agent has not come up yet, it is still the saved one.
    var resume: AgentResume? {
        // Up, but not in a session yet: the saved one is still it.
        if agentProcess != nil { return captured ?? (resumeTicks < 240 ? restored : nil) }
        // Past two minutes at a shell, the agent was closed or never started.
        return resumePending || resumeTicks < 240 ? restored : nil
    }

    /// Where the work in it is happening: its agent's folder when it has
    /// one, else the shell's. Read on the timer, not when it is drawn.
    var workingFolder: String { agentFolder ?? cwd }

    /// The agent in the foreground, and its process.
    var agentProcess: (agent: Agent, pid: pid_t)? {
        guard let raw = rawSurface else { return nil }
        let group = foregroundGroup(raw)
        guard program(inFront: group, raw) != nil else { return nil }
        return agentInFront(group)
    }

    /// What was read off that process at the last save. Every terminal's is
    /// read together, so that no session is taken for two of them.
    @ObservationIgnored var captured: AgentResume?

    /// Types the saved agent's resume command, once the shell has drawn its
    /// prompt. Called every half second.
    private func typeResume(_ raw: ghostty_surface_t, _ group: pid_t) {
        guard restored != nil else { return }
        resumeTicks += 1
        guard resumePending, let agent = restored else { return }
        let atPrompt = !ghostty_surface_needs_confirm_quit(raw)
        let drawn = !screenText(raw).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A shell that marks no prompt never says it is at one: after eight
        // seconds, what it has drawn is taken for one, if the shell is in
        // front with nothing running. Not sooner, since a shell still reading
        // its startup files is in front too, and may be asking something.
        guard drawn && (atPrompt || resumeTicks > 16 && !isBusy(raw, group)) else { return }
        resumePending = false
        guard let line = agent.commandLine(from: cwd) else { return }
        // A space first keeps the line out of the shell's history, where the
        // shell allows. It is typed, not pasted: fish drops the spaces a
        // paste starts with.
        _ = state.sendKey(.space)
        state.paste(text: line)
        // With credentials missing it stays at the prompt for the person to run.
        if agent.secrets?.isEmpty ?? true { _ = state.sendKey(.enter) }
    }

    /// The folder its shell is in, from the kernel, for a shell that does not
    /// report its `cd`s itself (OSC 7). Read on the timer.
    private(set) var shellFolder: String?

    private func refreshShellFolder(_ group: pid_t) {
        guard reportedFolder == nil, let shell = findShell(group), let folder = ProcessFiles.folder(of: shell.pid),
              folder != shellFolder else { return }
        shellFolder = folder
    }

    /// Where the shell is now (it reports each `cd`, or the kernel says),
    /// else where it started.
    var cwd: String {
        reportedFolder ?? shellFolder ?? state.configuration.workingDirectory ?? NSHomeDirectory()
    }
}

/// How often the job in a terminal's foreground is listed to look for an
/// agent in it, once none was found there. Listing a job's processes has
/// the kernel go through every process there is, and a program that is no
/// agent had it done at every look, for as long as it ran.
///
/// At every look for its first ten seconds: an agent started by another
/// program (`npx`, a wrapper script) joins the job a moment after it. Then
/// every five: one started later in the same job, from inside an editor or
/// a multiplexer say, is known that much later.
enum JobPace {
    static let eagerLooks = 20
    static let between = 10

    /// Whether the job is listed at `look`. `first`: the look it was first
    /// listed at with no agent in it. `listed`: the last.
    static func isDue(look: Int, first: Int, listed: Int) -> Bool {
        look - first < eagerLooks || look - listed >= between
    }
}

/// How fast a terminal follows its view's size while that is dragged
/// (`TerminalView.setResizeThrottle`). Each new size is a signal to the
/// program in it. A shell and an agent that adds to its transcript are
/// sized at every step: held back, they jump. An agent that draws its whole
/// screen again at each size gets more of them in a drag than it can draw,
/// so its sizes come no closer than `repainting` milliseconds apart, the
/// first at once and the last always. The figure is the terminal package's
/// own for such agents.
enum ResizePace {
    static let repainting: Double = 96

    /// The agents that draw their whole screen again when its size changes.
    private static let repaints: Set<Agent> = [.claudeCode, .openCode, .geminiCLI, .qwenCode, .crush]

    /// The least time between two sizes for a terminal running `agent`, in
    /// milliseconds: 0 for none.
    static func throttle(for agent: Agent?) -> Double {
        agent.map(repaints.contains) == true ? repainting : 0
    }
}

/// How often a running agent's files are read (`AgentFiles.read`): its
/// sub-agents and background tasks, its folder, its mode and model.
///
/// Every other look, a second apart, while anything is going on. An agent
/// not at work whose screen and title have not changed for ten seconds,
/// with no sub-agent and no command of its own left running, has nothing
/// going on that its files could tell of: what it does next shows on its
/// screen first, and from then on it is read every second again. Meanwhile
/// its files are read every ten seconds only, in case something does not
/// show. With 45 agents open and one at work, reading them all every
/// second was nearly a quarter of what the app used.
enum FilesPace {
    /// Looks between two reads of a quiet agent's files, and how many its
    /// screen has to stay the same for it to count as quiet: ten seconds.
    static let quietLooks = 20

    /// Whether they are read at `look`. `changed`: the look its screen or
    /// title last changed at. `busy`: it is at work, or has a sub-agent or a
    /// command of its own running. `turn`: which of the quiet looks is this
    /// agent's, so that the quiet agents are not all read on the same one.
    static func isDue(look: Int, changed: Int, busy: Bool, turn: Int) -> Bool {
        let quiet = !busy && look - changed >= quietLooks
        return quiet ? look % quietLooks == turn : look % 2 == 0
    }
}

/// How often a terminal's title is shown again when it keeps changing, and
/// when (`TerminalSession.retitle`). Titles held back are shown a few at a
/// time, in turns at least `spacing` apart: shown each on its own schedule
/// they came due together, and the rows of all the agents were laid out in
/// one turn of the run loop, long enough to hold up a terminal's frame;
/// shown one a turn, each turn's own cost added up. While no window can be
/// seen, none is shown; they wait for one to be.
@MainActor
enum TitlePace {
    /// At most four times a second for each terminal: an agent's spinner
    /// turns more slowly in the sidebar and the tabs than in its own screen,
    /// and its words change within a quarter of a second.
    static let interval: TimeInterval = 0.25
    /// Turns this far apart, three frames, with at most `perTurn` titles in
    /// each: 60 a second, enough for fifteen agents at four a second; with
    /// more, each is shown less often.
    static let spacing: TimeInterval = 0.05
    static let perTurn = 3

    /// Whether any of the app's windows can be seen: not hidden, minimized,
    /// or wholly covered by other windows.
    static var onScreen: Bool {
        // No app at all (the tests): nothing to wait for.
        guard let app = NSApp as NSApplication? else { return true }
        return !app.isHidden && app.windows.contains { $0 is MainWindow && $0.occlusionState.contains(.visible) }
    }

    private struct Held { weak var terminal: TerminalSession? }
    /// The terminals whose titles wait, in the order they came.
    private static var queued: [Held] = []
    private static var timer: Timer?
    private static var lastShown = Date.distantPast
    private static var watching: [NSObjectProtocol] = []

    /// Whether a title may be shown right away: none waits, none was shown
    /// in the last `spacing`, and a window can be seen. Counts as the turn.
    static func takeTurnNow() -> Bool {
        let now = Date()
        guard queued.isEmpty, timer == nil, now >= lastShown.addingTimeInterval(spacing), onScreen else { return false }
        lastShown = now
        return true
    }

    static func queue(_ terminal: TerminalSession) {
        queued.append(Held(terminal: terminal))
        schedule()
    }

    /// The next turn: when the first title is ready, and not before
    /// `spacing` after the last one; while nothing can be seen, when
    /// something can.
    private static func schedule() {
        guard timer == nil, watching.isEmpty else { return }
        queued.removeAll { $0.terminal == nil }
        guard let ready = queued.compactMap({ $0.terminal?.titleReadyAt }).min() else { return }
        guard onScreen else { return waitForScreen() }
        let at = max(ready, lastShown.addingTimeInterval(spacing), Date())
        let next = Timer(fire: at, interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                timer = nil
                showNext()
            }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private static func showNext() {
        guard onScreen else { return waitForScreen() }
        let now = Date()
        for _ in 0 ..< perTurn {
            guard let index = queued.firstIndex(where: { ($0.terminal?.titleReadyAt ?? now) <= now }) else { break }
            let terminal = queued.remove(at: index).terminal
            terminal?.showHeldTitle()
            lastShown = now
        }
        schedule()
    }

    private static func waitForScreen() {
        guard watching.isEmpty else { return }
        let center = NotificationCenter.default
        let check: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated {
                guard onScreen else { return }
                watching.forEach(NotificationCenter.default.removeObserver)
                watching = []
                schedule()
            }
        }
        watching = [
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main, using: check),
            center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main, using: check),
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: check),
        ]
    }
}

/// A program running in a terminal's foreground.
struct RunningProcess: Equatable {
    let pid: pid_t
    let name: String
    /// Its command line, the executable by name alone so it fits a row.
    let command: String
    /// The command line as it was run, path and all.
    let fullCommand: String
    let started: Date?
}

/// What the right panel lists.
enum PanelTab: String, CaseIterable {
    case agents, processes, outputs, git

    var title: String {
        switch self {
        case .agents: "Agents"
        case .processes: "Processes"
        case .outputs: "Outputs"
        case .git: "Git"
        }
    }

    var symbol: String {
        switch self {
        case .agents: "sparkles"
        case .processes: "gearshape"
        case .outputs: "tray.full"
        case .git: "arrow.triangle.branch"
        }
    }
}

/// How a split divides its space.
enum SplitAxis: String, Codable {
    /// Side by side: the new terminal goes to the right.
    case horizontal
    /// Stacked: the new terminal goes below.
    case vertical
}

/// Where a tab's dividers are: for each axis, the share of the room that goes
/// to the terminals left of, or above, its divider. A tab has one divider per
/// axis: when both columns are stacked, the lines across them move together,
/// so its terminals stay in level rows (and the same for rows split across).
struct SplitShares: Codable, Equatable {
    var horizontal: CGFloat = 0.5
    var vertical: CGFloat = 0.5

    subscript(axis: SplitAxis) -> CGFloat {
        get { axis == .horizontal ? horizontal : vertical }
        set { if axis == .horizontal { horizontal = newValue } else { vertical = newValue } }
    }
}

/// What a place in a tab holds: a terminal, or a file in the viewer.
enum Pane: Identifiable {
    case terminal(TerminalSession)
    case viewer(FileViewer)

    var id: UUID {
        switch self {
        case let .terminal(terminal): terminal.id
        case let .viewer(viewer): viewer.id
        }
    }

    var terminal: TerminalSession? {
        if case let .terminal(terminal) = self { terminal } else { nil }
    }

    var viewer: FileViewer? {
        if case let .viewer(viewer) = self { viewer } else { nil }
    }
}

/// A tab's layout: one terminal or one file in the viewer, or two layouts
/// sharing the space.
indirect enum PaneNode {
    case leaf(TerminalSession)
    case split(SplitAxis, PaneNode, PaneNode)
    case viewer(FileViewer)

    /// Its terminals, left to right and top to bottom.
    var terminals: [TerminalSession] { panes.compactMap(\.terminal) }

    /// Its terminals and files, left to right and top to bottom.
    var panes: [Pane] {
        switch self {
        case let .leaf(terminal): [.terminal(terminal)]
        case let .split(_, first, second): first.panes + second.panes
        case let .viewer(viewer): [.viewer(viewer)]
        }
    }

    /// The axes of the splits around a terminal or a file, outermost first; nil if it is not here.
    func axes(around id: Pane.ID) -> [SplitAxis]? {
        switch self {
        case let .leaf(terminal):
            return terminal.id == id ? [] : nil
        case let .split(axis, first, second):
            return (first.axes(around: id) ?? second.axes(around: id)).map { [axis] + $0 }
        case let .viewer(viewer):
            return viewer.id == id ? [] : nil
        }
    }

    /// This layout with `id`'s terminal or file sharing its place with `new`.
    func splitting(_ id: Pane.ID, _ axis: SplitAxis, adding new: TerminalSession) -> PaneNode {
        switch self {
        case let .leaf(terminal):
            terminal.id == id ? .split(axis, self, .leaf(new)) : self
        case let .split(own, first, second):
            .split(own, first.splitting(id, axis, adding: new), second.splitting(id, axis, adding: new))
        case let .viewer(viewer):
            viewer.id == id ? .split(axis, self, .leaf(new)) : self
        }
    }

    /// This layout without `id`'s terminal or file, its neighbor taking the room; nil if nothing is left.
    func removing(_ id: TerminalSession.ID) -> PaneNode? {
        switch self {
        case let .leaf(terminal):
            return terminal.id == id ? nil : self
        case let .split(axis, first, second):
            guard let first = first.removing(id) else { return second }
            guard let second = second.removing(id) else { return first }
            return .split(axis, first, second)
        case let .viewer(viewer):
            return viewer.id == id ? nil : self
        }
    }

    /// Whether a split here divides its place along `axis`.
    func splits(_ axis: SplitAxis) -> Bool {
        switch self {
        case .leaf, .viewer: false
        case let .split(own, first, second): own == axis || first.splits(axis) || second.splits(axis)
        }
    }

    /// Where each terminal and file goes in `rect`, with `gap` between neighbors.
    func frames(in rect: CGRect, gap: CGFloat, shares: SplitShares) -> [PaneFrame] {
        switch self {
        case let .leaf(terminal):
            return [PaneFrame(pane: .terminal(terminal), rect: rect)]
        case let .split(axis, first, second):
            let (a, _, b) = Self.divide(rect, axis, gap: gap, share: shares[axis])
            return first.frames(in: a, gap: gap, shares: shares) + second.frames(in: b, gap: gap, shares: shares)
        case let .viewer(viewer):
            return [PaneFrame(pane: .viewer(viewer), rect: rect)]
        }
    }

    /// The gaps between neighbors in `rect`, each where its divider is dragged.
    func dividers(in rect: CGRect, gap: CGFloat, shares: SplitShares) -> [PaneDivider] {
        switch self {
        case .leaf, .viewer:
            return []
        case let .split(axis, first, second):
            let (a, line, b) = Self.divide(rect, axis, gap: gap, share: shares[axis])
            return [PaneDivider(axis: axis, rect: line, span: rect)]
                + first.dividers(in: a, gap: gap, shares: shares) + second.dividers(in: b, gap: gap, shares: shares)
        }
    }

    /// `rect` cut along `axis`: `share` of the room to the first side, then
    /// the gap, then the rest to the second.
    private static func divide(_ rect: CGRect, _ axis: SplitAxis, gap: CGFloat, share: CGFloat) -> (CGRect, CGRect, CGRect) {
        let share = min(max(share, 0), 1)
        var a = rect, line = rect, b = rect
        if axis == .horizontal {
            a.size.width = ((rect.width - gap) * share).rounded()
            line.origin.x = a.maxX
            line.size.width = gap
            b.origin.x = line.maxX
            b.size.width = rect.maxX - b.minX
        } else {
            a.size.height = ((rect.height - gap) * share).rounded()
            line.origin.y = a.maxY
            line.size.height = gap
            b.origin.y = line.maxY
            b.size.height = rect.maxY - b.minY
        }
        return (a, line, b)
    }
}

struct PaneFrame: Identifiable {
    let pane: Pane
    let rect: CGRect
    var id: Pane.ID { pane.id }
}

/// The gap between the two sides of a split.
struct PaneDivider {
    let axis: SplitAxis
    let rect: CGRect
    /// The place the split divides.
    let span: CGRect

    /// The room the split shares out: its place less the gap, along its axis.
    var room: CGFloat { axis == .horizontal ? span.width - rect.width : span.height - rect.height }
    /// How much of the room the first side has.
    var first: CGFloat { axis == .horizontal ? rect.minX - span.minX : rect.minY - span.minY }
}

/// A tab: one terminal or file in the viewer, or up to four of them split
/// two across and two down.
@MainActor
@Observable
final class Tab: Identifiable {
    let id = UUID()
    fileprivate(set) var root: PaneNode
    /// The terminal or file that has the keyboard while this tab shows.
    fileprivate(set) var focusedID: Pane.ID
    /// Where its dividers are, moved by dragging them.
    var shares: SplitShares

    init(root: PaneNode, focused: Pane.ID? = nil, shares: SplitShares = SplitShares()) {
        self.root = root
        focusedID = focused ?? root.terminals.first?.id ?? root.panes.first?.id ?? UUID()
        self.shares = shares
    }

    var terminals: [TerminalSession] { root.terminals }
    var panes: [Pane] { root.panes }
    /// The files it shows in the viewer.
    var viewers: [FileViewer] { panes.compactMap(\.viewer) }
    /// The one with the keyboard: a terminal, or a file.
    var focusedPane: Pane? { panes.first { $0.id == focusedID } }
    var focused: TerminalSession? { focusedPane?.terminal }
    var focusedViewer: FileViewer? { focusedPane?.viewer }

    /// A place splits once each way, so no more than two across or two down.
    func canSplit(_ axis: SplitAxis) -> Bool {
        !(root.axes(around: focusedID) ?? [axis]).contains(axis)
    }
}

/// A named group of terminals, in tabs. It is not tied to a folder: each
/// terminal is wherever its shell is.
@MainActor
@Observable
final class Space: Identifiable {
    let id = UUID()
    var name: String
    /// Its picture in the sidebar, picked at random when it is made.
    /// A space still named after its emoji follows it to the new one.
    var emoji: String {
        didSet { if name == Emoji.title(oldValue) { name = Emoji.title(emoji) } }
    }
    private(set) var tabs: [Tab] = []
    private(set) var activeTabID: Tab.ID?
    /// Called when its last tab closes: the window closes it then. A tab
    /// can hold files alone, so a space can outlive its last terminal.
    @ObservationIgnored var onEmpty: (() -> Void)?
    /// Its window's libghostty app: what its new terminals are made in, and
    /// take their colors from. The window it moves to sets its own.
    @ObservationIgnored fileprivate var controller: TerminalController

    init(name: String, emoji: String, controller: TerminalController) {
        self.name = name
        self.emoji = emoji
        self.controller = controller
    }

    /// A saved space: its tabs and splits, with a new shell per terminal
    /// in the folder the old one was in.
    convenience init(restoring saved: SpaceSnapshot, controller: TerminalController) {
        self.init(name: saved.name, emoji: saved.emoji ?? Emoji.random(), controller: controller)
        var origins: [(viewer: FileViewer, terminal: Int)] = []
        for tab in saved.savedTabs {
            let root = node(restoring: tab.layout, origins: &origins)
            tabs.append(Tab(root: root, focused: root.panes[safe: tab.focused ?? 0]?.id, shares: tab.shares ?? SplitShares()))
        }
        // Each viewer's terminal, now that every terminal is back.
        for (viewer, terminal) in origins { viewer.origin = terminals[safe: terminal]?.id }
        if tabs.isEmpty { newTab() }
        selectTab((tabs[safe: saved.activeTab ?? saved.activeTerminal ?? -1] ?? tabs[0]).id)
    }

    private func node(restoring saved: PaneSnapshot, origins: inout [(viewer: FileViewer, terminal: Int)]) -> PaneNode {
        if let axis = saved.axis, let panes = saved.panes, panes.count == 2 {
            let first = node(restoring: panes[0], origins: &origins)
            return .split(axis, first, node(restoring: panes[1], origins: &origins))
        }
        if let file = saved.file {
            let viewer = FileViewer(path: file, folder: saved.cwd)
            if let origin = saved.origin { origins.append((viewer, origin)) }
            return .viewer(viewer)
        }
        let terminal = makeTerminal(in: saved.cwd.flatMap { isDirectory($0) ? $0 : nil })
        if let agent = saved.agent, agent.isSound, agent.isSaved, isDirectory(agent.folder) { terminal.restore(agent) }
        return .leaf(terminal)
    }

    var activeTab: Tab? { tabs.first { $0.id == activeTabID } }
    var activeTerminal: TerminalSession? { activeTab?.focused }
    var activeTerminalID: TerminalSession.ID? { activeTerminal?.id }
    /// The file with the keyboard, when a viewer has it.
    var activeViewer: FileViewer? { activeTab?.focusedViewer }
    /// The terminal the right panel is about: the one with the keyboard, or
    /// when a viewer has it, the one its file was opened from.
    var panelTerminal: TerminalSession? {
        activeTerminal ?? activeViewer.flatMap { viewer in terminals.first { $0.id == viewer.origin } }
    }
    /// Every terminal, tab by tab.
    var terminals: [TerminalSession] { tabs.flatMap(\.terminals) }

    /// A new shell in `folder`, else where the active terminal is (or the
    /// one the viewer with the keyboard was opened from), else home.
    private func makeTerminal(in folder: String? = nil) -> TerminalSession {
        let from = activeTerminal?.cwd ?? activeViewer?.folder.flatMap { isDirectory($0) ? $0 : nil }
        let terminal = TerminalSession(folder: folder ?? from ?? NSHomeDirectory(), controller: controller)
        tie(terminal)
        return terminal
    }

    /// Makes a terminal this space's: it is the one that hears of its shell
    /// exiting and of it taking the keyboard.
    private func tie(_ terminal: TerminalSession) {
        // The shell exiting (ctrl-d, `exit`) closes its terminal.
        terminal.state.onClose = { [weak self, weak terminal] _ in
            guard let self, let terminal else { return }
            self.close(terminal.id)
        }
        // A click on a terminal gives it the keyboard: its tab follows.
        terminal.focusObserver = terminal.state.$isFocused.sink { [weak self, weak terminal] focused in
            guard focused, let self, let terminal else { return }
            self.focus(terminal.id)
        }
        // So does a click on its find bar's field.
        terminal.find.keyboard.onFocus = { [weak self, weak terminal] in
            guard let self, let terminal else { return }
            self.focus(terminal.id)
        }
        terminal.onOpenFile = { [weak self] path in self?.openFile(path) }
    }

    /// Shows a file open in another space or window, and gives it the
    /// keyboard; nil when it is open nowhere. Set by the window.
    @ObservationIgnored var showOpenFile: ((String) -> FileViewer?)?

    /// The viewer of one of its tabs that shows the file at `path`, by
    /// where it really is: `/tmp/a.md` is `/private/tmp/a.md`.
    func viewer(showing path: String) -> FileViewer? {
        let wanted = (path as NSString).resolvingSymlinksInPath
        return tabs.flatMap(\.viewers).first { $0.path == path || ($0.path as NSString).resolvingSymlinksInPath == wanted }
    }

    /// Notes that a terminal or a file took the keyboard, by a click on it:
    /// its tab follows.
    func focus(_ id: Pane.ID) {
        let tab = tabs.first { $0.panes.contains { $0.id == id } }
        if let tab, tab.focusedID != id { tab.focusedID = id }
    }

    /// Shows a file in the viewer, with the keyboard: where it is open
    /// already, else on the right of the tab in front, the whole height of
    /// it, when that tab is not split across yet, else in a new tab after it.
    @discardableResult
    func openFile(_ path: String) -> FileViewer {
        let path = (path as NSString).standardizingPath
        if let viewer = viewer(showing: path) {
            select(viewer.id)
            return viewer
        }
        // Open in another space, or another window: shown there.
        if let viewer = showOpenFile?(path) { return viewer }
        let viewer = FileViewer(path: path, folder: activeTerminal?.cwd ?? activeViewer?.folder, origin: panelTerminal?.id)
        place(.viewer(viewer))
        select(viewer.id)
        return viewer
    }

    /// Opens a terminal where `path` is, with the keyboard, in the place a
    /// file opens in (`openFile`): in the folder itself, in a file's folder,
    /// or for what is gone in the nearest folder still there
    /// (`nearestFolder`). Nil, and nothing opened, for a path that names no
    /// place.
    @discardableResult
    func openTerminal(in path: String) -> TerminalSession? {
        guard let folder = nearestFolder(to: path) else { return nil }
        let terminal = makeTerminal(in: folder)
        place(.leaf(terminal))
        select(terminal.id)
        return terminal
    }

    /// Puts a file, or a terminal opened in a folder, on the right of the
    /// tab in front, the whole height of it, when that tab is not split
    /// across yet, else in a new tab after it.
    private func place(_ node: PaneNode) {
        if let tab = activeTab, !tab.root.splits(.horizontal) {
            tab.shares[.horizontal] = 0.5
            tab.root = .split(.horizontal, tab.root, node)
        } else {
            let index = tabs.firstIndex { $0.id == activeTabID }.map { $0 + 1 } ?? tabs.count
            tabs.insert(Tab(root: node), at: index)
        }
    }

    /// Takes in a terminal from another space of the window, as a new tab
    /// that is the one this space shows next. Its shell and screen are as
    /// they were. The keyboard is not moved: this space may not be showing.
    fileprivate func adopt(_ terminal: TerminalSession) {
        tie(terminal)
        let tab = Tab(root: .leaf(terminal))
        tabs.append(tab)
        activeTabID = tab.id
    }

    /// Moves a tab to where another one is; that one and those between shift over.
    func moveTab(_ id: Tab.ID, onto target: Tab.ID) {
        guard let from = tabs.firstIndex(where: { $0.id == id }),
              let to = tabs.firstIndex(where: { $0.id == target }), from != to
        else { return }
        tabs.insert(tabs.remove(at: from), at: to)
    }

    func newTab() {
        let tab = Tab(root: .leaf(makeTerminal()))
        tabs.append(tab)
        selectTab(tab.id)
    }

    /// Splits the place of the terminal or file with the keyboard, for a new
    /// terminal; false when it is already split that way.
    @discardableResult
    func split(_ axis: SplitAxis) -> Bool {
        guard let tab = activeTab, tab.canSplit(axis) else { return false }
        // The tab's first divider that way starts in the middle; a second
        // lines up with the one already there.
        if !tab.root.splits(axis) { tab.shares[axis] = 0.5 }
        let terminal = makeTerminal()
        tab.root = tab.root.splitting(tab.focusedID, axis, adding: terminal)
        select(terminal.id)
        return true
    }

    func selectTab(_ id: Tab.ID) {
        activeTabID = id
        activeTerminal?.state.requestFocus()
    }

    /// Shows the tab of a terminal or a file and gives it the keyboard (a
    /// file's page takes it as it is shown, `ReaderText`).
    func select(_ id: Pane.ID) {
        guard let tab = tabs.first(where: { $0.panes.contains { $0.id == id } }) else { return }
        tab.focusedID = id
        selectTab(tab.id)
    }

    // Closing by hand asks first when a program would be ended; a shell
    // that exits on its own closes without asking.

    func askToClose(_ id: Pane.ID) {
        confirmClosing(terminals.filter { $0.id == id }, what: "terminal") { self.close(id) }
    }

    func askToCloseTab(_ id: Tab.ID) {
        confirmClosing(tabs.first { $0.id == id }?.terminals ?? [], what: "tab") { self.closeTab(id) }
    }

    /// Closes a terminal or a file; its split neighbor takes the room, or its tab closes.
    func close(_ id: Pane.ID) {
        guard let tab = tabs.first(where: { $0.panes.contains { $0.id == id } }) else { return }
        let index = tab.panes.firstIndex { $0.id == id } ?? 0
        guard let rest = tab.root.removing(id) else { return closeTab(tab.id) }
        tab.root = rest
        if tab.focusedID == id {
            tab.focusedID = (tab.panes[safe: index] ?? tab.panes[tab.panes.count - 1]).id
        }
        if tab.id == activeTabID { activeTerminal?.state.requestFocus() }
    }

    func closeTab(_ id: Tab.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty { return onEmpty?() ?? () }
        if activeTabID == id { selectTab((tabs[safe: index] ?? tabs[tabs.count - 1]).id) }
    }

    func selectNeighborTab(_ offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == activeTabID }), tabs.count > 1 else { return }
        selectTab(tabs[(index + offset + tabs.count) % tabs.count].id)
    }

    /// Moves the keyboard to the next or previous terminal or file of the tab.
    func focusNeighborPane(_ offset: Int) {
        guard let tab = activeTab, let index = tab.panes.firstIndex(where: { $0.id == tab.focusedID }), tab.panes.count > 1 else { return }
        select(tab.panes[(index + offset + tab.panes.count) % tab.panes.count].id)
    }
}

/// Which way the tab bar has tabs out of view.
struct TabOverflow: Equatable {
    var leading = false
    var trailing = false
}

/// A tab for the tab bar to scroll to, and the point along both the tab and
/// the bar's strip at which the two are lined up, from 0 at their starts to
/// 1 at their ends (the anchor of `ScrollViewProxy.scrollTo`). With none,
/// the strip scrolls no further than brings the tab into view.
struct TabScroll: Equatable {
    let tab: Tab.ID
    let anchor: CGFloat?
}

/// One window: its spaces and which of them it shows.
@MainActor
@Observable
final class WindowState: Identifiable {
    let id = UUID()
    private(set) var spaces: [Space] = []
    var activeSpaceID: Space.ID?
    /// The name given to the window by hand, shown in the brand row, the
    /// Window menu and Mission Control. Nil until then: the app's name.
    var title: String?
    /// Whether the brand row is showing the field to rename it. Not saved.
    var renamingTitle = false
    /// Where the brand row draws the title, from the window's top left. The
    /// window reads it to tell a double click on the title from one on the
    /// bar around it.
    @ObservationIgnored var titleFrame: CGRect = .zero
    /// Where the tab bar draws each tab of the space showing, and the strip
    /// they scroll in, from the window's top left. The window reads them to
    /// tell a press on a tab, which may go on to move it, from one on the bar.
    @ObservationIgnored var tabFrames: [Tab.ID: CGRect] = [:]
    @ObservationIgnored var tabStrip: CGRect = .zero
    /// Told when the pointer goes over a tab and when it leaves: the window
    /// must not be draggable from there, or a press on a tab moves the window.
    @ObservationIgnored var onTabHover: ((Bool) -> Void)?
    /// Told of a double click on a part of the top bars that does nothing
    /// else, or on the room under the sidebar's list: the window answers it
    /// as a title bar does.
    @ObservationIgnored var onBarDoubleClick: (() -> Void)?
    /// The tab being dragged to a new place in the bar.
    var draggingTab: Tab.ID?
    /// The arrows the tab bar shows over the ends of its strip, while tabs
    /// are out of view that way. A press on one is the arrow's, not that of
    /// the tab under it.
    @ObservationIgnored var tabArrows = TabOverflow()

    /// The tab of the space showing that is drawn at a point, if it is in
    /// view and no arrow is over it there.
    func tab(at point: CGPoint) -> Tab.ID? {
        let leading = tabArrows.leading ? Theme.tabArrowWidth : 0
        let trailing = tabArrows.trailing ? Theme.tabArrowWidth : 0
        guard tabStrip.contains(point), point.x >= tabStrip.minX + leading, point.x < tabStrip.maxX - trailing else { return nil }
        return activeSpace?.tabs.first { tabFrames[$0.id]?.contains(point) == true }?.id
    }

    /// The tab an arrow of the tab bar brings into view, and where; nil when
    /// no tab is out of view that way. Forward, the first one cut off at
    /// the end of the strip, which goes to its start; back, the last one cut
    /// off at its start, which goes to its end. A tab already there is
    /// passed over, so a tab wider than the strip does not hold the arrow
    /// in place.
    func tabScroll(forward: Bool) -> TabScroll? {
        guard let space = activeSpace else { return nil }
        let start = tabStrip.minX + Theme.tabArrowInset
        let end = tabStrip.maxX - Theme.tabArrowInset
        let drawn = space.tabs.compactMap { tab in tabFrames[tab.id].map { (id: tab.id, frame: $0) } }
        let found: (id: Tab.ID, frame: CGRect)?
        if forward {
            guard let last = drawn.last, last.frame.maxX > tabStrip.maxX + 1 else { return nil }
            found = drawn.first { $0.frame.maxX > end + 1 && $0.frame.minX > start + 1 }
        } else {
            guard let first = drawn.first, first.frame.minX < tabStrip.minX - 1 else { return nil }
            found = drawn.last { $0.frame.minX < start - 1 && $0.frame.maxX < end - 1 }
        }
        return found.map { TabScroll(tab: $0.id, anchor: tabAnchor($0.frame, atStart: forward)) }
    }

    /// Whether a tab drawn at `frame` is all inside the strip, under an arrow or not.
    func tabIsInStrip(_ frame: CGRect) -> Bool {
        frame.minX >= tabStrip.minX - 1 && frame.maxX <= tabStrip.maxX + 1
    }

    /// Where the strip scrolls to show a tab whole, clear of the arrows
    /// that are there: to its start when the tab is cut off there, else to
    /// its end; nil when it shows whole already. A tab not drawn yet is only
    /// scrolled into view.
    func tabScroll(showing id: Tab.ID) -> TabScroll? {
        guard let frame = tabFrames[id] else { return TabScroll(tab: id, anchor: nil) }
        let start = tabStrip.minX + (tabArrows.leading ? Theme.tabArrowInset : 0)
        let end = tabStrip.maxX - (tabArrows.trailing ? Theme.tabArrowInset : 0)
        if frame.minX < start - 1 { return TabScroll(tab: id, anchor: tabAnchor(frame, atStart: true)) }
        if frame.maxX > end + 1 { return TabScroll(tab: id, anchor: tabAnchor(frame, atStart: false)) }
        return nil
    }

    /// How far along both a tab and the strip the two line up for the tab to
    /// stop short of the strip's start, or its end, by what an arrow covers
    /// (`Theme.tabArrowInset`): 0 would line up their starts and 1 their
    /// ends. A tab with no room to spare in the strip goes to the very end.
    private func tabAnchor(_ frame: CGRect, atStart: Bool) -> CGFloat {
        let spare = tabStrip.width - frame.width
        guard spare > Theme.tabArrowInset else { return atStart ? 0 : 1 }
        return atStart ? Theme.tabArrowInset / spare : 1 - Theme.tabArrowInset / spare
    }

    /// Follows a tab being dragged to `x`: it takes the place of a neighbor
    /// once the pointer is past that neighbor's middle, so tabs of different
    /// widths do not swap back and forth under it.
    func dragTab(_ id: Tab.ID, to x: CGFloat) {
        guard let space = activeSpace, let own = tabFrames[id],
              let index = space.tabs.firstIndex(where: { $0.id == id })
        else { return }
        let middle = { (tab: Tab) in self.tabFrames[tab.id]?.midX }
        // The farthest neighbor the pointer has passed the middle of, either way.
        let after = space.tabs[(index + 1)...].last { middle($0).map { x > $0 } ?? false }
        let before = space.tabs[..<index].first { middle($0).map { x < $0 } ?? false }
        guard let target = after ?? before, let frame = tabFrames[target.id],
              let to = space.tabs.firstIndex(where: { $0.id == target.id })
        else { return }
        // Until the bar is laid out again the frames are the old ones: move
        // them as the tabs will move, so the next event does not undo this.
        let step = (own.width + 3) * (to > index ? -1 : 1)
        for passed in space.tabs[min(index, to) ... max(index, to)] where passed.id != id {
            tabFrames[passed.id] = tabFrames[passed.id]?.offsetBy(dx: step, dy: 0)
        }
        tabFrames[id] = own.offsetBy(dx: to > index ? frame.maxX - own.maxX : frame.minX - own.minX, dy: 0)
        space.moveTab(id, onto: target.id)
    }
    /// Set by dragging the sidebar's edge. Shown no wider than the window
    /// allows (`sidebarShownWidth`), so it comes back when the window grows.
    var sidebarWidth = Theme.sidebarWidth
    /// The sidebar can be hidden; it shows unless it was.
    var sidebarShown = true
    /// How much of the window's left the sidebar takes now.
    var sidebarEdge: CGFloat { sidebarShown ? sidebarShownWidth : 0 }
    /// The right panel: hidden until asked for, and as wide as it was dragged.
    var panelShown = false
    var panelWidth = Theme.panelWidth
    /// The window's width as last laid out, which the sides take a share of;
    /// 0 before it is.
    var windowWidth: CGFloat = 0
    /// The widest a side can be: its share of the window, and never less
    /// than its least width.
    func sideLimit(least: CGFloat) -> CGFloat {
        windowWidth > 0 ? max(least, windowWidth * Theme.sideMaxShare) : .infinity
    }
    var sidebarShownWidth: CGFloat { min(sidebarWidth, sideLimit(least: Theme.sidebarMinWidth)) }
    var panelShownWidth: CGFloat { min(panelWidth, sideLimit(least: Theme.panelMinWidth)) }
    var panelTab = PanelTab.agents
    /// The repository the Git tab shows, by its root, when one other than
    /// the terminal's was picked there or from the Outputs tab, and the
    /// terminal it was picked for: any other starts at its own. Not saved.
    var gitRepository: (terminal: UUID, root: String)?
    /// Whether Command is being held in this window: the spaces then show
    /// the number that goes with it. Not saved.
    var shortcutHints = false
    /// Whether the window can be watched (`Sight`): what looks again every
    /// few seconds for a reader waits while it cannot. Set by the app.
    @ObservationIgnored let sight = Sight()
    /// The window's theme, for its chrome and its terminals alike.
    var palette: Palette {
        didSet {
            _ = ConfigFiles.noting { controller.setTheme(palette.terminalTheme) }
            // Its app gave the new colors to every terminal opened in this
            // window, those now in another window too, and to none that
            // came from one.
            for window in app?.windows ?? [self] { window.dress(after: controller) }
            onPalette?()
        }
    }

    /// Gives each of its terminals this window's colors. `changed`: the
    /// libghostty app that was just themed, whose terminals have its colors.
    fileprivate func dress(after changed: TerminalController? = nil) {
        let config = controller.renderedConfig
        // One config for all of them that came from another window.
        TerminalLook.sharing {
            for terminal in spaces.flatMap(\.terminals) {
                terminal.wear(config, appChanged: terminal.state.controller === changed)
            }
        }
    }

    /// The app it is a window of; set by the app.
    @ObservationIgnored fileprivate(set) weak var app: AppStore?
    /// Themes what is drawn around the content; set by the window that shows it.
    @ObservationIgnored var onPalette: (() -> Void)?

    @ObservationIgnored private let controller: TerminalController

    var activeSpace: Space? {
        spaces.first { $0.id == activeSpaceID }
    }

    /// The terminal the right panel is about (`Space.panelTerminal`).
    var panelTerminal: TerminalSession? { activeSpace?.panelTerminal }

    var displayTitle: String { title ?? AppIdentity.name }

    /// What the window goes by in the Window menu, Mission Control and the
    /// search: its own title, else its space showing and the app's name.
    var listedTitle: String {
        title ?? activeSpace.map { "\($0.name) — \(AppIdentity.name)" } ?? AppIdentity.name
    }

    /// The search (⌘P) while it is open over this window. Not saved.
    var search: SearchModel?

    /// Names the window; an empty name gives it back the app's.
    func rename(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        title = name.isEmpty || name == AppIdentity.name ? nil : name
    }

    /// A new window with one space, a saved one with its spaces, or one for
    /// a space moved out of another window (`holding`).
    /// `palette`: a new window's theme; a saved window brings its own.
    init(restoring saved: WindowSnapshot? = nil, palette: Palette = .dark, holding moved: Space? = nil) {
        let palette = Palette.named(saved?.theme) ?? palette
        self.palette = palette
        controller = palette.makeTerminalController()
        if let saved = saved?.title { rename(saved) }
        for space in saved?.spaces ?? [] { add(Space(restoring: space, controller: controller)) }
        if let moved { take(moved) }
        if let width = saved?.sidebarWidth {
            sidebarWidth = max(width, Theme.sidebarMinWidth)
        }
        sidebarShown = saved?.sidebarShown ?? true
        panelShown = saved?.panelShown ?? false
        panelTab = saved?.panelTab.flatMap(PanelTab.init(rawValue:)) ?? .agents
        // 280 was the default before every tab fitted; a window saved at it
        // was most likely never dragged, so it opens at the new one.
        if let width = saved?.panelWidth, width != 280 {
            panelWidth = max(width, Theme.panelMinWidth)
        }
        if let active = spaces[safe: saved?.activeSpace ?? -1] ?? spaces.first {
            select(active.id)
        } else {
            newSpace()
        }
    }

    /// Opens a space with its first terminal. Its emoji is random and its
    /// name is that emoji's, so the two always go together.
    func newSpace() {
        let emoji = Emoji.random(avoiding: Set(spaces.map(\.emoji)))
        let space = Space(name: Emoji.title(emoji), emoji: emoji, controller: controller)
        space.newTab()
        add(space)
        select(space.id)
    }

    /// A space lives as long as it has a tab, of terminals or files.
    /// `index`: its place in the list; last when nil.
    private func add(_ space: Space, at index: Int? = nil) {
        space.onEmpty = { [weak self, weak space] in
            guard let self, let space else { return }
            self.closeSpace(space.id)
        }
        space.showOpenFile = { [weak self] path in self?.showFile(path) }
        spaces.insert(space, at: index ?? spaces.count)
    }

    /// Lets a space go to another window. Its terminals keep their views,
    /// which this window stops showing, until that window shows them. What
    /// this one shows next is as when a space closes.
    fileprivate func release(_ id: Space.ID) -> Space? {
        guard let space = spaces.first(where: { $0.id == id }) else { return nil }
        for terminal in space.terminals { terminal.carryView() }
        closeSpace(id)
        return space
    }

    /// Takes in a space from another window, before one of its own or
    /// after them all. Its terminals are as they were, in this window's
    /// colors; the terminals it opens from now on are this window's.
    fileprivate func take(_ space: Space, before: Space.ID? = nil) {
        space.controller = controller
        add(space, at: before.flatMap { id in spaces.firstIndex { $0.id == id } })
        let config = controller.renderedConfig
        TerminalLook.sharing {
            for terminal in space.terminals { terminal.wear(config) }
        }
    }

    /// Shows a file open in one of its spaces, or else in another window;
    /// nil when it is open nowhere.
    func showFile(_ path: String) -> FileViewer? {
        for space in spaces {
            guard let viewer = space.viewer(showing: path) else { continue }
            space.select(viewer.id)
            select(space.id)
            return viewer
        }
        return showFileElsewhere?(path)
    }

    /// Shows a file open in another window; set by the app.
    @ObservationIgnored var showFileElsewhere: ((String) -> FileViewer?)?

    func select(_ id: Space.ID) {
        activeSpaceID = id
        activeSpace?.activeTerminal?.state.requestFocus()
    }

    /// Moves a terminal to another space, where it becomes a new tab. It
    /// leaves its split, if it was in one, to its neighbors; a space it was
    /// the last terminal of closes.
    func moveTerminal(_ id: TerminalSession.ID, to target: Space.ID) {
        guard let from = spaces.first(where: { $0.terminals.contains { $0.id == id } }), from.id != target,
              let to = spaces.first(where: { $0.id == target }),
              let terminal = from.terminals.first(where: { $0.id == id })
        else { return }
        // In its new space first: it is never without one, and never let go of.
        to.adopt(terminal)
        from.close(id)
        // What the window shows now has the keyboard, whichever space that is.
        activeSpace?.activeTerminal?.state.requestFocus()
    }

    /// Moves a space to where another one is; that one and those between shift over.
    func moveSpace(_ id: Space.ID, onto target: Space.ID) {
        guard let from = spaces.firstIndex(where: { $0.id == id }),
              let to = spaces.firstIndex(where: { $0.id == target }), from != to
        else { return }
        spaces.insert(spaces.remove(at: from), at: to)
    }

    func askToCloseSpace(_ id: Space.ID) {
        confirmClosing(spaces.first { $0.id == id }?.terminals ?? [], what: "space") { self.closeSpace(id) }
    }

    func closeSpace(_ id: Space.ID) {
        guard let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces.remove(at: index)
        guard activeSpaceID == id else { return }
        activeSpaceID = nil
        if let next = spaces[safe: index] ?? spaces.last { select(next.id) }
    }

    func selectSpace(at index: Int) {
        if let space = spaces[safe: index] { select(space.id) }
    }
}

/// The app: every open window. Windows hold spaces, spaces hold terminals.
@MainActor
@Observable
final class AppStore {
    private(set) var windows: [WindowState] = []
    /// The window that has the keyboard, or had it last.
    var activeWindowID: WindowState.ID?

    var activeWindow: WindowState? {
        windows.first { $0.id == activeWindowID } ?? windows.last
    }

    /// `holding`: a space moved out of `opener`, for the window to start with.
    @discardableResult
    func newWindow(restoring saved: WindowSnapshot? = nil, holding moved: Space? = nil,
                   from opener: WindowState? = nil) -> WindowState {
        // A saved window brings its own theme; a new one starts from the
        // one it was opened from.
        let opener = opener ?? activeWindow
        let from = opener?.palette ?? .dark
        let palette = saved == nil && opener != nil && Settings.randomTheme
            ? Palette.another(like: from, avoiding: Set(windows.map(\.palette.id)))
            : from
        let window = WindowState(restoring: saved, palette: palette, holding: moved)
        window.app = self
        let id = window.id
        window.showFileElsewhere = { [weak self] path in
            guard let self else { return nil }
            for other in self.windows where other.id != id {
                for space in other.spaces {
                    guard let viewer = space.viewer(showing: path) else { continue }
                    space.select(viewer.id)
                    self.reveal(window: other.id, space: space.id)
                    return viewer
                }
            }
            return nil
        }
        windows.append(window)
        activeWindowID = window.id
        return window
    }

    func closeWindow(_ id: WindowState.ID) {
        windows.removeAll { $0.id == id }
        if activeWindowID == id { activeWindowID = windows.last?.id }
    }

    // MARK: Moving a space to another window

    /// The space being dragged in a sidebar. The app keeps it, not the
    /// window it is dragged from: it can be let go in any of them.
    var draggingSpace: Space.ID?

    /// Shows a window made here, stepping down from the one it was opened
    /// from; and closes one. Set by the app, which has the windows.
    @ObservationIgnored var onOpen: ((WindowState, _ from: WindowState.ID) -> Void)?
    @ObservationIgnored var onEmptied: ((WindowState.ID) -> Void)?

    /// The window a space is in.
    func window(of space: Space.ID) -> WindowState? {
        windows.first { $0.spaces.contains { $0.id == space } }
    }

    /// Moves a space to another window, before one of that window's spaces
    /// or after them all. Its terminals go as they are, shells and screens,
    /// and take that window's colors. That window comes to the front
    /// showing it, and the one it left closes if nothing is left in it.
    func moveSpace(_ id: Space.ID, to target: WindowState.ID, before: Space.ID? = nil) {
        guard let from = window(of: id), from.id != target,
              let to = windows.first(where: { $0.id == target }),
              let space = from.release(id)
        else { return }
        to.take(space, before: before)
        reveal(window: target, space: id)
        if from.spaces.isEmpty { onEmptied?(from.id) }
    }

    /// Moves a space to a new window of its own, themed as any window
    /// opened from the one it leaves. Nil for the only space of its window,
    /// which has one already.
    @discardableResult
    func moveSpaceToNewWindow(_ id: Space.ID) -> WindowState? {
        guard let from = window(of: id), from.spaces.count > 1, let space = from.release(id) else { return nil }
        let window = newWindow(holding: space, from: from)
        onOpen?(window, from.id)
        return window
    }

    /// Brings a window to the front; set by the app, which has the windows.
    @ObservationIgnored var onReveal: ((WindowState.ID) -> Void)?

    /// Brings a window to the front as it is, its terminal showing with the keyboard.
    func reveal(window id: WindowState.ID) {
        guard let window = windows.first(where: { $0.id == id }) else { return }
        activeWindowID = id
        window.activeSpace?.activeTerminal?.state.requestFocus()
        onReveal?(id)
    }

    /// Goes to a space, or to one of its terminals, in whichever window it
    /// is: that window comes to the front showing it, with the keyboard.
    func reveal(window id: WindowState.ID, space spaceID: Space.ID, terminal terminalID: TerminalSession.ID? = nil) {
        guard let window = windows.first(where: { $0.id == id }),
              let space = window.spaces.first(where: { $0.id == spaceID })
        else { return }
        if let terminalID { space.select(terminalID) }
        window.select(space.id)
        activeWindowID = id
        onReveal?(id)
    }
}
