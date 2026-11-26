import Foundation
import SQLite3

// MARK: - Data Models

enum PetActivityState: Equatable {
    case disconnected
    case idle
    case thinking
    case toolRunning(String)
    case streaming
    case done

    var label: String {
        switch self {
        case .disconnected: return "未连接 OpenBot"
        case .idle: return "安静待机中"
        case .thinking: return "深度思考中"
        case .toolRunning(let name): return name
        case .streaming: return "回复生成中"
        case .done: return "刚刚完成"
        }
    }

    var shortBadge: String {
        switch self {
        case .disconnected: return "离线"
        case .idle: return "待机"
        case .thinking: return "思考"
        case .toolRunning: return "执行"
        case .streaming: return "输出"
        case .done: return "完成"
        }
    }

    var isActive: Bool {
        switch self {
        case .thinking, .toolRunning, .streaming: return true
        default: return false
        }
    }
}

struct AgentInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let threadId: String
    let model: String
    let effort: String
    let updatedAt: String
}

enum StepKind: String, Equatable {
    case thinking
    case tool
    case note
    case answer
}

enum StepStatus: Equatable {
    case running
    case completed
}

struct LiveStep: Identifiable, Equatable {
    let id: String
    let kind: StepKind
    let title: String
    let detail: String
    let status: StepStatus
    let startedAt: Date
    let endedAt: Date?
    let charCount: Int
    let outputTokens: Int?

    var durationSec: Double {
        let end = endedAt ?? Date()
        return max(0, end.timeIntervalSince(startedAt))
    }
}

struct OpenBotSnapshot: Equatable {
    var connected: Bool = false
    var state: PetActivityState = .disconnected
    var activeAgentId: String = ""
    var activeAgentName: String = "楪祈"
    var modelDisplayName: String = "—"
    var effortDisplayName: String = ""
    var providerName: String = ""
    var activeTurnId: String? = nil
    var turnStartedAt: Date? = nil
    var elapsedSec: Double = 0

    // Speed metrics
    var liveCharsPerSec: Double = 0
    var liveTokensPerSec: Double = 0
    var isExactTokenSpeed: Bool = false
    var peakTokensPerSec: Double = 0
    var turnOutputChars: Int = 0
    var turnOutputTokens: Int = 0
    var turnInputTokens: Int = 0
    var todayTotalTokens: Int = 0
    var todayTurnsCount: Int = 0
    var speedHistory: [Double] = Array(repeating: 0, count: 28)

    // Steps & preview
    var steps: [LiveStep] = []
    var liveThoughtExcerpt: String = ""
    var liveAnswerExcerpt: String = ""
    var lastCompletedSummary: String = ""
    var agents: [AgentInfo] = []
    var lastUpdatedAt: Date = Date()
}

// MARK: - Helpers

enum OpenBotFormatters {
    static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseDate(_ str: String?) -> Date? {
        guard let str = str, !str.isEmpty else { return nil }
        return isoFractional.date(from: str) ?? isoPlain.date(from: str)
    }

    static func friendlyModel(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("gemini-4-neon") { return "Gemini 4 Neon" }
        if lower.contains("gemini-4-carbon") { return "Gemini 4 Carbon" }
        if lower.contains("gemini-4-hydrogen") { return "Gemini 4 Hydrogen" }
        if lower.contains("gemini-3") { return raw.replacingOccurrences(of: "-", with: " ").capitalized }
        if lower.contains("claude") {
            return raw
                .replacingOccurrences(of: "claude-", with: "Claude ")
                .replacingOccurrences(of: "-", with: " ")
        }
        if lower.contains("gpt-") { return raw.uppercased() }
        return raw.isEmpty ? "—" : raw
    }

    static func friendlyEffort(_ raw: String) -> String {
        switch raw.lowercased() {
        case "xhigh": return "超高思考"
        case "high": return "高思考"
        case "medium": return "中思考"
        case "low": return "低思考"
        case "none", "minimal", "": return ""
        default: return raw
        }
    }

