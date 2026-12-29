//
//  BuddyStore.swift
//  leanring-buddy
//
//  Buddies: named, coloured agents that
//  each own one job — "Every morning, summarize what's new on Hacker News" —
//  and keep one continuous thread (`BuddyThreadStore`) of what they were asked
//  and answered, which each run continues. A buddy doesn't hold a model
//  or a loop of its own: each run is an ordinary background task
//  (`BackgroundTaskLauncher`, via `CompanionManager.startBuddyRun`), so it
//  queues behind the one local model like any other background work and its
//  record lives in `AgentTaskRegistry` (and so in History). The buddy keeps the
//  ids of its runs, its schedule, and its identity.
//
//  Runs repeat on a schedule (`BuddySchedule`) checked once a minute while Wisp
//  is running. A run that was due while the Mac was asleep or Wisp was closed
//  runs once when Wisp next checks — not once per missed day.
//
//  Stored at `~/Library/Application Support/Wisp/buddies.json`.
//

import Combine
import Foundation

/// When a buddy runs its job.
enum BuddySchedule: Codable, Equatable {
    /// Only when asked (created, or "Run now").
    case once
    /// Every day at a local time.
    case daily(hour: Int, minute: Int)
    /// Every week on a weekday (1 = Sunday … 7 = Saturday, as `Calendar`) at a local time.
    case weekly(weekday: Int, hour: Int, minute: Int)

    /// The first run strictly after `date`, or nil for `.once`.
    func nextRunDate(after date: Date, calendar: Calendar) -> Date? {
        switch self {
        case .once:
            return nil
        case .daily(let hour, let minute):
            return calendar.nextDate(
                after: date,
                matching: DateComponents(hour: hour, minute: minute, second: 0),
                matchingPolicy: .nextTime
            )
        case .weekly(let weekday, let hour, let minute):
            return calendar.nextDate(
                after: date,
                matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                matchingPolicy: .nextTime
            )
        }
    }

    var isRepeating: Bool { self != .once }

    /// "Runs when you ask", "Every day at 9:00 AM", "Every Monday at 9:00 AM".
    func summary(calendar: Calendar = .current) -> String {
        switch self {
        case .once:
            return "Runs when you ask"
        case .daily(let hour, let minute):
            return "Every day at \(Self.timeText(hour: hour, minute: minute, calendar: calendar))"
        case .weekly(let weekday, let hour, let minute):
            let weekdayName = calendar.weekdaySymbols[(weekday - 1 + 7) % 7]
            return "Every \(weekdayName) at \(Self.timeText(hour: hour, minute: minute, calendar: calendar))"
        }
    }

    private static func timeText(hour: Int, minute: Int, calendar: Calendar) -> String {
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: minute)) ?? Date()
        return referenceDate.formatted(date: .omitted, time: .shortened)
    }

    /// A best guess at the schedule a job's own wording asks for — "every
    /// morning …" is daily, "every Monday …" weekly — so the new-buddy form
    /// can pre-select it. Conservative: anything unclear stays `.once`.
    static func inferred(fromInstruction instruction: String) -> BuddySchedule {
        let lowercasedInstruction = instruction.lowercased()

        let weekdayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        for (weekdayIndex, weekdayName) in weekdayNames.enumerated() {
            if lowercasedInstruction.contains("every \(weekdayName)") || lowercasedInstruction.contains("on \(weekdayName)s") {
                return .weekly(weekday: weekdayIndex + 1, hour: 9, minute: 0)
            }
        }
        if ["every week", "each week", "weekly"].contains(where: lowercasedInstruction.contains) {
            return .weekly(weekday: 2, hour: 9, minute: 0)
        }
        if ["every evening", "each evening", "every night", "each night", "nightly"].contains(where: lowercasedInstruction.contains) {
            return .daily(hour: 18, minute: 0)
        }
        if ["every morning", "each morning", "every day", "each day", "daily"].contains(where: lowercasedInstruction.contains) {
            return .daily(hour: 9, minute: 0)
        }
        return .once
    }
}

/// What one run of a buddy is for: its standing job, or a message from the user.
struct BuddyRunRequest {
    let origin: BuddyThreadExchange.Origin
    let text: String
    /// The buddy that asked, for a `.delegated` run.
    var requesterName: String? = nil
    /// What the thread shows as the user's words, when `text` also carries file
    /// contents the model needs but the thread shouldn't repeat.
    var displayText: String? = nil
    /// Names of the files attached to this message, shown as chips in the thread.
    var attachmentNames: [String] = []
    /// Attached pictures (downscaled JPEG data and a label) for a vision model.
    var images: [(data: Data, label: String)] = []
    /// The side thread this message was sent in; nil is the main thread.
    var threadID: UUID? = nil
    /// Set for a run that answers a group chat (`BuddyGroupEngine`). Its thread
    /// is the group's id, its history is the group's shared transcript
    /// (`historyOverride`), and it gets no notification and no `ask_buddy`.
    var groupID: UUID? = nil
    var historyOverride: [BuddyChatMessage]? = nil
    var extraSystemPrompt: String? = nil
}

struct WispBuddy: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    /// The job, sent as the run's request.
    var instruction: String
    /// Index into `BuddyAppearance.palette`.
    var colorIndex: Int
    var schedule: BuddySchedule
    let createdAt: Date
    /// The background task ids of its runs, oldest first.
    var runTaskIDs: [UUID]
    /// When a repeating buddy runs next; nil for `.once`.
    var nextScheduledRunAt: Date?

    /// The model this buddy runs on; nil follows whatever Wisp itself uses.
    /// Optional so a buddies.json from before this existed still loads.
    var modelChoice: BuddyModelChoice?
    /// The tool groups this buddy is limited to; nil means every tool, as
    /// before. Optional for the same reason as `modelChoice`.
    var toolAccess: BuddyToolAccess?
    /// What this buddy is good at (`BuddySpecialty`); nil for buddies made before
    /// specialties existed, which read as an all-rounder.
    var specialty: BuddySpecialty?
    /// How the buddy works (tone, reply length, celebration); nil is neutral,
    /// exactly as buddies behaved before personalities.
    var personality: BuddyPersonality?
    /// Set only on the three built-in starters, so Wisp can tell them from buddies
    /// the user made.
    var starterKind: StarterBuddyKind?

    // List state, as Rakazo's bot list. All optional so older files still load.
    /// Kept at the top of the list.
    var isPinned: Bool?
    /// When the user last had this buddy's thread open; runs that finish
    /// after it make the buddy unread.
    var lastReadAt: Date?
    /// The user marked it unread by hand; cleared when they open it.
    var isMarkedUnread: Bool?
    /// Whether a finished run posts a notification; nil means yes.
    var notifiesWhenFinished: Bool?
    /// Tucked away in the sidebar's Hidden group. It still runs on its schedule;
    /// only the list changes.
    var isHidden: Bool?
    /// What carries out its runs; nil is Wisp's own loop (`BuddyRuntimeKind`).
    var runtime: BuddyRuntimeKind?
    /// What a message sent while it's busy does; nil waits (`BuddyBusyMessageMode`).
    var busyMessageMode: BuddyBusyMessageMode?
    /// Models to fall back on, in order, when its own fails before doing
    /// anything (`FailoverModelProvider`); nil is none.
    var backupModelChoices: [BuddyModelChoice]?
    /// Buddies its job's answer is handed to when the job finishes (`BuddyFlow`); nil is none.
    var handOffLinks: [BuddyFlowLink]?

    /// The most runs a buddy remembers (older ones stay in History).
    static let maximumRememberedRuns = 20

    /// Nil (older files, or never pinned) reads as not pinned.
    var isPinnedInList: Bool { isPinned ?? false }
    var postsNotificationWhenFinished: Bool { notifiesWhenFinished ?? true }
    var isHiddenInList: Bool { isHidden ?? false }
    var runtimeKind: BuddyRuntimeKind { runtime ?? .wispLoop }
    var busyMode: BuddyBusyMessageMode { busyMessageMode ?? .queue }
    var backupModels: [BuddyModelChoice] { backupModelChoices ?? [] }
    var handOffs: [BuddyFlowLink] { handOffLinks ?? [] }

    /// Whether this buddy's runs leave the Mac: its runtime does, or the model
    /// it runs on (its own choice, else Wisp's) does.
    var sendsDataOffThisMachine: Bool {
        runtimeKind.sendsDataOffThisMachine
            || (modelChoice?.sendsDataOffThisMachine ?? BuddyChatProviderSelection.current.sendsScreenshotsOffThisMachine)
            // A backup off this Mac may answer any run (`BuddyFailoverPolicy`).
            || (runtimeKind == .wispLoop && backupModels.contains(where: \.sendsDataOffThisMachine))
    }

    /// The short "what does it run on" label for the chat header and settings,
    /// or nil when it follows Wisp's model.
    var runsOnLabel: String? {
        switch runtimeKind {
        case .claudeCodeSession:
            return "Claude Code session · \(modelChoice?.claudeModel?.displayName ?? AnthropicModelSettings.selectedModel.displayName)"
        case .wispLoop:
            return modelChoice?.displayName
        }
    }
}

