import AppKit
import SwiftUI

// MARK: - Terminal Panel (Key-Capable Floating Window for Selection, Search & Resize)

final class FloatingTerminalPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Filter & Shared UI State

enum TerminalFilterMode: String, CaseIterable {
    case all = "all"
    case running = "running"
    case failed = "failed"

    var label: String {
        switch self {
        case .all: return "全部"
        case .running: return "运行中"
        case .failed: return "失败"
        }
    }
}

final class TerminalUIState: ObservableObject {
    @Published var showOutput: Bool = true
    @Published var autoScroll: Bool = true
    @Published var alwaysOnTop: Bool = true
    @Published var autoOpenOnCommand: Bool = false
    @Published var filterMode: TerminalFilterMode = .all
    @Published var searchQuery: String = ""
    @Published var clearedUpToStepBySession: [String: Int] = [:]
    @Published var outputOverrides: [String: Bool] = [:]
    @Published var expandedCommandIds: Set<String> = []
    @Published var expandedOutputIds: Set<String> = []
    @Published var toastMessage: String? = nil

    func toggleOutput(for entryId: String, currentShown: Bool) {
        outputOverrides[entryId] = !currentShown
    }

    func toggleExpandCommand(for entryId: String) {
        if expandedCommandIds.contains(entryId) {
            expandedCommandIds.remove(entryId)
        } else {
            expandedCommandIds.insert(entryId)
        }
    }

    func toggleExpandOutput(for entryId: String) {
        if expandedOutputIds.contains(entryId) {
            expandedOutputIds.remove(entryId)
        } else {
            expandedOutputIds.insert(entryId)
        }
    }

    private var toastWorkItem: DispatchWorkItem?

    func clearCurrent(sessionId: String, latestStepIndex: Int?) {
        guard !sessionId.isEmpty, let step = latestStepIndex else { return }
        clearedUpToStepBySession[sessionId] = step
        showToast("已清空当前终端视图")
    }

    func restoreCleared(sessionId: String) {
        guard !sessionId.isEmpty else { return }
        clearedUpToStepBySession.removeValue(forKey: sessionId)
        showToast("已恢复本会话全部指令记录")
    }

    func copyToClipboard(_ text: String, label: String = "已复制到剪贴板") {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast(label)
    }

    func showToast(_ message: String) {
        toastWorkItem?.cancel()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            toastMessage = message
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toastMessage = nil
            }
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}

// MARK: - Main Live Terminal Window View

struct TerminalWindowView: View {
    @ObservedObject var monitor: OpenBotMonitor
    @ObservedObject var termState: TerminalUIState
    let onToggleAlwaysOnTop: () -> Void
    let onToggleShowOutput: () -> Void
    let onOpenOpenBot: () -> Void

    private var snap: OpenBotSnapshot { monitor.snapshot }

    private var sessionCommands: [TerminalCommandEntry] {
        let all = snap.terminalCommands
        guard let cutoff = termState.clearedUpToStepBySession[snap.externalSessionId] else {
            return all
        }
        return all.filter { $0.stepIndex > cutoff }
    }

    private var clearedHiddenCount: Int {
        max(0, snap.terminalCommands.count - sessionCommands.count)
    }