    static func friendlyToolName(_ raw: String) -> String {
        let n = raw.lowercased()
        if n == "run_command" || n.contains("run_checks") { return "执行终端命令" }
        if n == "read_file" || n.contains("read_slices") || n.contains("quick_outline") { return "读取文件内容" }
        if n == "edit_file" || n.contains("apply_edits") { return "修改代码文件" }
        if n == "write_file" { return "写入新文件" }
        if n == "search_web" { return "搜索网页资料" }
        if n.contains("batch_search") { return "检索本地项目" }
        if n.contains("browser") { return "操作内置浏览器" }
        if n.contains("computer_use") { return "操控电脑桌面" }
        if n.contains("apple-apps") { return "调用系统应用" }
        if n.contains("memor") { return "读取/保存记忆" }
        if n.contains("invoke_subagent") { return "协作子代理处理" }
        if n.contains("update_steps") { return "更新任务进度" }
        if n.contains("attach_files") { return "整理附件文件" }
        if n.contains("react_to_user") { return "回应消息情绪" }
        if n.contains("history") { return "查阅历史记录" }
        if n.contains("routine") { return "管理定时任务" }
        if n.contains("ask_user") || n.contains("ask_ui") { return "等待你的确认" }
        if n.contains("tool_call") { return "调用扩展工具" }
        if n.contains("tool_describe") || n.contains("tool_search") { return "查找可用工具" }
        return "工具: \(raw)"
    }

    static func friendlyTraceToolText(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("Searching") { return "搜索网页资料" }
        if s.contains("Coordinating") { return "处理互动/协作" }
        if s.contains("Gathering") { return "读取与收集信息" }
        if s.contains("Running") || s.contains("command") { return "执行终端命令" }
        if s.contains("Editing") || s.contains("Writing") { return "编写与修改文件" }
        if s.contains("Browsing") { return "浏览网页" }
        return s.isEmpty ? "执行工具操作" : s
    }

    /// Estimate token count for mixed CJK + ASCII text accurately
    static func estimateTokens(_ text: String) -> Double {
        guard !text.isEmpty else { return 0 }
        var cjkCount = 0
        var asciiCount = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x4E00 && scalar.value <= 0x9FFF ||
               scalar.value >= 0x3000 && scalar.value <= 0x30FF {
                cjkCount += 1
            } else {
                asciiCount += 1
            }
        }
        return Double(cjkCount) * 0.72 + Double(asciiCount) / 3.6
    }

    static func cleanExcerpt(_ raw: String, maxChars: Int = 90) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
        guard !lines.isEmpty else { return "" }
        // Prefer the latest meaningful sentence/line so user sees live progress
        let candidate = lines.last ?? lines[0]
        let cleaned = candidate
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        if cleaned.count <= maxChars { return cleaned }
        let idx = cleaned.index(cleaned.startIndex, offsetBy: maxChars)
        return String(cleaned[..<idx]) + "…"
    }

    static func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000.0) }
        if n >= 10_000 { return String(format: "%.1f万", Double(n) / 10_000.0) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000.0) }
        return "\(n)"
    }
}

// MARK: - Speed Tracker

private final class SpeedTracker {
    struct Sample {
        let time: Date
        let deltaChars: Double
        let deltaTokens: Double
    }

    private var currentTurnId: String?
    private var messageCharMap: [String: Int] = [:]
    private var messageStartMap: [String: Date] = [:]
    private var samples: [Sample] = []
    private var smoothedCharsPerSec: Double = 0
    private var smoothedTokensPerSec: Double = 0
    private var peakTokSec: Double = 0
    private var exactTokSec: Double? = nil
    private var lastActivityTime: Date = .distantPast
    private var history: [Double] = Array(repeating: 0, count: 28)
    private var lastHistoryPush: Date = .distantPast

    func reset(turnId: String?) {
        guard turnId != currentTurnId else { return }
        currentTurnId = turnId
        messageCharMap.removeAll()
        messageStartMap.removeAll()
        samples.removeAll()
        smoothedCharsPerSec = 0
        smoothedTokensPerSec = 0
        peakTokSec = 0
        exactTokSec = nil
        lastActivityTime = Date()
    }

    func observeMessage(id: String, text: String, createdAt: Date, eventTime: Date) {
        let newCount = text.count
        if messageStartMap[id] == nil {
            messageStartMap[id] = createdAt
        }
        let prevCount = messageCharMap[id] ?? 0
        if newCount > prevCount {
            let deltaStr = String(text.suffix(newCount - prevCount))
            let dChars = Double(newCount - prevCount)
            let dToks = OpenBotFormatters.estimateTokens(deltaStr)
            messageCharMap[id] = newCount
            samples.append(Sample(time: eventTime, deltaChars: dChars, deltaTokens: dToks))
            lastActivityTime = Date()
        }
    }

    func observeExactStepRate(outputTokens: Int, durationSec: Double) {
        guard outputTokens > 0, durationSec >= 0.3 else { return }
        let rate = Double(outputTokens) / durationSec
        let clamped = min(rate, 450.0)
        if let prev = exactTokSec {
            exactTokSec = prev * 0.35 + clamped * 0.65
        } else {
            exactTokSec = clamped
        }
        peakTokSec = max(peakTokSec, exactTokSec ?? 0)
        lastActivityTime = Date()
    }