/// Names a buddy from its job: a subject from the instruction plus a role —
/// "summarize my Gmail every morning" → "Gmail Digest". Deterministic (no
/// model call), and the user can rename it.
enum BuddyNameGenerator {
    /// Role words keyed by the verbs that suggest them, checked in order.
    private static let rolesByVerb: [(verbs: [String], role: String)] = [
        (["summarize", "summarise", "digest", "recap", "brief"], "Digest"),
        (["watch", "monitor", "check", "keep an eye", "track"], "Watch"),
        (["find", "search", "look for", "look up", "research", "scout"], "Scout"),
        (["remind", "nudge"], "Nudge"),
        (["draft", "write", "reply", "compose"], "Writer"),
        (["organize", "organise", "clean", "tidy", "sort", "file"], "Tidy"),
        (["plan", "schedule", "prepare", "prep"], "Planner"),
    ]

    /// Words that never make a good subject.
    private static let ignoredWords: Set<String> = [
        "every", "each", "morning", "evening", "night", "day", "daily", "week", "weekly",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "please", "what", "whats", "what's", "that", "this", "these", "those", "with", "from",
        "into", "about", "anything", "something", "things", "stuff", "latest", "new",
        "summarize", "summarise", "check", "watch", "monitor", "find", "search", "look", "tell",
        "give", "send", "make", "keep", "track", "remind", "draft", "write", "reply", "organize",
        "organise", "clean", "tidy", "sort", "plan", "prepare", "research", "list", "show",
        "the", "and", "for", "my", "me", "any", "all", "out", "on", "in", "at", "of", "to", "a", "an",
        "then", "when", "there", "their", "them", "have", "has", "been", "which", "worth", "using",
        "most", "only", "just", "also", "some", "your", "our", "i", "i'll", "it",
    ]

    static func name(forInstruction instruction: String, existingNames: [String]) -> String {
        let lowercasedInstruction = instruction.lowercased()
        let role = rolesByVerb.first { roleEntry in
            roleEntry.verbs.contains(where: lowercasedInstruction.contains)
        }?.role ?? "Helper"

        let baseName = subject(from: instruction).map { "\($0) \(role)" } ?? "\(role) Buddy"
        return uniqueName(baseName, avoiding: existingNames)
    }

    /// A proper noun phrase from the middle of the instruction ("Hacker News",
    /// "Gmail"), else the first meaningful word, capitalized.
    static func subject(from instruction: String) -> String? {
        let words = instruction
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }

        // Capitalized words that aren't the first word (sentence case says
        // nothing there), joined while consecutive: "Hacker News".
        var properNounPhrase: [String] = []
        for (wordIndex, word) in words.enumerated() where wordIndex > 0 {
            let isCapitalized = word.first?.isUppercase == true
            let isIgnored = ignoredWords.contains(word.lowercased())
            if isCapitalized && !isIgnored {
                properNounPhrase.append(word)
                if properNounPhrase.count == 2 { break }
            } else if !properNounPhrase.isEmpty {
                break
            }
        }
        if !properNounPhrase.isEmpty {
            return properNounPhrase.joined(separator: " ")
        }

        guard let meaningfulWord = words.first(where: { word in
            word.count > 3 && !ignoredWords.contains(word.lowercased())
        }) else { return nil }
        return meaningfulWord.prefix(1).uppercased() + meaningfulWord.dropFirst().lowercased()
    }

    static func uniqueName(_ baseName: String, avoiding existingNames: [String]) -> String {
        let takenNames = Set(existingNames.map { $0.lowercased() })
        guard takenNames.contains(baseName.lowercased()) else { return baseName }
        var suffixNumber = 2
        while takenNames.contains("\(baseName) \(suffixNumber)".lowercased()) {
            suffixNumber += 1
        }
        return "\(baseName) \(suffixNumber)"
    }
}

@MainActor
final class BuddyStore: ObservableObject {
    static let shared = BuddyStore()

    static let defaultBuddiesFileURL = WispDemoMode.dataHome
        .appendingPathComponent("Library/Application Support/Wisp/buddies.json")

    private static let scheduleCheckIntervalSeconds: TimeInterval = 60

    /// Newest first.
    @Published private(set) var buddies: [WispBuddy] = []

    /// Messages waiting for a buddy that is mid-run, answered in the order sent
    /// once it is free. Saved beside buddies.json so a restart keeps them.
    @Published private(set) var messageQueue = BuddyMessageQueue()

    private let buddiesFileURL: URL
    private let messageQueueFileURL: URL
    private var scheduleCheckTimer: Timer?
    private var taskRecordsObservation: AnyCancellable?

    /// Buddies whose standing job an Automation now schedules. `runDueBuddies`
    /// skips them, otherwise the job would run twice (once from here, once from
    /// the Automation engine). Filled at launch by the automation migration; never
    /// saved, so an empty set (the default) is exactly the old behaviour.
    var buddyIDsWhoseSchedulesAreOwnedByAutomations: Set<UUID> = []