    private var filteredCommands: [TerminalCommandEntry] {
        let base: [TerminalCommandEntry]
        switch termState.filterMode {
        case .all:
            base = sessionCommands
        case .running:
            base = sessionCommands.filter { $0.status.isRunning }
        case .failed:
            base = sessionCommands.filter { $0.status.isFailed }
        }
        let q = termState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.command.lowercased().contains(q)
                || $0.summary.lowercased().contains(q)
                || $0.output.lowercased().contains(q)
                || $0.toolName.lowercased().contains(q)
        }
    }

    private var runningCount: Int {
        sessionCommands.filter { $0.status.isRunning }.count
    }

    private var failedCount: Int {
        sessionCommands.filter { $0.status.isFailed }.count
    }

    private var succeededCount: Int {
        sessionCommands.filter {
            if case .succeeded = $0.status { return true }
            return false
        }.count
    }

    private static func commandScrollKey(_ snap: OpenBotSnapshot) -> String {
        guard let last = snap.terminalCommands.last else { return "empty" }
        return "\(snap.terminalCommands.count):\(last.id):\(last.status.badgeText):\(last.output.count)"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerBar
                Divider().overlay(Color.white.opacity(0.08))
                filterBar
                Divider().overlay(Color.white.opacity(0.06))
                commandStreamArea
                Divider().overlay(Color.white.opacity(0.08))
                footerBar
            }
            .ignoresSafeArea(.container, edges: .top)

            if let toast = termState.toastMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(InoriTheme.mint)
                    Text(toast)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color(red: 0.13, green: 0.11, blue: 0.18).opacity(0.96))
                        .overlay(Capsule().stroke(InoriTheme.mint.opacity(0.45), lineWidth: 0.8))
                )
                .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                .padding(.bottom, 40)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.085, green: 0.072, blue: 0.112).opacity(0.96),
                            Color(red: 0.052, green: 0.046, blue: 0.074).opacity(0.98)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            InoriTheme.sakura.opacity(0.38),
                            Color.white.opacity(0.08),
                            InoriTheme.crimson.opacity(0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 440, minHeight: 300)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 10) {
            // Clearance for native macOS traffic lights
            Spacer().frame(width: 64)

            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill((runningCount > 0 ? InoriTheme.amber : InoriTheme.sakura).opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke((runningCount > 0 ? InoriTheme.amber : InoriTheme.sakura).opacity(0.42), lineWidth: 0.75)
                    )
                    .frame(width: 24, height: 24)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(runningCount > 0 ? InoriTheme.amber : InoriTheme.sakura)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("实时终端指令")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundColor(InoriTheme.textPrimary)

                    Text("\(snap.activeAgentName) · \(snap.modelDisplayName)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(InoriTheme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // Live status pill
            HStack(spacing: 5) {
                TerminalLiveDot(
                    color: !snap.connected ? Color.gray : (runningCount > 0 ? InoriTheme.amber : InoriTheme.mint),
                    active: snap.connected && (runningCount > 0 || snap.state.isActive)
                )
                Text(!snap.connected ? "离线" : (runningCount > 0 ? "执行中 (\(runningCount))" : "实时监听"))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(!snap.connected ? InoriTheme.textMuted : (runningCount > 0 ? InoriTheme.amber : InoriTheme.mint))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        Capsule().stroke(
                            (!snap.connected ? Color.gray : (runningCount > 0 ? InoriTheme.amber : InoriTheme.mint)).opacity(0.32),
                            lineWidth: 0.7
                        )
                    )
            )

            // Toolbar actions
            HStack(spacing: 4) {
                toolbarIconButton(
                    icon: "arrow.down.to.line",
                    active: termState.autoScroll,
                    activeColor: InoriTheme.sakura,
                    tooltip: termState.autoScroll ? "已开启自动滚动到底部" : "开启自动滚动到底部"
                ) {
                    termState.autoScroll.toggle()
                }

                toolbarIconButton(
                    icon: "text.alignleft",
                    active: termState.showOutput,
                    activeColor: InoriTheme.sakura,
                    tooltip: termState.showOutput ? "当前展开输出结果（点此切紧凑模式）" : "当前仅显示命令行（点此展开输出）"
                ) {
                    onToggleShowOutput()
                }

                toolbarIconButton(
                    icon: termState.alwaysOnTop ? "pin.fill" : "pin",
                    active: termState.alwaysOnTop,
                    activeColor: InoriTheme.amber,
                    tooltip: termState.alwaysOnTop ? "窗口已置顶（点此取消）" : "置顶悬浮此窗口"
                ) {
                    onToggleAlwaysOnTop()
                }

                toolbarIconButton(
                    icon: "trash",
                    active: false,
                    activeColor: InoriTheme.crimson,
                    tooltip: "清空当前显示记录（不删除原日志）"
                ) {
                    termState.clearCurrent(
                        sessionId: snap.externalSessionId,
                        latestStepIndex: snap.terminalCommands.last?.stepIndex
                    )
                }
                .disabled(sessionCommands.isEmpty)
                .opacity(sessionCommands.isEmpty ? 0.45 : 1.0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.025))
    }

    private func toolbarIconButton(icon: String, active: Bool, activeColor: Color, tooltip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(active ? activeColor : InoriTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? activeColor.opacity(0.16) : Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(active ? activeColor.opacity(0.40) : Color.white.opacity(0.08), lineWidth: 0.7)
                        )
                )
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    // MARK: - Filter & Search Bar

    private var filterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                filterChip(.all, count: sessionCommands.count, accent: InoriTheme.sakura)
                filterChip(.running, count: runningCount, accent: InoriTheme.amber)
                filterChip(.failed, count: failedCount, accent: InoriTheme.crimson)
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundColor(InoriTheme.textMuted)
                TextField("筛选命令或输出…", text: $termState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(InoriTheme.textPrimary)
                if !termState.searchQuery.isEmpty {
                    Button {
                        termState.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(InoriTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: 210)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.28))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.7)
                    )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.14))
    }

    private func filterChip(_ mode: TerminalFilterMode, count: Int, accent: Color) -> some View {
        let selected = termState.filterMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                termState.filterMode = mode
            }
        } label: {
            HStack(spacing: 4) {
                Text(mode.label)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: .rounded))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(selected ? accent : InoriTheme.textMuted)
            }
            .foregroundColor(selected ? .white : InoriTheme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(selected ? accent.opacity(0.20) : Color.white.opacity(0.04))
                    .overlay(
                        Capsule().stroke(selected ? accent.opacity(0.50) : Color.white.opacity(0.08), lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Command Stream

    private var commandStreamArea: some View {
        Group {
            if filteredCommands.isEmpty {
                emptyStateView
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            ForEach(filteredCommands) { entry in
                                TerminalCommandCard(
                                    entry: entry,
                                    termState: termState,
                                    onCopyCommand: {
                                        termState.copyToClipboard(entry.command, label: "已复制终端指令")
                                    },
                                    onCopyOutput: {
                                        termState.copyToClipboard(entry.output, label: "已复制命令输出")
                                    }
                                )
                                .id(entry.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("__terminal_bottom__")
                        }
                        .padding(12)
                    }
                    .onAppear {
                        if termState.autoScroll {
                            DispatchQueue.main.async {
                                proxy.scrollTo("__terminal_bottom__", anchor: .bottom)
                            }
                        }
                    }
                    .onReceive(monitor.$snapshot.map(Self.commandScrollKey).removeDuplicates()) { _ in
                        guard termState.autoScroll else { return }
                        DispatchQueue.main.async {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo("__terminal_bottom__", anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(InoriTheme.sakura.opacity(0.10))
                    .frame(width: 48, height: 48)
                Image(systemName: snap.connected ? "terminal" : "wifi.slash")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(InoriTheme.sakura.opacity(0.85))
            }

            if !termState.searchQuery.isEmpty || termState.filterMode != .all {
                Text("没有匹配当前筛选条件的指令")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(InoriTheme.textPrimary)
                Button("清除筛选条件") {
                    termState.searchQuery = ""
                    termState.filterMode = .all
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(InoriTheme.sakura)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(InoriTheme.sakura.opacity(0.14))
                        .overlay(Capsule().stroke(InoriTheme.sakura.opacity(0.35), lineWidth: 0.7))
                )
            } else if clearedHiddenCount > 0 {
                Text("当前视图已清空")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(InoriTheme.textPrimary)
                Text("新执行的终端指令会立刻显示在这里")
                    .font(.system(size: 11))
                    .foregroundColor(InoriTheme.textMuted)
                Button("恢复显示本会话的 \(clearedHiddenCount) 条历史指令") {
                    termState.restoreCleared(sessionId: snap.externalSessionId)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(InoriTheme.sakura)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(InoriTheme.sakura.opacity(0.14))
                        .overlay(Capsule().stroke(InoriTheme.sakura.opacity(0.35), lineWidth: 0.7))
                )
            } else if !snap.providerName.isEmpty && snap.providerName != "antigravity" {
                Text("当前智能体通道为 \(snap.providerName)")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(InoriTheme.textPrimary)
                Text("目前支持实时捕获 Antigravity 会话的终端指令，可在「监听智能体」切换查看～")
                    .font(.system(size: 11))
                    .foregroundColor(InoriTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            } else {
                Text("正在实时监听 \(snap.activeAgentName) 的终端指令")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(InoriTheme.textPrimary)
                Text("只要我在终端里执行命令，完整命令行、状态和输出都会实时出现在这里～")
                    .font(.system(size: 11))
                    .foregroundColor(InoriTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 8) {
            if !snap.externalSessionId.isEmpty {
                Text("会话 #\(String(snap.externalSessionId.prefix(8)))")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(InoriTheme.textMuted)
            }

            Text("· 共 \(sessionCommands.count) 条")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(InoriTheme.textSecondary)

            if succeededCount > 0 {
                Text("成功 \(succeededCount)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(InoriTheme.mint.opacity(0.88))
            }
            if failedCount > 0 {
                Text("失败 \(failedCount)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(InoriTheme.crimson.opacity(0.95))
            }

            if clearedHiddenCount > 0 && !sessionCommands.isEmpty {
                Button("恢复 \(clearedHiddenCount) 条") {
                    termState.restoreCleared(sessionId: snap.externalSessionId)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(InoriTheme.sakura.opacity(0.9))
            }

            Spacer()

            if let latest = sessionCommands.last {
                Button {
                    termState.copyToClipboard(latest.command, label: "已复制最新指令")
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9))
                        Text("复制最新")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                    }
                    .foregroundColor(InoriTheme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.06))
                            .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.6))
                    )
                }
                .buttonStyle(.plain)
            }

            Button(action: onOpenOpenBot) {
                Text("打开 OpenBot")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(InoriTheme.sakura)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(InoriTheme.sakura.opacity(0.14))
                            .overlay(Capsule().stroke(InoriTheme.sakura.opacity(0.36), lineWidth: 0.65))
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.02))
    }
}

// MARK: - Single Command Card

private struct TerminalCommandCard: View {
    let entry: TerminalCommandEntry
    @ObservedObject var termState: TerminalUIState
    let onCopyCommand: () -> Void
    let onCopyOutput: () -> Void

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var accentColor: Color {
        switch entry.status {
        case .running: return InoriTheme.amber
        case .succeeded: return InoriTheme.mint
        case .failed: return InoriTheme.crimson
        case .interrupted: return Color.gray
        }
    }

    private var shouldShowOutput: Bool {
        if let local = termState.outputOverrides[entry.id] { return local }
        return termState.showOutput || entry.status.isRunning || entry.status.isFailed
    }

    private var expandFullCommand: Bool {
        termState.expandedCommandIds.contains(entry.id)
    }

    private var expandFullOutput: Bool {
        termState.expandedOutputIds.contains(entry.id)
    }

    private var commandLines: [String] {
        entry.command.components(separatedBy: "\n")
    }

    private var displayedCommand: String {
        if expandFullCommand || commandLines.count <= 8 {
            return entry.command
        }
        return commandLines.prefix(6).joined(separator: "\n") + "\n…"
    }

    private var outputLines: [String] {
        entry.output.isEmpty ? [] : entry.output.components(separatedBy: "\n")
    }

    private var displayedOutput: String {
        if expandFullOutput || outputLines.count <= 12 {
            return entry.output
        }
        return outputLines.prefix(10).joined(separator: "\n") + "\n…"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Status rail
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accentColor.opacity(entry.status.isRunning ? 0.95 : 0.72))
                .frame(width: 3)
                .padding(.vertical, 6)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 7) {
                // Top metadata bar
                HStack(spacing: 6) {
                    statusBadge

                    Text(entry.summary)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundColor(InoriTheme.textPrimary)
                        .lineLimit(1)

                    if entry.toolName != "run_command" {
                        Text(entry.toolName)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(InoriTheme.sakura.opacity(0.9))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(InoriTheme.sakura.opacity(0.14)))
                    }

                    if entry.isDaemon {
                        Text("后台常驻")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundColor(Color(red: 0.65, green: 0.78, blue: 1.0))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color(red: 0.65, green: 0.78, blue: 1.0).opacity(0.15)))
                    }

                    Spacer(minLength: 4)

                    Text(Self.timeFormatter.string(from: entry.startedAt))
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(InoriTheme.textMuted)

                    durationLabel

                    Button(action: onCopyCommand) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(InoriTheme.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help("复制此条指令")

                    if !entry.output.isEmpty || entry.status.isRunning {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                termState.toggleOutput(for: entry.id, currentShown: shouldShowOutput)
                            }
                        } label: {
                            Image(systemName: shouldShowOutput ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(InoriTheme.textSecondary)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Color.white.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                        .help(shouldShowOutput ? "折叠输出" : "展开输出")
                    }
                }

                // Command block
                VStack(alignment: .leading, spacing: 4) {
                    if let cwd = entry.cwd, !cwd.isEmpty {
                        Text(cwd)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(InoriTheme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Text("$")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundColor(InoriTheme.sakura)
                        Text(displayedCommand)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.95))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if commandLines.count > 8 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                termState.toggleExpandCommand(for: entry.id)
                            }
                        } label: {
                            Text(expandFullCommand ? "收起命令" : "展开完整命令（共 \(commandLines.count) 行）")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(InoriTheme.sakura.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, 14)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.32))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(entry.status.isRunning ? InoriTheme.amber.opacity(0.32) : Color.white.opacity(0.07), lineWidth: 0.7)
                        )
                )

                // Output block
                if shouldShowOutput {
                    if entry.status.isRunning {
                        TimelineView(.animation(minimumInterval: 0.4)) { tl in
                            let blink = Int(tl.date.timeIntervalSinceReferenceDate * 2.2) % 2 == 0
                            HStack(spacing: 6) {
                                Text(blink ? "▌" : " ")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(InoriTheme.amber)
                                Text("正在终端执行中，等待命令返回结果…")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundColor(InoriTheme.amber.opacity(0.90))
                                Spacer()
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(InoriTheme.amber.opacity(0.08))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(InoriTheme.amber.opacity(0.24), lineWidth: 0.7)
                                    )
                            )
                        }
                    } else if !entry.output.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("输出（\(outputLines.count) 行）")
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundColor(entry.status.isFailed ? InoriTheme.crimson : InoriTheme.textMuted)
                                Spacer()
                                Button("复制输出", action: onCopyOutput)
                                    .buttonStyle(.plain)
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .foregroundColor(InoriTheme.textSecondary)
                            }

                            Text(displayedOutput)
                                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                                .foregroundColor(entry.status.isFailed ? Color(red: 1.0, green: 0.74, blue: 0.76) : Color.white.opacity(0.84))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if outputLines.count > 12 {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        termState.toggleExpandOutput(for: entry.id)
                                    }
                                } label: {
                                    Text(expandFullOutput ? "收起输出" : "展开全部输出（共 \(outputLines.count) 行）")
                                        .font(.system(size: 10, weight: .medium, design: .rounded))
                                        .foregroundColor(InoriTheme.sakura.opacity(0.9))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.black.opacity(0.44))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(entry.status.isFailed ? InoriTheme.crimson.opacity(0.35) : Color.white.opacity(0.06), lineWidth: 0.7)
                                )
                        )
                    } else if entry.status != .interrupted {
                        Text("(命令执行完成，无标准输出)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(InoriTheme.textMuted)
                            .padding(.leading, 4)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(entry.status.isRunning ? InoriTheme.amber.opacity(0.065) : Color.white.opacity(0.038))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            entry.status.isRunning
                                ? InoriTheme.amber.opacity(0.34)
                                : (entry.status.isFailed ? InoriTheme.crimson.opacity(0.26) : Color.white.opacity(0.075)),
                            lineWidth: 0.8
                        )
                )
        )
    }

    private var statusBadge: some View {
        HStack(spacing: 4) {
            if entry.status.isRunning {
                TerminalLiveDot(color: InoriTheme.amber, active: true)
            } else {
                Image(systemName: {
                    switch entry.status {
                    case .succeeded: return "checkmark"
                    case .failed: return "xmark"
                    case .interrupted: return "minus"
                    case .running: return "bolt.fill"
                    }
                }())
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(accentColor)
            }

            Text(entry.status.badgeText)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundColor(accentColor)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(accentColor.opacity(0.15))
                .overlay(Capsule().stroke(accentColor.opacity(0.38), lineWidth: 0.65))
        )
    }

    @ViewBuilder
    private var durationLabel: some View {
        if entry.status.isRunning {
            TimelineView(.periodic(from: .now, by: 0.2)) { tl in
                let sec = max(0, tl.date.timeIntervalSince(entry.startedAt))
                Text(String(format: "%.1fs", sec))
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(InoriTheme.amber)
            }
        } else if let d = entry.durationSec {
            Text(d < 0.1 ? "<0.1s" : String(format: "%.1fs", d))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundColor(InoriTheme.textMuted)
        }
    }
}

// MARK: - Subtle Pulsing Status Dot

private struct TerminalLiveDot: View {
    let color: Color
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 18.0, paused: !active)) { tl in
            let p = (tl.date.timeIntervalSinceReferenceDate * 0.9).truncatingRemainder(dividingBy: 1.0)
            ZStack {
                if active {
                    Circle()
                        .fill(color.opacity(0.42))
                        .frame(width: 10, height: 10)
                        .scaleEffect(0.75 + CGFloat(p) * 0.65)
                        .opacity((1.0 - p) * 0.85)
                }
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                    .shadow(color: color.opacity(0.85), radius: 2.5)
            }
            .frame(width: 10, height: 10)
        }
    }
}