    func tick(isActive: Bool, turnElapsedSec: Double, totalTurnChars: Int, totalTurnExactTokens: Int) -> (charsPerSec: Double, tokensPerSec: Double, isExact: Bool, peak: Double, history: [Double]) {
        let now = Date()
        // Keep sliding window of last 9 seconds (handles OpenBot 1-4s delta flush cadence smoothly)
        let windowSec: Double = 9.0
        samples.removeAll { now.timeIntervalSince($0.time) > windowSec }

        var rawCharRate: Double = 0
        var rawTokRate: Double = 0
        var usedExact = false

        if !samples.isEmpty {
            let sumChars = samples.reduce(0.0) { $0 + $1.deltaChars }
            let sumToks = samples.reduce(0.0) { $0 + $1.deltaTokens }
            let oldest = samples.first!.time
            let newest = samples.last!.time
            // Use actual active span, padded to at least 1.6s so a single flush burst doesn't spike artificially
            let span = max(1.6, min(windowSec, max(now.timeIntervalSince(oldest), newest.timeIntervalSince(oldest) + 0.8)))
            rawCharRate = sumChars / span
            rawTokRate = sumToks / span
        }

        if let exact = exactTokSec, isActive, now.timeIntervalSince(lastActivityTime) < 12.0 {
            // Blend exact token rate from Antigravity transcript with live streaming rate
            if rawTokRate > 0.5 {
                rawTokRate = rawTokRate * 0.4 + exact * 0.6
            } else {
                rawTokRate = exact
            }
            usedExact = true
        } else if !isActive && turnElapsedSec > 0.3 {
            // Completed turn average speed
            if totalTurnExactTokens > 0 {
                rawTokRate = Double(totalTurnExactTokens) / turnElapsedSec
                rawCharRate = Double(totalTurnChars) / turnElapsedSec
                usedExact = true
            } else if totalTurnChars > 0 {
                rawCharRate = Double(totalTurnChars) / turnElapsedSec
                rawTokRate = rawCharRate * 0.52
            }
        }

        if isActive {
            let idleGap = now.timeIntervalSince(lastActivityTime)
            if idleGap > 5.0 {
                // Gentle decay while waiting between tool calls / thinking pauses
                smoothedCharsPerSec *= 0.88
                smoothedTokensPerSec *= 0.88
            } else {
                let alpha = rawTokRate > smoothedTokensPerSec ? 0.38 : 0.22
                smoothedCharsPerSec = smoothedCharsPerSec * (1 - alpha) + rawCharRate * alpha
                smoothedTokensPerSec = smoothedTokensPerSec * (1 - alpha) + rawTokRate * alpha
            }
            peakTokSec = max(peakTokSec, smoothedTokensPerSec)
        } else {
            // Show final average cleanly
            smoothedCharsPerSec = rawCharRate
            smoothedTokensPerSec = rawTokRate
        }

        if now.timeIntervalSince(lastHistoryPush) >= 0.45 {
            lastHistoryPush = now
            history.removeFirst()
            history.append(isActive ? smoothedTokensPerSec : 0)
        }

        return (
            charsPerSec: max(0, smoothedCharsPerSec),
            tokensPerSec: max(0, smoothedTokensPerSec),
            isExact: usedExact,
            peak: peakTokSec,
            history: history
        )
    }
}

// MARK: - OpenBot Read-Only Monitor

final class OpenBotMonitor: ObservableObject {
    @Published private(set) var snapshot = OpenBotSnapshot()

    /// nil means auto-follow whichever agent is currently running/most recent
    var targetAgentId: String? = nil {
        didSet { pollNow() }
    }

    private let openBotSupportDir: URL
    private let dbURL: URL
    private let runMarkerURL: URL
    private let brainBaseURL: URL