    /// Starts one run for a buddy — its job, or a message the user sent it —
    /// and returns its background task id, or nil when it couldn't start (e.g.
    /// the background-task limit is reached). The run is recorded in the buddy's
    /// thread by whoever starts it. Set by `start(runStarter:)`; the store never
    /// talks to the model itself.
    private var runStarter: ((WispBuddy, BuddyRunRequest) -> UUID?)?

    /// The app uses `shared`, backed by the real file. Tests make their own
    /// store on a temporary file.
    init(buddiesFileURL: URL = BuddyStore.defaultBuddiesFileURL) {
        self.buddiesFileURL = buddiesFileURL
        self.messageQueueFileURL = buddiesFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("buddy-message-queue.json")
        buddies = loadBuddies()
        messageQueue = loadMessageQueue()
    }

    // MARK: - Scheduling

    /// Hooks up how runs start and begins the once-a-minute schedule check.
    /// Safe to call more than once.
    func start(runStarter: @escaping (WispBuddy, BuddyRunRequest) -> UUID?) {
        self.runStarter = runStarter
        // First launch only (the flag is remembered): the rail is never empty.
        // Only the app's own store seeds; a store a test made on a temporary
        // file stays exactly as it was built.
        if self === Self.shared {
            // A new install starts without Buddies: there are none to turn into jobs. The
            // starters are still made below, in case the user brings the page back.
            if !WispDemoMode.isOn, buddies.isEmpty, !UserDefaults.standard.bool(forKey: Self.startersSeededUserDefaultsKey) {
                WispBuddiesPreference.shared.setHidden(true)
            }
            // A demo session keeps its own flags, so its starters don't depend on the real ones.
            ensureStarterBuddies(userDefaults: WispDemoMode.isOn
                ? (UserDefaults(suiteName: WispDemoMode.demoUserDefaultsSuiteName) ?? .standard)
                : .standard)
        }
        // A run ending is what frees a buddy for the next waiting message. The
        // registry publishes before it changes, so the drain waits one turn.
        if taskRecordsObservation == nil {
            taskRecordsObservation = AgentTaskRegistry.shared.$records
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.drainMessageQueues() }
                }
        }
        guard scheduleCheckTimer == nil else { return }
        let timer = Timer(timeInterval: Self.scheduleCheckIntervalSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.runDueBuddies(now: Date())
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        scheduleCheckTimer = timer
        // No immediate runDueBuddies here: the automation migration (which fills
        // `buddyIDsWhoseSchedulesAreOwnedByAutomations`) runs on a later main-actor turn, and
        // running now would fire an overdue migrated job a second time. The first tick follows.
    }

    /// Runs every repeating buddy whose time has come. A buddy already running
    /// is skipped for this slot; one that can't start (the background limit)
    /// keeps its due date and is tried again next minute.
    func runDueBuddies(now: Date) {
        // A waiting message whose run couldn't start earlier (the background
        // limit) gets another try on every tick.
        drainMessageQueues()
        BuddyMemoryReviewer.shared.checkQuietConversations()
        // Right after wake the network and connected apps are still coming back; a job started
        // then just fails. Leaving the due date alone means the next minute's check runs it.
        // In demo mode nothing runs on its own; the sample schedules are only for show.
        guard !WispDemoMode.isOn else { return }
        // Hiding Buddies gave every repeating one a job, which runs it now.
        guard !WispBuddiesPreference.isHiddenNow else { return }
        let readinessMonitor = SystemReadinessMonitor.shared
        guard readinessMonitor.isSettledAfterWake(now: now) else { return }
        for buddy in buddies {
            guard !buddyIDsWhoseSchedulesAreOwnedByAutomations.contains(buddy.id) else { continue }
            guard let nextScheduledRunAt = buddy.nextScheduledRunAt, nextScheduledRunAt <= now else { continue }
            // A hidden buddy's slots pass without running, so showing it again
            // doesn't set off a backlog (OpenBot skips them the same way).
            if buddy.isHiddenInList {
                advanceSchedule(ofBuddyWithID: buddy.id, after: now)
                continue
            }
            // A cloud-model buddy can't do anything offline; hold its slot until the connection is back.
            if buddy.sendsDataOffThisMachine && !readinessMonitor.isNetworkReachable { continue }
            // The job runs in the main thread; side threads busy elsewhere don't hold it.
            if isRunning(buddy, inConversation: nil) {
                advanceSchedule(ofBuddyWithID: buddy.id, after: now)
                continue
            }
            if runNow(buddyWithID: buddy.id) {
                advanceSchedule(ofBuddyWithID: buddy.id, after: now)
            }
        }
    }

    private func advanceSchedule(ofBuddyWithID buddyID: UUID, after date: Date) {
        mutateBuddy(withID: buddyID) { buddy in
            buddy.nextScheduledRunAt = buddy.schedule.nextRunDate(after: date, calendar: .current)
        }
    }

    // MARK: - Queries

    func buddy(withID buddyID: UUID) -> WispBuddy? {
        buddies.first { $0.id == buddyID }
    }

    /// The buddy's runs that the registry still holds, oldest first.
    func runRecords(of buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared) -> [AgentTaskRecord] {
        buddy.runTaskIDs.compactMap { runTaskID in
            taskRegistry.records.first { $0.id == runTaskID }
        }
    }

    /// Whether any of the buddy's conversations has a run in progress.
    func isRunning(_ buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared) -> Bool {
        !runningTaskIDs(of: buddy, in: taskRegistry).isEmpty
    }

    /// Whether one conversation (nil = main thread; a side thread's or a
    /// group's id otherwise) has a run in progress.
    func isRunning(_ buddy: WispBuddy, inConversation conversationID: UUID?, in taskRegistry: AgentTaskRegistry = .shared) -> Bool {
        runningConversationIDs(of: buddy, in: taskRegistry).contains(conversationID)
    }

    /// The buddy's runs still in progress, oldest first.
    private func runningTaskIDs(of buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared) -> [UUID] {
        // Only recent runs can still be going, and the registry is scanned per id.
        buddy.runTaskIDs.suffix(BuddyRunLanePolicy.maximumParallelSideLanes + 4).filter { runTaskID in
            taskRegistry.records.first(where: { $0.id == runTaskID }).map { !$0.status.isTerminal } ?? false
        }
    }

    /// The conversation (lane) of each run in progress. A run's exchange says
    /// which: its side thread, or the group or workflow it answers (filed under
    /// that id); a run with no exchange is the main thread's.
    func runningConversationIDs(of buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared) -> [UUID?] {
        let runningIDs = runningTaskIDs(of: buddy, in: taskRegistry)
        guard !runningIDs.isEmpty else { return [] }
        let exchanges = BuddyThreadStore.shared.exchanges(ofBuddyWithID: buddy.id)
        return runningIDs.map { runTaskID in
            exchanges.first(where: { $0.taskID == runTaskID })?.threadID
        }
    }

    /// Why a waiting message hasn't started yet, for the line above the composer.
    func holdReason(forWaitingMessage message: QueuedBuddyMessage, of buddy: WispBuddy) -> BuddyRunHoldReason? {
        if buddy.isHiddenInList { return .hidden }
        return BuddyRunLanePolicy.holdReason(
            forWaitingMessageWithID: message.id,
            waitingMessages: messageQueue.waitingMessages(forBuddyWithID: buddy.id),
            isLinePaused: messageQueue.isPaused(buddyWithID: buddy.id),
            runningConversationIDs: runningConversationIDs(of: buddy),
            busyMessageMode: buddy.busyMode,
            backgroundHasRoom: BackgroundTaskLauncher.canStartAnotherTask(runsOffThisMachine: buddy.sendsDataOffThisMachine)
        )
    }

    /// The buddy's latest run that the registry still holds.
    func latestRunRecord(of buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared) -> AgentTaskRecord? {
        guard let latestRunTaskID = buddy.runTaskIDs.last else { return nil }
        return taskRegistry.records.first { $0.id == latestRunTaskID }
    }

    /// Whether the buddy finished something the user hasn't seen.
    func isUnread(_ buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared) -> Bool {
        let latestRun = latestRunRecord(of: buddy, in: taskRegistry)
        let latestNewsFinishedAt = latestRun.flatMap { runRecord in
            BuddyListPolicy.isNews(runRecord.status) ? runRecord.finishedAt : nil
        }
        return BuddyListPolicy.isUnread(
            latestFinishedRunAt: latestNewsFinishedAt,
            lastReadAt: buddy.lastReadAt,
            createdAt: buddy.createdAt,
            isMarkedUnread: buddy.isMarkedUnread ?? false
        )
    }

    /// Pinned first, then most recent activity — how every buddy list is ordered.
    func orderedBuddies(in taskRegistry: AgentTaskRegistry = .shared) -> [WispBuddy] {
        BuddyListPolicy.ordered(
            buddies,
            isPinned: \.isPinnedInList,
            lastActivityAt: { buddy in
                self.latestRunRecord(of: buddy, in: taskRegistry)?.startedAt
                    ?? BuddyThreadStore.shared.exchanges(ofBuddyWithID: buddy.id).last?.startedAt
                    ?? buddy.createdAt
            },
            createdAt: \.createdAt
        )
    }

    /// How the buddy feels right now, for its face (`BuddyMood`).
    func mood(of buddy: WispBuddy, in taskRegistry: AgentTaskRegistry = .shared, now: Date = Date()) -> BuddyMood {
        let latestRun = latestRunRecord(of: buddy, in: taskRegistry)
        let lastActivityAt = latestRun?.startedAt
            ?? BuddyThreadStore.shared.exchanges(ofBuddyWithID: buddy.id).last?.startedAt
            ?? buddy.createdAt
        return BuddyMoodPolicy.mood(
            latestRunStatus: latestRun?.status,
            latestRunFinishedAt: latestRun?.finishedAt,
            lastActivityAt: lastActivityAt,
            now: now
        )
    }

    /// Buddies that are working or have news — what the sidebar badge counts.
    func buddiesNeedingAttentionCount(in taskRegistry: AgentTaskRegistry = .shared) -> Int {
        buddies.filter { isRunning($0, in: taskRegistry) || isUnread($0, in: taskRegistry) }.count
    }

    // MARK: - Changes

    /// Creates a buddy for `instruction`, named from it, in the next colour.
    /// A one-off buddy runs right away; a repeating one waits for its time
    /// unless `runImmediately`.
    @discardableResult
    func createBuddy(
        instruction: String,
        schedule: BuddySchedule,
        modelChoice: BuddyModelChoice? = nil,
        toolAccess: BuddyToolAccess? = nil,
        specialty: BuddySpecialty? = nil,
        personality: BuddyPersonality? = nil,
        name chosenName: String? = nil,
        colorIndex chosenColorIndex: Int? = nil,
        runImmediately: Bool
    ) -> WispBuddy {
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedChosenName = chosenName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let now = Date()
        let newBuddy = WispBuddy(
            id: UUID(),
            name: trimmedChosenName.isEmpty
                ? BuddyNameGenerator.name(forInstruction: trimmedInstruction, existingNames: buddies.map(\.name))
                : trimmedChosenName,
            instruction: trimmedInstruction,
            colorIndex: chosenColorIndex ?? nextColorIndex(),
            schedule: schedule,
            createdAt: now,
            runTaskIDs: [],
            nextScheduledRunAt: schedule.nextRunDate(after: now, calendar: .current),
            modelChoice: modelChoice,
            toolAccess: toolAccess,
            specialty: specialty,
            personality: personality
        )
        buddies.insert(newBuddy, at: 0)
        saveBuddies()
        if runImmediately || !schedule.isRepeating {
            runNow(buddyWithID: newBuddy.id)
        }
        return newBuddy
    }

    /// Starts a run of the buddy's job now. Returns false when it couldn't start.
    @discardableResult
    func runNow(buddyWithID buddyID: UUID) -> Bool {
        guard let buddy = buddy(withID: buddyID) else { return false }
        return startRun(of: buddy, request: BuddyRunRequest(origin: .job, text: buddy.instruction))
    }

    /// Sends the user's message to the buddy as the next turn of its thread.
    /// Returns false when the buddy is mid-run or the run couldn't start.
    @discardableResult
    func sendMessage(_ messageText: String, toBuddyWithID buddyID: UUID, inThread threadID: UUID? = nil) -> Bool {
        let trimmedMessageText = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        // A hidden buddy takes no new messages until it's shown again.
        guard !trimmedMessageText.isEmpty, let buddy = buddy(withID: buddyID), !buddy.isHiddenInList else { return false }
        // Behind a run in this conversation, a paused line, messages already
        // waiting here, or the side-thread limit: join the line rather than
        // being refused, so replies keep the order sent. Another conversation
        // being busy doesn't hold this one (`BuddyRunLanePolicy`).
        let lineIsHolding = messageQueue.isPaused(buddyWithID: buddyID)
            || messageQueue.front(forBuddyWithID: buddyID, inThread: threadID) != nil
            || !BuddyRunLanePolicy.canStartRun(inConversation: threadID, runningConversationIDs: runningConversationIDs(of: buddy))
        if lineIsHolding {
            guard messageQueue.enqueue(trimmedMessageText, forBuddyWithID: buddyID, threadID: threadID) != nil else { return false }
            saveMessageQueue()
            return true
        }
        return startRun(of: buddy, request: BuddyRunRequest(origin: .message, text: trimmedMessageText, threadID: threadID))
    }

    // MARK: - Message line

    func waitingMessages(of buddy: WispBuddy) -> [QueuedBuddyMessage] {
        messageQueue.waitingMessages(forBuddyWithID: buddy.id)
    }

    func isMessageLinePaused(buddyWithID buddyID: UUID) -> Bool {
        messageQueue.isPaused(buddyWithID: buddyID)
    }

    func cancelWaitingMessage(withID messageID: UUID, ofBuddyWithID buddyID: UUID) {
        guard messageQueue.cancel(messageWithID: messageID, forBuddyWithID: buddyID) else { return }
        saveMessageQueue()
    }

    func setMessageLinePaused(_ isPaused: Bool, forBuddyWithID buddyID: UUID) {
        messageQueue.setPaused(isPaused, forBuddyWithID: buddyID)
        saveMessageQueue()
        if !isPaused { drainMessageQueues() }
    }

    /// Starts the oldest message of every free conversation of every buddy. A
    /// message leaves the line only once its run has started, so one that can't
    /// start (the side-thread or background limit) stays and is tried again.
    func drainMessageQueues() {
        for buddyID in messageQueue.buddyIDsWithWaitingMessages {
            guard let buddy = buddy(withID: buddyID) else {
                messageQueue.removeAll(forBuddyWithID: buddyID)
                saveMessageQueue()
                continue
            }
            // Messages for a hidden buddy wait until it's shown again.
            guard !buddy.isHiddenInList else { continue }
            for threadID in messageQueue.threadIDsWithWaitingMessages(forBuddyWithID: buddyID) {
                guard let frontMessage = messageQueue.front(forBuddyWithID: buddyID, inThread: threadID),
                      startRun(of: buddy, request: BuddyRunRequest(origin: .message, text: frontMessage.text, threadID: threadID)) else {
                    continue
                }
                messageQueue.cancel(messageWithID: frontMessage.id, forBuddyWithID: buddyID)
                saveMessageQueue()
            }
        }
    }

    /// Hands a run in progress the messages that arrived for its conversation
    /// while it worked, when the buddy is in steer mode (called by the agent
    /// loop at each step). They leave the line and are recorded with the run's
    /// exchange. Nothing for a paused line or a buddy that queues.
    func takeSteeringMessages(forBuddyWithID buddyID: UUID, runTaskID: UUID, inThread threadID: UUID?) -> [String] {
        guard let buddy = buddy(withID: buddyID), buddy.busyMode == .steer else { return [] }
        let takenMessages = messageQueue.takeAll(forBuddyWithID: buddyID, inThread: threadID)
        guard !takenMessages.isEmpty else { return [] }
        saveMessageQueue()
        let takenTexts = takenMessages.map(\.text)
        BuddyThreadStore.shared.appendAddedTexts(takenTexts, forBuddyWithID: buddyID, taskID: runTaskID)
        return takenTexts
    }

    func updateBusyMessageMode(ofBuddyWithID buddyID: UUID, to newMode: BuddyBusyMessageMode) {
        mutateBuddy(withID: buddyID) { $0.busyMessageMode = newMode == .queue ? nil : newMode }
    }

    /// Sends a message with files attached. The files are copied into the
    /// buddy's library, documents are read (off the main actor) and put in front
    /// of the model with the message, pictures go as images. Returns false when
    /// the buddy is mid-run or the run couldn't start.
    @discardableResult
    func sendMessage(
        _ messageText: String,
        attachmentFileURLs: [URL],
        toBuddyWithID buddyID: UUID,
        inThread threadID: UUID? = nil,
        fileLibrary: BuddyFileLibrary = .shared
    ) async -> Bool {
        guard !attachmentFileURLs.isEmpty else { return sendMessage(messageText, toBuddyWithID: buddyID, inThread: threadID) }
        let trimmedMessageText = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let buddy = buddy(withID: buddyID), !buddy.isHiddenInList,
              BuddyRunLanePolicy.canStartRun(inConversation: threadID, runningConversationIDs: runningConversationIDs(of: buddy)) else { return false }

        let (addedAttachments, skippedFileNames) = fileLibrary.add(fileURLs: attachmentFileURLs, toBuddyWithID: buddyID)
        var documents: [(fileName: String, text: String)] = []
        var unreadableFileNames = skippedFileNames
        var images: [(data: Data, label: String)] = []
        for attachment in addedAttachments {
            switch attachment.kind {
            case .document:
                if let text = await fileLibrary.extractedText(
                    of: attachment, buddyID: buddyID,
                    maximumCharacters: BuddyAttachmentPolicy.maximumCharactersPerFileInMessage + 1
                ) {
                    documents.append((attachment.fileName, text))
                } else {
                    unreadableFileNames.append(attachment.fileName)
                }
            case .image:
                if let imageData = fileLibrary.imageData(of: attachment, buddyID: buddyID) {
                    images.append((imageData, attachment.fileName))
                } else {
                    unreadableFileNames.append(attachment.fileName)
                }
            }
        }

        let sentText = trimmedMessageText.isEmpty
            ? (addedAttachments.count == 1 ? "Take a look at this file." : "Take a look at these files.")
            : trimmedMessageText
        let request = BuddyRunRequest(
            origin: .message,
            text: BuddyAttachmentPolicy.messageText(userText: sentText, documents: documents, skippedFileNames: unreadableFileNames),
            displayText: sentText,
            attachmentNames: addedAttachments.map(\.fileName),
            images: images,
            threadID: threadID
        )
        return startRun(of: buddy, request: request)
    }

    /// Starts a run of `buddyID` for another buddy's `ask_buddy` request and
    /// returns its task id; nil when the buddy is busy or the queue is full.
    func startDelegatedRun(to buddyID: UUID, message: String, fromBuddyNamed requesterName: String) -> UUID? {
        guard let buddy = buddy(withID: buddyID) else { return nil }
        return startRunReturningTaskID(
            of: buddy,
            request: BuddyRunRequest(origin: .delegated, text: message, requesterName: requesterName)
        )
    }

    /// Starts a run that answers a group chat; nil while the buddy is busy.
    func startGroupRun(ofBuddyWithID buddyID: UUID, request: BuddyRunRequest) -> UUID? {
        guard let buddy = buddy(withID: buddyID) else { return nil }
        return startRunReturningTaskID(of: buddy, request: request)
    }

    private func startRun(of buddy: WispBuddy, request: BuddyRunRequest) -> Bool {
        startRunReturningTaskID(of: buddy, request: request) != nil
    }

    private func startRunReturningTaskID(of buddy: WispBuddy, request: BuddyRunRequest) -> UUID? {
        let buddyID = buddy.id
        let conversationID = BuddySessionPolicy.conversationID(threadID: request.threadID, groupID: request.groupID)
        // A hidden buddy starts nothing new: no job, message, peer request,
        // group or workflow turn. A run already going finishes.
        guard !buddy.isHiddenInList,
              BuddyRunLanePolicy.canStartRun(inConversation: conversationID, runningConversationIDs: runningConversationIDs(of: buddy)),
              let runStarter, let runTaskID = runStarter(buddy, request) else {
            return nil
        }
        mutateBuddy(withID: buddyID) { buddy in
            buddy.runTaskIDs.append(runTaskID)
            if buddy.runTaskIDs.count > WispBuddy.maximumRememberedRuns {
                buddy.runTaskIDs.removeFirst(buddy.runTaskIDs.count - WispBuddy.maximumRememberedRuns)
            }
        }
        return runTaskID
    }

    /// Stops every run of the buddy in progress.
    func stopRun(ofBuddyWithID buddyID: UUID) {
        guard let buddy = buddy(withID: buddyID) else { return }
        for runTaskID in runningTaskIDs(of: buddy) {
            AgentTaskRegistry.shared.cancelTask(runTaskID)
        }
    }

    /// Stops the run of one conversation, leaving the buddy's others going.
    func stopRun(ofBuddyWithID buddyID: UUID, inConversation conversationID: UUID?) {
        guard let buddy = buddy(withID: buddyID) else { return }
        let runningIDs = runningTaskIDs(of: buddy)
        for (runTaskID, runConversationID) in zip(runningIDs, runningConversationIDs(of: buddy)) where runConversationID == conversationID {
            AgentTaskRegistry.shared.cancelTask(runTaskID)
        }
    }

    func rename(buddyWithID buddyID: UUID, to newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        mutateBuddy(withID: buddyID) { $0.name = trimmedName }
    }

    func updateToolAccess(ofBuddyWithID buddyID: UUID, to newToolAccess: BuddyToolAccess?) {
        mutateBuddy(withID: buddyID) { $0.toolAccess = newToolAccess }
    }

    /// Changing the specialty re-applies its tool limits and persona; the
    /// buddy's job, thread and notes are untouched.
    func updateSpecialty(ofBuddyWithID buddyID: UUID, to newSpecialty: BuddySpecialty?, appliesToolLimits: Bool) {
        mutateBuddy(withID: buddyID) { buddy in
            buddy.specialty = newSpecialty
            if appliesToolLimits { buddy.toolAccess = newSpecialty?.toolAccess }
        }
    }

    /// Changes how the buddy works. Its job, thread and notes are untouched; the
    /// next run simply reads in the new tone.
    func updatePersonality(ofBuddyWithID buddyID: UUID, to newPersonality: BuddyPersonality?) {
        mutateBuddy(withID: buddyID) { $0.personality = newPersonality }
    }

    func updateColor(ofBuddyWithID buddyID: UUID, to newColorIndex: Int) {
        mutateBuddy(withID: buddyID) { $0.colorIndex = abs(newColorIndex) % BuddyAppearance.paletteCount }
    }

    func updateModelChoice(ofBuddyWithID buddyID: UUID, to newModelChoice: BuddyModelChoice?) {
        mutateBuddy(withID: buddyID) { $0.modelChoice = newModelChoice }
    }

    /// Switches what carries out the buddy's runs. Any kept sessions are
    /// dropped: switching back later starts fresh sessions that get the
    /// thread as their handoff, rather than resuming one that missed what
    /// happened in between.
    func updateRuntime(ofBuddyWithID buddyID: UUID, to newRuntime: BuddyRuntimeKind) {
        guard let buddy = buddy(withID: buddyID), buddy.runtimeKind != newRuntime else { return }
        BuddySessionStore.shared.forgetSessions(ofBuddyWithID: buddyID)
        mutateBuddy(withID: buddyID) { $0.runtime = newRuntime == .wispLoop ? nil : newRuntime }
    }

    func updateSchedule(ofBuddyWithID buddyID: UUID, to newSchedule: BuddySchedule) {
        mutateBuddy(withID: buddyID) { buddy in
            buddy.schedule = newSchedule
            buddy.nextScheduledRunAt = newSchedule.nextRunDate(after: Date(), calendar: .current)
        }
    }

    /// The user deleted the automation made from this buddy's repeating job. Without this the
    /// buddy would get its old schedule back at the next launch and run the job again. The
    /// repeat goes off first, so the job is never due in between.
    func turnOffScheduleOfDeletedJob(ofBuddyWithID buddyID: UUID) {
        updateSchedule(ofBuddyWithID: buddyID, to: .once)
        buddyIDsWhoseSchedulesAreOwnedByAutomations.remove(buddyID)
    }

    /// The user has the thread open: everything finished so far is seen.
    /// Writes only when something changes, since this runs on every finish.
    func markRead(buddyWithID buddyID: UUID, in taskRegistry: AgentTaskRegistry = .shared) {
        guard let buddy = buddy(withID: buddyID),
              isUnread(buddy, in: taskRegistry) else { return }
        mutateBuddy(withID: buddyID) { buddy in
            buddy.lastReadAt = Date()
            buddy.isMarkedUnread = nil
        }
    }

    func setMarkedUnread(buddyWithID buddyID: UUID, isMarkedUnread: Bool) {
        mutateBuddy(withID: buddyID) { buddy in
            buddy.isMarkedUnread = isMarkedUnread ? true : nil
            if !isMarkedUnread { buddy.lastReadAt = Date() }
        }
    }

    func setPinned(buddyWithID buddyID: UUID, isPinned: Bool) {
        mutateBuddy(withID: buddyID) { $0.isPinned = isPinned ? true : nil }
    }

    /// Hiding tucks the buddy away and pauses it: its schedule's slots pass
    /// without running, new messages are refused, waiting ones wait. Showing
    /// it again picks up from the next slot and starts what's waiting.
    func setHidden(buddyWithID buddyID: UUID, isHidden: Bool) {
        mutateBuddy(withID: buddyID) { buddy in
            buddy.isHidden = isHidden ? true : nil
            if !isHidden, buddy.schedule.isRepeating {
                buddy.nextScheduledRunAt = buddy.schedule.nextRunDate(after: Date(), calendar: .current)
            }
        }
        if !isHidden { drainMessageQueues() }
    }

    // MARK: - Hand-offs (buddy flows)

    enum HandOffLinkOutcome: Equatable {
        case added
        case alreadyLinked
        case wouldMakeLoop
        case tooManyLinks
        /// The answer would leave this Mac; add again with `acknowledgesLeavingThisMac`.
        case needsConfirmation(providerNames: String)
        case unknownBuddy
    }

    /// Every buddy's hand-off targets, for the flow graph.
    var handOffGraph: [UUID: [UUID]] {
        var graph: [UUID: [UUID]] = [:]
        for buddy in buddies where !buddy.handOffs.isEmpty {
            graph[buddy.id] = buddy.handOffs.map(\.targetBuddyID)
        }
        return graph
    }

    /// The providers a buddy's runs may reach (its model or runtime, and its backups).
    func possibleProviderKinds(of buddy: WispBuddy) -> Set<BuddyChatProviderKind> {
        let backups = buddy.runtimeKind == .wispLoop ? buddy.backupModels.map(\.providerKind) : []
        return Set([BuddyDelegationPolicy.effectiveProviderKind(of: buddy)] + backups)
    }

    /// Whether handing `source`'s answers to `target` sends them somewhere
    /// the source's own runs don't go.
    func handOffLeavesThisMac(from source: WispBuddy, to target: WispBuddy) -> Bool {
        let sourceProviders = possibleProviderKinds(of: source)
        let newProviders = possibleProviderKinds(of: target).subtracting(sourceProviders)
        return newProviders.contains(where: \.sendsScreenshotsOffThisMachine)
            || (!newProviders.isEmpty && sourceProviders.contains(where: \.sendsScreenshotsOffThisMachine))
    }

    @discardableResult
    func addHandOffLink(fromBuddyWithID sourceID: UUID, toBuddyWithID targetID: UUID, acknowledgesLeavingThisMac: Bool = false) -> HandOffLinkOutcome {
        guard let source = buddy(withID: sourceID), let target = buddy(withID: targetID) else { return .unknownBuddy }
        if source.handOffs.contains(where: { $0.targetBuddyID == targetID }) { return .alreadyLinked }
        guard source.handOffs.count < BuddyFlowGraph.maximumLinksPerBuddy else { return .tooManyLinks }
        if BuddyFlowGraph.wouldCreateLoop(adding: targetID, to: sourceID, links: handOffGraph) { return .wouldMakeLoop }
        let leavesThisMac = handOffLeavesThisMac(from: source, to: target)
        if leavesThisMac && !acknowledgesLeavingThisMac {
            let providerNames = possibleProviderKinds(of: target).subtracting(possibleProviderKinds(of: source))
                .map(\.displayName).sorted().joined(separator: ", ")
            return .needsConfirmation(providerNames: providerNames)
        }
        mutateBuddy(withID: sourceID) { buddy in
            buddy.handOffLinks = buddy.handOffs + [BuddyFlowLink(targetBuddyID: targetID, acknowledgesLeavingThisMac: leavesThisMac)]
        }
        return .added
    }

    func removeHandOffLink(fromBuddyWithID sourceID: UUID, toBuddyWithID targetID: UUID) {
        mutateBuddy(withID: sourceID) { buddy in
            let remaining = buddy.handOffs.filter { $0.targetBuddyID != targetID }
            buddy.handOffLinks = remaining.isEmpty ? nil : remaining
        }
    }

    /// Whether a link may be followed now: confirmed if it leaves this Mac
    /// (a model change after confirming can make one that didn't, so it's
    /// checked each time).
    func mayFollowHandOff(from sourceID: UUID, to targetID: UUID) -> Bool {
        guard let source = buddy(withID: sourceID), let target = buddy(withID: targetID),
              let link = source.handOffs.first(where: { $0.targetBuddyID == targetID }) else { return false }
        return !handOffLeavesThisMac(from: source, to: target) || link.acknowledgesLeavingThisMac
    }

    /// Starts a hand-off run: another buddy's job answer for this buddy to
    /// use. Filed like a peer's request ("From …"). Nil when it can't start.
    func startHandOffRun(ofBuddyWithID buddyID: UUID, message: String, fromBuddyNames: [String]) -> UUID? {
        guard let buddy = buddy(withID: buddyID) else { return nil }
        return startRunReturningTaskID(of: buddy, request: BuddyRunRequest(
            origin: .delegated,
            text: message,
            requesterName: BuddyFlowPolicy.senderNames(fromBuddyNames),
            extraSystemPrompt: "\n\nThis is a hand-off: another buddy's finished job, passed to you to use for your own job. "
                + "Do your job with it; you can't ask the sender anything."
        ))
    }

    func updateBackupModels(ofBuddyWithID buddyID: UUID, to newBackups: [BuddyModelChoice]) {
        mutateBuddy(withID: buddyID) { buddy in
            let cleanedBackups = BuddyFailoverPolicy.cleanedBackups(newBackups, primary: buddy.modelChoice)
            buddy.backupModelChoices = cleanedBackups.isEmpty ? nil : cleanedBackups
        }
    }

    func setNotifiesWhenFinished(buddyWithID buddyID: UUID, notifiesWhenFinished: Bool) {
        mutateBuddy(withID: buddyID) { $0.notifiesWhenFinished = notifiesWhenFinished ? nil : false }
    }

    /// Changes the buddy's job. Its thread and notes stay: the next run sees
    /// the new job in its prompt and the earlier exchanges as history.
    func updateInstruction(ofBuddyWithID buddyID: UUID, to newInstruction: String) {
        let trimmedInstruction = newInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInstruction.isEmpty else { return }
        mutateBuddy(withID: buddyID) { $0.instruction = trimmedInstruction }
    }

    /// A new buddy with the same job, schedule, model and tools, but a fresh
    /// thread and no notes — the setup is copied, not what it has learned.
    /// It doesn't run until its schedule or the user says so.
    @discardableResult
    func duplicateBuddy(withID buddyID: UUID) -> WispBuddy? {
        guard let originalBuddy = buddy(withID: buddyID) else { return nil }
        let now = Date()
        let duplicatedBuddy = WispBuddy(
            id: UUID(),
            name: BuddyListPolicy.duplicateName(of: originalBuddy.name, existingNames: buddies.map(\.name)),
            instruction: originalBuddy.instruction,
            colorIndex: nextColorIndex(),
            schedule: originalBuddy.schedule,
            createdAt: now,
            runTaskIDs: [],
            nextScheduledRunAt: originalBuddy.schedule.nextRunDate(after: now, calendar: .current),
            modelChoice: originalBuddy.modelChoice,
            toolAccess: originalBuddy.toolAccess,
            specialty: originalBuddy.specialty,
            personality: originalBuddy.personality,
            notifiesWhenFinished: originalBuddy.notifiesWhenFinished,
            // The runtime is setup and is copied; its sessions are not.
            runtime: originalBuddy.runtime,
            busyMessageMode: originalBuddy.busyMessageMode,
            backupModelChoices: originalBuddy.backupModelChoices
        )
        buddies.insert(duplicatedBuddy, at: 0)
        saveBuddies()
        return duplicatedBuddy
    }

    /// Starts the buddy's thread over: its next run has no earlier exchanges in
    /// front of it. Its notes (`BuddyMemoryStore`) stay, and every run stays in
    /// History. Stops a run in progress first so its answer doesn't land in the
    /// cleared thread.
    func clearConversation(ofBuddyWithID buddyID: UUID) {
        messageQueue.removeAll(forBuddyWithID: buddyID)
        saveMessageQueue()
        stopRun(ofBuddyWithID: buddyID)
        // Its notes outlive the conversation, so they get one last look at it first.
        BuddyMemoryReviewer.shared.reviewBeforeClearing(
            buddyID: buddyID, exchanges: BuddyThreadStore.shared.exchanges(ofBuddyWithID: buddyID)
        )
        BuddyThreadStore.shared.deleteThread(ofBuddyWithID: buddyID)
        BuddySessionStore.shared.forgetSessions(ofBuddyWithID: buddyID)
        mutateBuddy(withID: buddyID) { buddy in
            buddy.runTaskIDs = []
            buddy.isMarkedUnread = nil
            buddy.lastReadAt = Date()
        }
    }

    func deleteBuddy(withID buddyID: UUID) {
        willDeleteBuddy?()
        messageQueue.removeAll(forBuddyWithID: buddyID)
        saveMessageQueue()
        stopRun(ofBuddyWithID: buddyID)
        BuddyThreadStore.shared.deleteThread(ofBuddyWithID: buddyID)
        BuddyMemoryStore.shared.deleteMemory(ofBuddyWithID: buddyID)
        BuddyFileLibrary.shared.deleteLibrary(ofBuddyWithID: buddyID)
        BuddyComposerDraftStore().removeDrafts(ofBuddyWithID: buddyID)
        BuddyGroupStore.shared.removeBuddy(withID: buddyID)
        BuddySessionStore.shared.forgetSessions(ofBuddyWithID: buddyID)
        BuddyWorkspace.deleteFolder(ofBuddyWithID: buddyID)
        BuddyMemoryReviewer.shared.forgetBuddy(buddyID: buddyID)
        // No buddy hands its answer to one that's gone.
        for sourceBuddy in buddies where sourceBuddy.handOffs.contains(where: { $0.targetBuddyID == buddyID }) {
            removeHandOffLink(fromBuddyWithID: sourceBuddy.id, toBuddyWithID: buddyID)
        }
        buddies.removeAll { $0.id == buddyID }
        saveBuddies()
    }

    /// Runs before a buddy and its notes are deleted: the live wiring makes sure every job has its
    /// own copy of the settings first.
    var willDeleteBuddy: (() -> Void)?

    fileprivate func insertBuddyAtFront(_ buddy: WispBuddy) {
        buddies.insert(buddy, at: 0)
        saveBuddies()
    }

    private func mutateBuddy(withID buddyID: UUID, _ mutate: (inout WispBuddy) -> Void) {
        guard let buddyIndex = buddies.firstIndex(where: { $0.id == buddyID }) else { return }
        mutate(&buddies[buddyIndex])
        saveBuddies()
    }

    /// The least-used palette colour, so a handful of buddies all look different.
    func nextColorIndex() -> Int {
        let paletteCount = BuddyAppearance.paletteCount
        let usageCountByColorIndex = Dictionary(grouping: buddies, by: { $0.colorIndex % paletteCount })
            .mapValues(\.count)
        return (0..<paletteCount).min { firstColorIndex, secondColorIndex in
            (usageCountByColorIndex[firstColorIndex] ?? 0, firstColorIndex)
                < (usageCountByColorIndex[secondColorIndex] ?? 0, secondColorIndex)
        } ?? 0
    }

    // MARK: - Persistence

    private func loadBuddies() -> [WispBuddy] {
        guard let fileData = try? Data(contentsOf: buddiesFileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([WispBuddy].self, from: fileData)) ?? []
    }

    private func loadMessageQueue() -> BuddyMessageQueue {
        guard let fileData = try? Data(contentsOf: messageQueueFileURL) else { return BuddyMessageQueue() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(BuddyMessageQueue.self, from: fileData)) ?? BuddyMessageQueue()
    }

    /// Owner-only: queued messages are the user's words to a buddy.
    private func saveMessageQueue() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let fileData = try? encoder.encode(messageQueue) else { return }
        try? FileManager.default.createDirectory(
            at: messageQueueFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? fileData.write(to: messageQueueFileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: messageQueueFileURL.path)
    }

    private func saveBuddies() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let fileData = try? encoder.encode(buddies) else { return }
        try? FileManager.default.createDirectory(
            at: buddiesFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? fileData.write(to: buddiesFileURL, options: .atomic)
    }
}