    private var db: OpaquePointer?
    private let workerQueue = DispatchQueue(label: "com.openbotpet.monitor", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private let speedTracker = SpeedTracker()

    private var lastCompletedTurnId: String?
    private var lastCompletedAt: Date = .distantPast
    private var lastSeenTranscriptSize: UInt64 = 0
    private var cachedTranscriptPath: String = ""
    private var cachedTranscriptSteps: [TranscriptStep] = []
    private var cachedAgents: [AgentInfo] = []
    private var lastAgentsFetch: Date = .distantPast
    private var cachedTodayTokens: Int = 0
    private var cachedTodayTurns: Int = 0
    private var lastUsageFetch: Date = .distantPast
    private var lastUsageAgentId: String = ""
    private var lastWalSignature: String = ""
    private var lastFullPoll: Date = .distantPast
    private var lastSnapshot: OpenBotSnapshot = OpenBotSnapshot()

    private struct TranscriptStep {
        let stepIndex: Int
        let type: String
        let createdAt: Date
        let model: String?
        let outputTokens: Int?
        let inputTokens: Int?
        let cacheReadTokens: Int?
        let thinking: String?
        let toolNames: [String]
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.openBotSupportDir = home.appendingPathComponent("Library/Application Support/OpenBot", isDirectory: true)
        self.dbURL = openBotSupportDir.appendingPathComponent("openbot.db")
        self.runMarkerURL = openBotSupportDir.appendingPathComponent("openbot-run-marker-v1.json")
        self.brainBaseURL = home.appendingPathComponent(".gemini/antigravity-acp/brain", isDirectory: true)
    }

    deinit {
        stop()
    }

    func start() {
        workerQueue.async { [weak self] in
            guard let self = self else { return }
            self.openDatabaseIfNeeded()
            self.pollOnce()
            let t = DispatchSource.makeTimerSource(queue: self.workerQueue)
            t.schedule(deadline: .now() + 0.35, repeating: 0.35, leeway: .milliseconds(60))
            t.setEventHandler { [weak self] in
                self?.pollOnce()
            }
            t.resume()
            self.timer = t
        }
    }

    func stop() {
        workerQueue.sync {
            timer?.cancel()
            timer = nil
            closeDatabase()
        }
    }

    func pollNow() {
        workerQueue.async { [weak self] in
            self?.pollOnce()
        }
    }

    // MARK: - SQLite Read-Only Lifecycle

    private func openDatabaseIfNeeded() {
        guard db == nil else { return }
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if sqlite3_open_v2(dbURL.path, &handle, flags, nil) == SQLITE_OK, let h = handle {
            sqlite3_exec(h, "PRAGMA query_only = ON; PRAGMA busy_timeout = 120;", nil, nil, nil)
            self.db = h
        } else if let h = handle {
            sqlite3_close(h)
        }
    }

    private func closeDatabase() {
        if let h = db {
            sqlite3_close(h)
            db = nil
        }
    }

    private func queryRows(_ sql: String, binds: [String] = []) -> [[String?]] {
        guard let db = db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return []
        }
        defer { sqlite3_finalize(s) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, val) in binds.enumerated() {
            sqlite3_bind_text(s, Int32(idx + 1), val, -1, SQLITE_TRANSIENT)
        }

        var rows: [[String?]] = []
        let colCount = Int(sqlite3_column_count(s))
        while sqlite3_step(s) == SQLITE_ROW {
            var row: [String?] = []
            row.reserveCapacity(colCount)
            for c in 0..<colCount {
                if let ptr = sqlite3_column_text(s, Int32(c)) {
                    row.append(String(cString: ptr))
                } else {
                    row.append(nil)
                }
            }
            rows.append(row)
        }
        return rows
    }

    // MARK: - Core Poll

    private func checkOpenBotRunning() -> Bool {
        guard let data = try? Data(contentsOf: runMarkerURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return FileManager.default.fileExists(atPath: dbURL.path)
        }
        let state = obj["state"] as? String ?? ""
        if state != "running" { return false }
        if let hbMs = obj["heartbeatAt"] as? Double {
            let age = Date().timeIntervalSince1970 - (hbMs / 1000.0)
            return age < 120.0
        }
        return true
    }

    private func walSignature() -> String {
        let fm = FileManager.default
        let walPath = dbURL.path + "-wal"
        let dbAttr = try? fm.attributesOfItem(atPath: dbURL.path)
        let walAttr = try? fm.attributesOfItem(atPath: walPath)
        let s1 = (dbAttr?[.size] as? UInt64) ?? 0
        let m1 = (dbAttr?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let s2 = (walAttr?[.size] as? UInt64) ?? 0
        let m2 = (walAttr?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(s1):\(Int(m1 * 10)):\(s2):\(Int(m2 * 10))"
    }

    private func pollOnce() {
        openDatabaseIfNeeded()
        let now = Date()

        // Fast idle short-circuit: if idle and WAL hasn't changed, skip DB queries for up to 2.5s
        let sig = walSignature()
        let wasActive = lastSnapshot.state.isActive || lastSnapshot.state == .done
        if !wasActive && sig == lastWalSignature && now.timeIntervalSince(lastFullPoll) < 2.5 && db != nil {
            return
        }
        lastWalSignature = sig
        lastFullPoll = now

        var next = OpenBotSnapshot()
        next.lastUpdatedAt = now

        let isRunning = checkOpenBotRunning()
        guard db != nil else {
            next.connected = false
            next.state = .disconnected
            publish(next)
            return
        }
        next.connected = isRunning

        // 1. Load agents (cached for 5 seconds)
        if cachedAgents.isEmpty || now.timeIntervalSince(lastAgentsFetch) >= 5.0 {
            let agentRows = queryRows("SELECT agent_id, thread_id, model, updated_at, agent_json FROM projection_agents ORDER BY sort_order ASC")
            var agents: [AgentInfo] = []
            for r in agentRows {
                let aid = r[0] ?? ""
                let tid = r[1] ?? "openbot-thread-\(aid)"
                let model = r[2] ?? ""
                let updatedAt = r[3] ?? ""
                var name = aid
                var effort = ""
                if let jsonStr = r[4], let d = jsonStr.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    name = (obj["name"] as? String) ?? aid
                    effort = (obj["reasoningEffort"] as? String) ?? ""
                }
                agents.append(AgentInfo(id: aid, name: name, threadId: tid, model: model, effort: effort, updatedAt: updatedAt))
            }
            cachedAgents = agents
            lastAgentsFetch = now
        }
        let agents = cachedAgents
        next.agents = agents

        // 2. Pick agent to track
        let chosenAgent: AgentInfo? = {
            if let pinned = targetAgentId, let match = agents.first(where: { $0.id == pinned }) {
                return match
            }
            // Auto-follow mode: prefer any agent with a currently running turn
            let runningTurns = queryRows("SELECT thread_id FROM projection_turns WHERE status = 'running' ORDER BY started_at DESC LIMIT 1")
            if let runningTid = runningTurns.first?[0],
               let runningAgent = agents.first(where: { $0.threadId == runningTid }) {
                return runningAgent
            }
            // Otherwise prefer most recently updated agent
            return agents.sorted(by: { $0.updatedAt > $1.updatedAt }).first
        }()

        guard let agent = chosenAgent else {
            next.state = isRunning ? .idle : .disconnected
            publish(next)
            return
        }

        next.activeAgentId = agent.id
        next.activeAgentName = agent.name
        next.modelDisplayName = OpenBotFormatters.friendlyModel(agent.model)
        next.effortDisplayName = OpenBotFormatters.friendlyEffort(agent.effort)

        // 3. Load active provider session for model/effort/external_session_id
        var externalSessionId: String? = nil
        let sessRows = queryRows(
            "SELECT provider, external_session_id, model, effort FROM projection_provider_sessions WHERE thread_id = ? AND state = 'active' ORDER BY updated_at DESC LIMIT 1",
            binds: [agent.threadId]
        )
        if let sr = sessRows.first {
            next.providerName = sr[0] ?? ""
            externalSessionId = sr[1]
            if let m = sr[2], !m.isEmpty { next.modelDisplayName = OpenBotFormatters.friendlyModel(m) }
            if let e = sr[3], !e.isEmpty { next.effortDisplayName = OpenBotFormatters.friendlyEffort(e) }
        }

        // 4. Load latest turn (prefer running, else most recent completed)
        let turnRows = queryRows(
            "SELECT turn_id, status, started_at, completed_at FROM projection_turns WHERE thread_id = ? ORDER BY CASE WHEN status = 'running' THEN 0 ELSE 1 END, started_at DESC LIMIT 1",
            binds: [agent.threadId]
        )
        let turnId = turnRows.first?[0]
        let turnStatus = turnRows.first?[1] ?? "completed"
        let turnStart = OpenBotFormatters.parseDate(turnRows.first?[2])
        let turnEnd = OpenBotFormatters.parseDate(turnRows.first?[3])
        let isTurnRunning = (turnStatus == "running")

        next.activeTurnId = turnId
        next.turnStartedAt = turnStart

        if let tid = turnId {
            speedTracker.reset(turnId: tid)
        }

        if let start = turnStart {
            if isTurnRunning {
                next.elapsedSec = max(0, Date().timeIntervalSince(start))
            } else if let end = turnEnd {
                next.elapsedSec = max(0, end.timeIntervalSince(start))
            }
        }

        // 5. Load messages of current/latest turn
        var steps: [LiveStep] = []
        var totalTurnChars = 0
        var streamingIsThought = false
        var streamingIsAnswer = false
        var latestThoughtExcerpt = ""
        var latestAnswerExcerpt = ""
        var traceTokens = 0
        var traceSteps: [LiveStep] = []

        if let tid = turnId {
            let msgRows = queryRows(
                "SELECT message_id, author, status, item_type, created_at, message_json FROM projection_thread_messages WHERE thread_id = ? AND turn_id = ? AND author = 'assistant' ORDER BY ordinal ASC",
                binds: [agent.threadId, tid]
            )

            // Also inspect latest delta events for exact streaming timestamps
            let eventRows = queryRows(
                "SELECT occurred_at, payload_json FROM orchestration_events WHERE aggregate_id = ? AND event_type = 'response.delta-flushed' ORDER BY sequence DESC LIMIT 20",
                binds: [agent.threadId]
            )
            var latestEventTimeByMsg: [String: Date] = [:]
            for er in eventRows {
                guard let ts = OpenBotFormatters.parseDate(er[0]),
                      let pj = er[1], let pd = pj.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: pd) as? [String: Any],
                      let detail = obj["detail"] as? [String: Any],
                      let mid = detail["messageId"] as? String else { continue }
                if latestEventTimeByMsg[mid] == nil {
                    latestEventTimeByMsg[mid] = ts
                }
            }

            var thoughtIndex = 0
            for mr in msgRows {
                let mid = mr[0] ?? ""
                let statusStr = mr[2] ?? "completed"
                let itemType = mr[3] ?? ""
                let createdAt = OpenBotFormatters.parseDate(mr[4]) ?? (turnStart ?? Date())
                guard let mjson = mr[5], let md = mjson.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: md) as? [String: Any] else { continue }

                let text = (obj["text"] as? String) ?? ""
                let isStreaming = (statusStr == "streaming")
                let isThoughtMsg = mid.contains(":thought")
                let isFinalAnswer = (itemType == "final_answer")
                let eventTime = latestEventTimeByMsg[mid] ?? Date()

                if !text.isEmpty {
                    totalTurnChars += text.count
                    speedTracker.observeMessage(id: mid, text: text, createdAt: createdAt, eventTime: eventTime)
                }

                if isThoughtMsg {
                    thoughtIndex += 1
                    let excerpt = OpenBotFormatters.cleanExcerpt(text, maxChars: 72)
                    if !excerpt.isEmpty { latestThoughtExcerpt = excerpt }
                    if isStreaming { streamingIsThought = true }
                    steps.append(LiveStep(
                        id: mid,
                        kind: .thinking,
                        title: thoughtIndex == 1 ? "深度思考" : "深度思考 #\(thoughtIndex)",
                        detail: excerpt.isEmpty ? "正在推演思路…" : excerpt,
                        status: isStreaming ? .running : .completed,
                        startedAt: createdAt,
                        endedAt: isStreaming ? nil : (latestEventTimeByMsg[mid] ?? createdAt.addingTimeInterval(1.0)),
                        charCount: text.count,
                        outputTokens: nil
                    ))
                } else if isFinalAnswer {
                    let excerpt = OpenBotFormatters.cleanExcerpt(text, maxChars: 72)
                    if !excerpt.isEmpty { latestAnswerExcerpt = excerpt }
                    if isStreaming { streamingIsAnswer = true }
                    steps.append(LiveStep(
                        id: mid,
                        kind: .answer,
                        title: isStreaming ? "正在生成回复" : "已生成回复",
                        detail: excerpt.isEmpty ? "正在组织语言…" : excerpt,
                        status: isStreaming ? .running : .completed,
                        startedAt: createdAt,
                        endedAt: isStreaming ? nil : (turnEnd ?? Date()),
                        charCount: text.count,
                        outputTokens: nil
                    ))

                    // Parse final trace if present
                    if let trace = obj["trace"] as? [String: Any] {
                        if let t = trace["tokens"] as? Int { traceTokens = t }
                        if let tSteps = trace["steps"] as? [[String: Any]] {
                            for tsObj in tSteps {
                                let sid = (tsObj["id"] as? String) ?? UUID().uuidString
                                let kindStr = (tsObj["kind"] as? String) ?? ""
                                guard kindStr == "tool" else { continue }
                                let sStart = OpenBotFormatters.parseDate(tsObj["startedAt"] as? String) ?? createdAt
                                let sEnd = OpenBotFormatters.parseDate(tsObj["endedAt"] as? String)
                                let txt = OpenBotFormatters.friendlyTraceToolText((tsObj["text"] as? String) ?? "")
                                traceSteps.append(LiveStep(
                                    id: "trace:\(sid)",
                                    kind: .tool,
                                    title: txt,
                                    detail: "工具调用完成",
                                    status: .completed,
                                    startedAt: sStart,
                                    endedAt: sEnd ?? sStart,
                                    charCount: 0,
                                    outputTokens: nil
                                ))
                            }
                        }
                    }
                } else if itemType == "commentary" {
                    let excerpt = OpenBotFormatters.cleanExcerpt(text, maxChars: 72)
                    if !excerpt.isEmpty { latestAnswerExcerpt = excerpt }
                    if isStreaming { streamingIsAnswer = true }
                    steps.append(LiveStep(
                        id: mid,
                        kind: .note,
                        title: "进度播报",
                        detail: excerpt,
                        status: isStreaming ? .running : .completed,
                        startedAt: createdAt,
                        endedAt: isStreaming ? nil : (latestEventTimeByMsg[mid] ?? createdAt.addingTimeInterval(0.6)),
                        charCount: text.count,
                        outputTokens: nil
                    ))
                }
            }
        }