// MARK: - Starter buddies, greeting

extension BuddyStore {
    static let startersSeededUserDefaultsKey = "wisp.buddies.startersSeeded"

    static let additionalStartersSeededUserDefaultsKey = "wisp.buddies.additionalStartersSeeded.v1"

    static let coworkStarterSeededUserDefaultsKey = "wisp.buddies.coworkStarterSeeded.v1"

    /// What the Cowork starter may use: the browser group (Chrome tabs, the
    /// dedicated-tab agent), the screen group (window layout, screen reading)
    /// and cua-driver, which clicks and types in native apps. cua-driver does
    /// nothing until it is installed, and every action it takes asks first
    /// (`ToolCallSafety`), so this widens reach, not what happens unasked.
    static var coworkToolAccess: BuddyToolAccess {
        BuddyToolAccess(allowedGroupIDs: [
            BuddyToolGroup.browser.rawValue,
            BuddyToolGroup.screen.rawValue,
            BuddyToolAccessPolicy.groupID(forServerNamed: "cua-driver"),
        ])
    }

    /// Adds the starter buddies once (Planner, Briefer, Focus; then Inbox, Writer, Researcher under a second flag so existing users get them too). The flag is set the first
    /// time this runs, so a starter the user deletes stays deleted. Inserts without
    /// running anything: `createBuddy` runs a one-off buddy straight away, which a
    /// starter must never do on first launch.
    func ensureStarterBuddies(userDefaults: UserDefaults = .standard) {
        if !userDefaults.bool(forKey: Self.startersSeededUserDefaultsKey) {
            userDefaults.set(true, forKey: Self.startersSeededUserDefaultsKey)
            insertStarterBuddies(StarterBuddyDefinition.all)
        }
        if !userDefaults.bool(forKey: Self.additionalStartersSeededUserDefaultsKey) {
            userDefaults.set(true, forKey: Self.additionalStartersSeededUserDefaultsKey)
            insertStarterBuddies(StarterBuddyDefinition.additional)
        }
        if !userDefaults.bool(forKey: Self.coworkStarterSeededUserDefaultsKey) {
            userDefaults.set(true, forKey: Self.coworkStarterSeededUserDefaultsKey)
            insertStarterBuddies(StarterBuddyDefinition.cowork)
        }
    }