        // 6. Enrich with Antigravity transcript.jsonl (real-time tool calls + exact output tokens!)
        var activeToolName: String? = nil
        var turnExactOutTokens = 0
        var turnExactInTokens = 0
        let latestMessageStart = steps.map { $0.startedAt }.max() ?? .distantPast

        if next.providerName == "antigravity", let extId = externalSessionId, !extId.isEmpty, let start = turnStart {
            let tSteps = loadTranscriptSteps(sessionId: extId)
            let relevant = tSteps.filter { $0.createdAt >= start.addingTimeInterval(-3.0) }
            var prevStepTime = start
            for ts in relevant {
                if let outTok = ts.outputTokens {
                    turnExactOutTokens += outTok
                    let dt = max(0.5, ts.createdAt.timeIntervalSince(prevStepTime))
                    if isTurnRunning && Date().timeIntervalSince(ts.createdAt) < 25.0 {
                        speedTracker.observeExactStepRate(outputTokens: outTok, durationSec: dt)
                    }
                }
                if let inTok = ts.inputTokens {
                    turnExactInTokens = max(turnExactInTokens, inTok + (ts.cacheReadTokens ?? 0))
                }
                if !ts.toolNames.isEmpty {
                    // Deduplicate friendly tool names cleanly (e.g. ["操控电脑桌面", "操控电脑桌面"] -> "操控电脑桌面 ×2")
                    var counts: [String: Int] = [:]
                    var order: [String] = []
                    for rawTool in ts.toolNames {
                        let friendly = OpenBotFormatters.friendlyToolName(rawTool)
                        if counts[friendly] == nil { order.append(friendly) }
                        counts[friendly, default: 0] += 1
                    }
                    let joined = order.map { name -> String in
                        let c = counts[name] ?? 1
                        return c > 1 ? "\(name) ×\(c)" : name
                    }.joined(separator: " · ")

                    let isLastStep = (ts.stepIndex == relevant.last?.stepIndex)
                    let newerThoughtStarted = latestMessageStart > ts.createdAt.addingTimeInterval(1.2)
                    let stillExecutingTool = isTurnRunning && isLastStep && !streamingIsThought && !streamingIsAnswer && !newerThoughtStarted
                    if stillExecutingTool {
                        activeToolName = joined
                    }
                    steps.append(LiveStep(
                        id: "tx:\(ts.stepIndex)",
                        kind: .tool,
                        title: joined,
                        detail: ts.toolNames.joined(separator: ", "),
                        status: stillExecutingTool ? .running : .completed,
                        startedAt: ts.createdAt,
                        endedAt: stillExecutingTool ? nil : ts.createdAt.addingTimeInterval(1.0),
                        charCount: 0,
                        outputTokens: ts.outputTokens
                    ))
                }
                prevStepTime = ts.createdAt
            }
        } else if !traceSteps.isEmpty {
            steps.append(contentsOf: traceSteps)
        }

        // Sort timeline chronologically
        steps.sort { $0.startedAt < $1.startedAt }

        // 7. Query today's usage records for this agent (cached for 12s)
        if lastUsageAgentId != agent.id || now.timeIntervalSince(lastUsageFetch) >= 12.0 {
            let startOfDayISO = Self.todayStartUTCString()
            let usageRows = queryRows(
                "SELECT tokens_json FROM agent_usage_records WHERE agent_id = ? AND occurred_at >= ?",
                binds: [agent.id, startOfDayISO]
            )
            var todayTokens = 0
            for ur in usageRows {
                guard let tj = ur[0], let td = tj.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: td) as? [String: Any] else { continue }
                let uncached = obj["uncachedInput"] as? Int ?? 0
                let cached = obj["cachedInput"] as? Int ?? 0
                let create = obj["cacheCreation"] as? Int ?? 0
                let out = obj["output"] as? Int ?? 0
                todayTokens += uncached + cached + create + out
            }
            cachedTodayTokens = todayTokens
            cachedTodayTurns = usageRows.count
            lastUsageFetch = now
            lastUsageAgentId = agent.id
        }
        next.todayTotalTokens = cachedTodayTokens
        next.todayTurnsCount = cachedTodayTurns

        // Also check latest usage record for this turn if exact tokens are still 0
        if turnExactOutTokens == 0, let tid = turnId {
            let tUsage = queryRows(
                "SELECT tokens_json FROM agent_usage_records WHERE agent_id = ? AND turn_id = ?",
                binds: [agent.id, tid]
            )
            for row in tUsage {
                guard let tj = row[0], let td = tj.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: td) as? [String: Any] else { continue }
                turnExactOutTokens += obj["output"] as? Int ?? 0
                turnExactInTokens = max(turnExactInTokens, (obj["uncachedInput"] as? Int ?? 0) + (obj["cachedInput"] as? Int ?? 0))
            }
        }

        // 8. Determine high-level PetActivityState
        if !isRunning {
            next.state = .disconnected
        } else if isTurnRunning {
            if let tool = activeToolName {
                next.state = .toolRunning(tool)
            } else if streamingIsAnswer {
                next.state = .streaming
            } else {
                next.state = .thinking
            }
        } else {
            if let tid = turnId, tid != lastCompletedTurnId {
                lastCompletedTurnId = tid
                lastCompletedAt = turnEnd ?? Date()
            }
            if Date().timeIntervalSince(lastCompletedAt) < 7.0 {
                next.state = .done
            } else {
                next.state = .idle
            }
        }

        // 9. Update Speed Tracker
        let speed = speedTracker.tick(
            isActive: next.state.isActive,
            turnElapsedSec: next.elapsedSec,
            totalTurnChars: totalTurnChars,
            totalTurnExactTokens: turnExactOutTokens
        )
        next.liveCharsPerSec = speed.charsPerSec
        next.liveTokensPerSec = speed.tokensPerSec
        next.isExactTokenSpeed = speed.isExact
        next.peakTokensPerSec = speed.peak
        next.speedHistory = speed.history
        next.turnOutputChars = totalTurnChars
        next.turnOutputTokens = turnExactOutTokens > 0 ? turnExactOutTokens : Int(round(Double(totalTurnChars) * 0.55))
        next.turnInputTokens = turnExactInTokens > 0 ? turnExactInTokens : traceTokens
        next.steps = steps
        next.liveThoughtExcerpt = latestThoughtExcerpt
        next.liveAnswerExcerpt = latestAnswerExcerpt

        if !next.state.isActive && next.elapsedSec > 0.1 {
            let tokStr = next.liveTokensPerSec >= 0.5 ? String(format: "%.1f tok/s", next.liveTokensPerSec) : "—"
            next.lastCompletedSummary = String(format: "上轮 %.1fs · %@ · %d 步", next.elapsedSec, tokStr, steps.count)
        }

        publish(next)
    }

    private func loadTranscriptSteps(sessionId: String) -> [TranscriptStep] {
        let path = brainBaseURL
            .appendingPathComponent(sessionId, isDirectory: true)
            .appendingPathComponent(".system_generated/logs/transcript.jsonl")
            .path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = attrs[.size] as? UInt64 else {
            return []
        }
        if path == cachedTranscriptPath && fileSize == lastSeenTranscriptSize {
            return cachedTranscriptSteps
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let content = String(data: data, encoding: .utf8) else {
            return cachedTranscriptSteps
        }
        var parsed: [TranscriptStep] = []
        let lines = content.components(separatedBy: "\n")
        // Only need the tail (last 60 lines) to stay super fast even in long conversations
        let tail = lines.suffix(60)
        for line in tail {
            guard !line.isEmpty, let ld = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: ld) as? [String: Any] else { continue }
            guard (obj["type"] as? String) == "PLANNER_RESPONSE" else { continue }
            let idx = obj["step_index"] as? Int ?? 0
            let created = OpenBotFormatters.parseDate(obj["created_at"] as? String) ?? Date()
            let model = obj["model"] as? String
            let outTok = obj["output_tokens"] as? Int
            let inTok = obj["input_tokens"] as? Int
            let cacheTok = obj["cache_read_tokens"] as? Int
            let thinking = obj["thinking"] as? String
            var toolNames: [String] = []
            if let tcs = obj["tool_calls"] as? [[String: Any]] {
                for tc in tcs {
                    if let name = tc["name"] as? String { toolNames.append(name) }
                }
            }
            parsed.append(TranscriptStep(
                stepIndex: idx,
                type: "PLANNER_RESPONSE",
                createdAt: created,
                model: model,
                outputTokens: outTok,
                inputTokens: inTok,
                cacheReadTokens: cacheTok,
                thinking: thinking,
                toolNames: toolNames
            ))
        }
        cachedTranscriptPath = path
        lastSeenTranscriptSize = fileSize
        cachedTranscriptSteps = parsed
        return parsed
    }

    private static func todayStartUTCString() -> String {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        return OpenBotFormatters.isoPlain.string(from: startOfToday)
    }

    private func publish(_ newSnapshot: OpenBotSnapshot) {
        lastSnapshot = newSnapshot
        DispatchQueue.main.async { [weak self] in
            self?.snapshot = newSnapshot
        }
    }
}