    private func insertStarterBuddies(_ starterDefinitions: [StarterBuddyDefinition]) {
        let now = Date()
        for starterDefinition in starterDefinitions where buddy(withID: starterDefinition.id) == nil {
            let starterBuddy = WispBuddy(
                id: starterDefinition.id,
                name: BuddyNameGenerator.uniqueName(starterDefinition.name, avoiding: buddies.map(\.name)),
                instruction: starterDefinition.jobInstruction,
                colorIndex: starterDefinition.colorIndex,
                schedule: .once,
                createdAt: now,
                runTaskIDs: [],
                nextScheduledRunAt: nil,
                toolAccess: starterDefinition.kind == .cowork ? Self.coworkToolAccess : starterDefinition.specialty.toolAccess,
                specialty: starterDefinition.specialty,
                personality: starterDefinition.defaultPersonality,
                starterKind: starterDefinition.kind,
                // Nothing has been read or run yet, so a starter isn't "news".
                lastReadAt: now
            )
            insertBuddyWithoutRunning(starterBuddy)
        }
    }

    /// Adds `buddy` to the list as it is. Unlike `createBuddy` it never starts a
    /// run, even for a one-off buddy.
    func insertBuddyWithoutRunning(_ buddy: WispBuddy) {
        guard self.buddy(withID: buddy.id) == nil else { return }
        insertBuddyAtFront(buddy)
    }

    /// The buddy who greets the user today: stable all day, different tomorrow,
    /// the Briefer favoured. Nil with no buddies.
    func dayBuddy(on date: Date, calendar: Calendar = .current) -> WispBuddy? {
        guard !WispBuddiesPreference.isHiddenNow else { return nil }
        let dayBuddyID = BuddyGreetingPolicy.dayBuddyID(
            candidateBuddyIDs: buddies.map(\.id),
            preferredBuddyID: StarterBuddyDefinition.brieferBuddyID,
            dayKey: ChecklistStreakPolicy.dayKey(for: date, calendar: calendar)
        )
        return dayBuddyID.flatMap { buddy(withID: $0) }
    }

    /// "Morning. No rush, we'll get through it." in the buddy's personality.
    static func greetingLine(for buddy: WispBuddy, hour: Int) -> String {
        BuddyGreetingPolicy.greetingLine(for: buddy.personality, buddyName: buddy.name, hour: hour)
    }
}
