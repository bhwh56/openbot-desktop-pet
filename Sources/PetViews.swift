import AppKit
import SwiftUI

// MARK: - Theme Palette (Inori Sakura × Goldfish Crimson × Night Glass)

enum InoriTheme {
    static let sakura = Color(red: 1.0, green: 0.60, blue: 0.72)      // #FF99B8
    static let crimson = Color(red: 0.98, green: 0.34, blue: 0.38)    // #FA5761
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.40)       // #FFB866
    static let mint = Color(red: 0.38, green: 0.89, blue: 0.72)       // #61E3B8
    static let glassTop = Color(red: 0.10, green: 0.08, blue: 0.13).opacity(0.93)
    static let glassBottom = Color(red: 0.06, green: 0.05, blue: 0.09).opacity(0.96)
    static let borderSoft = Color(red: 1.0, green: 0.68, blue: 0.78).opacity(0.32)
    static let textPrimary = Color.white.opacity(0.97)
    static let textSecondary = Color.white.opacity(0.80)
    static let textMuted = Color.white.opacity(0.64)

    static func accentColor(for state: PetActivityState) -> Color {
        switch state {
        case .disconnected: return Color.gray
        case .idle: return sakura
        case .thinking: return sakura
        case .toolRunning: return amber
        case .streaming: return crimson
        case .done: return mint
        }
    }
}

// MARK: - Shared UI State

final class PetUIState: ObservableObject {
    @Published var petSize: CGFloat = 168
    @Published var hudMode: HUDDisplayMode = .autoExpand
    @Published var manualExpanded: Bool = false
    @Published var preferCharsPerSec: Bool = false
    @Published var whisperText: String? = nil
    @Published var bounceScale: CGFloat = 1.0
    @Published var isHoveringPet: Bool = false

    private var whisperWorkItem: DispatchWorkItem?
    private var tapCount: Int = 0

    private let idleWhispers = [
        "我在呢～",
        "需要我做什么直接叫我呀",
        "慢慢来，不用急哦…",
        "我就在桌角陪着你呢",
        "累了的话歇一会儿吧～",
        "嗯？我在听哦！"
    ]

    private let busyWhispers = [
        "正在认真想呢，稍等一下下～",
        "马上就好啦…",
        "这一步我盯着在跑哦！"
    ]

    func triggerTap(isActive: Bool) {
        tapCount += 1
        withAnimation(.spring(response: 0.16, dampingFraction: 0.45)) {
            bounceScale = 1.08
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                self?.bounceScale = 1.0
            }
        }
        let pool = isActive ? busyWhispers : idleWhispers
        let pick = pool[tapCount % pool.count]
        showWhisper(pick, duration: 3.4)
    }

    func showWhisper(_ text: String, duration: Double = 3.6) {
        whisperWorkItem?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
            whisperText = text
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.35)) {
                self?.whisperText = nil
            }
        }
        whisperWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

// MARK: - Inori Desktop Pet Sprite View

struct InoriPetSpriteView: View {
    @ObservedObject var monitor: OpenBotMonitor
    @ObservedObject var uiState: PetUIState
    let spriteImage: NSImage

    var body: some View {
        let isBusy = monitor.snapshot.state.isActive || monitor.snapshot.state == .done
        TimelineView(.animation(minimumInterval: isBusy ? (1.0 / 20.0) : (1.0 / 12.0))) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let state = monitor.snapshot.state
            let accent = InoriTheme.accentColor(for: state)

            // Gentle breathing & motion
            let breathSpeed = state.isActive ? 2.6 : 1.35
            let floatY = CGFloat(sin(t * breathSpeed)) * (state.isActive ? 3.4 : 2.1)
            let breathScaleY = 1.0 + CGFloat(sin(t * breathSpeed + 0.5)) * (state.isActive ? 0.018 : 0.011)
            let breathScaleX = 1.0 - CGFloat(sin(t * breathSpeed + 0.5)) * 0.007
            let tiltAngle: Double = {
                switch state {
                case .thinking: return sin(t * 1.6) * 2.6
                case .toolRunning: return sin(t * 3.1) * 1.8
                case .streaming: return sin(t * 2.4) * 1.4
                default: return sin(t * 0.8) * 0.7
                }
            }()

            ZStack(alignment: .bottom) {
                // 1. Ambient aura behind Inori when active or hovered
                ZStack {
                    // Soft radial glow
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    accent.opacity(state.isActive ? 0.34 : (uiState.isHoveringPet ? 0.20 : 0.08)),
                                    accent.opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: uiState.petSize * 0.52
                            )
                        )
                        .frame(width: uiState.petSize * 1.04, height: uiState.petSize * 1.04)
                        .scaleEffect(1.0 + CGFloat(sin(t * 3.2)) * (state.isActive ? 0.06 : 0.02))

                    // Rotating rune ring when thinking / executing tools / streaming
                    if state.isActive {
                        Circle()
                            .stroke(
                                AngularGradient(
                                    colors: [accent.opacity(0.0), accent.opacity(0.75), InoriTheme.crimson.opacity(0.45), accent.opacity(0.0)],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 1.8, dash: [6, 5])
                            )
                            .frame(width: uiState.petSize * 0.92, height: uiState.petSize * 0.92)
                            .rotationEffect(.degrees(t * (state == .streaming ? 55 : 32)))

                        // Floating sakura dust particles
                        ForEach(0..<5, id: \.self) { i in
                            let phase = (t * 0.65 + Double(i) * 0.42).truncatingRemainder(dividingBy: 1.0)
                            let angle = Double(i) * 1.25 + sin(t + Double(i)) * 0.35
                            let radius = Double(uiState.petSize) * (0.34 + phase * 0.14)
                            let px = cos(angle) * radius
                            let py = -phase * Double(uiState.petSize) * 0.38 + sin(angle) * 18
                            Circle()
                                .fill(i % 2 == 0 ? InoriTheme.sakura : accent)
                                .frame(width: 4.5 - CGFloat(phase) * 2.0, height: 4.5 - CGFloat(phase) * 2.0)
                                .opacity(sin(phase * .pi) * 0.85)
                                .offset(x: px, y: py)
                                .blur(radius: 0.4)
                        }
                    }

                    // Completion ripple
                    if state == .done {
                        let p = (t * 0.8).truncatingRemainder(dividingBy: 1.0)
                        Circle()
                            .stroke(InoriTheme.mint.opacity((1.0 - p) * 0.65), lineWidth: 2)
                            .frame(width: uiState.petSize * (0.6 + CGFloat(p) * 0.42),
                                   height: uiState.petSize * (0.6 + CGFloat(p) * 0.42))
                    }
                }
                .offset(y: -uiState.petSize * 0.04)

                // 2. Ground shadow ellipse
                Ellipse()
                    .fill(Color.black.opacity(0.28))
                    .frame(width: uiState.petSize * 0.56, height: 10)
                    .blur(radius: 5)
                    .scaleEffect(1.0 - floatY * 0.015)
                    .offset(y: -2)

                // 3. Inori Chibi Cutout Sprite (GPU-cached layer for ultra-low CPU)
                Image(nsImage: spriteImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: uiState.petSize, height: uiState.petSize)
                    .drawingGroup(opaque: false)
                    .scaleEffect(x: breathScaleX * uiState.bounceScale, y: breathScaleY * uiState.bounceScale, anchor: .bottom)
                    .rotationEffect(.degrees(tiltAngle), anchor: .bottom)
                    .offset(y: floatY - 4)
                    .shadow(color: Color.black.opacity(0.26), radius: 5, x: 0, y: 3)

                // 4. Tiny live status dot badge at bottom right of sprite
                HStack(spacing: 4) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6, height: 6)
                        .shadow(color: accent.opacity(0.9), radius: 3)
                    Text(state.shortBadge)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.94))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(Color(red: 0.10, green: 0.08, blue: 0.13).opacity(0.88))
                        .overlay(Capsule().stroke(accent.opacity(0.55), lineWidth: 0.75))
                )
                .offset(x: uiState.petSize * 0.25, y: -4)
                .opacity(state.isActive || uiState.isHoveringPet || !monitor.snapshot.connected ? 1.0 : 0.0)
                .animation(.easeInOut(duration: 0.22), value: state.isActive || uiState.isHoveringPet || !monitor.snapshot.connected)

                // 5. Gentle tap whisper bubble (kept below HUD clearance)
                if let whisper = uiState.whisperText {
                    Text(whisper)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.96))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color(red: 0.11, green: 0.09, blue: 0.15).opacity(0.95))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(InoriTheme.sakura.opacity(0.55), lineWidth: 0.85)
                                )
                        )
                        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
                        .offset(y: -26)
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                }
            }
            .frame(width: uiState.petSize + 36, height: uiState.petSize + 36, alignment: .bottom)
        }
    }
}

// MARK: - Speed Sparkline Chart

struct SpeedSparklineView: View {
    let values: [Double]
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let maxVal = max(values.max() ?? 1, 15.0)
            let count = max(values.count, 2)
            let stepX = w / CGFloat(count - 1)

            ZStack {
                // Subtle baseline grid
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.5))
                    p.addLine(to: CGPoint(x: w, y: h * 0.5))
                    p.move(to: CGPoint(x: 0, y: h - 1))
                    p.addLine(to: CGPoint(x: w, y: h - 1))
                }
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 0.6, dash: [2, 3]))

                // Area fill
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h))
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * stepX
                        let y = h - CGFloat(min(v / maxVal, 1.0)) * (h - 5) - 2
                        if i == 0 {
                            p.addLine(to: CGPoint(x: x, y: y))
                        } else {
                            let prevX = CGFloat(i - 1) * stepX
                            let prevY = h - CGFloat(min(values[i - 1] / maxVal, 1.0)) * (h - 5) - 2
                            let midX = (prevX + x) * 0.5
                            p.addCurve(to: CGPoint(x: x, y: y),
                                       control1: CGPoint(x: midX, y: prevY),
                                       control2: CGPoint(x: midX, y: y))
                        }
                    }
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.42), accent.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Curve stroke
                Path { p in
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * stepX
                        let y = h - CGFloat(min(v / maxVal, 1.0)) * (h - 5) - 2
                        if i == 0 {
                            p.move(to: CGPoint(x: x, y: y))
                        } else {
                            let prevX = CGFloat(i - 1) * stepX
                            let prevY = h - CGFloat(min(values[i - 1] / maxVal, 1.0)) * (h - 5) - 2
                            let midX = (prevX + x) * 0.5
                            p.addCurve(to: CGPoint(x: x, y: y),
                                       control1: CGPoint(x: midX, y: prevY),
                                       control2: CGPoint(x: midX, y: y))
                        }
                    }
                }
                .stroke(
                    LinearGradient(colors: [InoriTheme.sakura, accent], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
                )

                // Leading glowing dot at latest point
                if let last = values.last, last > 0.1 {
                    let y = h - CGFloat(min(last / maxVal, 1.0)) * (h - 5) - 2
                    Circle()
                        .fill(Color.white)
                        .frame(width: 4.5, height: 4.5)
                        .shadow(color: accent, radius: 4)
                        .position(x: w - 1, y: y)
                }
            }
        }
    }
}

// MARK: - HUD Card View (Compact Pill & Expanded Thinking/Speed Card)

struct ThinkingHUDView: View {
    @ObservedObject var monitor: OpenBotMonitor
    @ObservedObject var uiState: PetUIState
    let onToggleExpand: () -> Void
    let onOpenOpenBot: () -> Void
    let onOpenTerminal: () -> Void
    let onToggleUnit: () -> Void

    private var snap: OpenBotSnapshot { monitor.snapshot }
    private var accent: Color { InoriTheme.accentColor(for: snap.state) }

    var shouldShowExpanded: Bool {
        switch uiState.hudMode {
        case .alwaysExpanded: return true
        case .compactPill: return uiState.manualExpanded
        case .autoExpand: return snap.state.isActive || snap.state == .done || uiState.manualExpanded
        case .hidden: return false
        }
    }

    var body: some View {
        Group {
            if shouldShowExpanded {
                expandedCard
            } else {
                compactPill
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: shouldShowExpanded)
    }

    // MARK: Compact Pill

    private var compactPill: some View {
        HStack(spacing: 8) {
            PulseDot(color: accent, active: snap.state.isActive)

            Text(snap.activeAgentName)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundColor(InoriTheme.textPrimary)

            Text("·")
                .foregroundColor(InoriTheme.textMuted)

            if snap.state.isActive {
                Text(snap.state.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(accent)
                    .lineLimit(1)

                Text(primarySpeedLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
            } else if !snap.lastCompletedSummary.isEmpty {
                Text(snap.lastCompletedSummary)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(InoriTheme.textSecondary)
                    .lineLimit(1)
            } else {
                Text(snap.connected ? snap.modelDisplayName : "未连接 OpenBot")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(InoriTheme.textSecondary)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.up")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(InoriTheme.textMuted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(
                    LinearGradient(colors: [InoriTheme.glassTop, InoriTheme.glassBottom],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay(Capsule().stroke(InoriTheme.borderSoft, lineWidth: 0.85))
        )
        .shadow(color: Color.black.opacity(0.36), radius: 10, x: 0, y: 4)
        .contentShape(Capsule())
        .onTapGesture {
            onToggleExpand()
        }
    }

    // MARK: Expanded Card

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 1. Header Bar
            HStack(spacing: 7) {
                PulseDot(color: accent, active: snap.state.isActive)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(snap.activeAgentName)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(InoriTheme.textPrimary)

                        Text(snap.state.label)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(accent)
                            .lineLimit(1)
                    }

                    HStack(spacing: 4) {
                        Text(snap.modelDisplayName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(InoriTheme.textSecondary)
                        if !snap.effortDisplayName.isEmpty {
                            Text("· \(snap.effortDisplayName)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(InoriTheme.sakura.opacity(0.85))
                        }
                    }
                }

                Spacer(minLength: 4)

                // Elapsed stopwatch
                if snap.elapsedSec > 0.05 {
                    Text(String(format: "%.1fs", snap.elapsedSec))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(snap.state.isActive ? .white : InoriTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                }

                // Collapse button
                Button(action: onToggleExpand) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(InoriTheme.textSecondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("收起成迷你胶囊")
            }

            // 2. Speed Dashboard + Sparkline
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(primarySpeedNumber)
                            .font(.system(size: 21, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .contentTransition(.numericText())
                        Text(uiState.preferCharsPerSec ? "字/s" : "tok/s")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundColor(accent)
                    }
                    .onTapGesture { onToggleUnit() }
                    .help("点击切换 tok/s 与 字/s")

                    HStack(spacing: 5) {
                        Text(secondarySpeedText)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(InoriTheme.textSecondary)
                        if snap.turnOutputTokens > 0 {
                            Text("· \(OpenBotFormatters.formatTokens(snap.turnOutputTokens)) tok")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundColor(InoriTheme.textMuted)
                        }
                    }
                }
                .frame(minWidth: 122, alignment: .leading)

                SpeedSparklineView(values: snap.speedHistory, accent: accent)
                    .frame(height: 36)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.055))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(accent.opacity(snap.state.isActive ? 0.30 : 0.12), lineWidth: 0.7)
                    )
            )

            // 3. Thinking Steps Timeline
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("思考与执行步骤")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundColor(InoriTheme.textSecondary)
                    Spacer()
                    if !snap.steps.isEmpty {
                        Text("共 \(snap.steps.count) 步")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(InoriTheme.textMuted)
                    }
                }

                if snap.steps.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: snap.connected ? "sparkles" : "wifi.slash")
                            .font(.system(size: 10.5))
                            .foregroundColor(InoriTheme.sakura.opacity(0.75))
                        Text(snap.connected ? "已连接 OpenBot，发送消息后会在这里实时浮现思考步骤～" : "未检测到运行中的 OpenBot，启动后会自动重连")
                            .font(.system(size: 10.5))
                            .foregroundColor(InoriTheme.textMuted)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 4)
                } else {
                    let visibleSteps = Array(snap.steps.suffix(5))
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(visibleSteps) { step in
                            StepRowView(step: step)
                        }
                    }
                }
            }

            // 4. Footer Bar
            HStack(spacing: 6) {
                Circle()
                    .fill(snap.connected ? InoriTheme.mint : Color.red.opacity(0.8))
                    .frame(width: 5.5, height: 5.5)
                Text(snap.connected ? "OpenBot 实时在线" : "OpenBot 未连接")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(InoriTheme.textMuted)

                if snap.todayTotalTokens > 0 {
                    Text("· 今日 \(OpenBotFormatters.formatTokens(snap.todayTotalTokens))")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(InoriTheme.textMuted)
                }

                Spacer()

                Button(action: onOpenTerminal) {
                    HStack(spacing: 3) {
                        Image(systemName: "terminal")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text("终端")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(InoriTheme.amber)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(InoriTheme.amber.opacity(0.13))
                            .overlay(Capsule().stroke(InoriTheme.amber.opacity(0.35), lineWidth: 0.6))
                    )
                }
                .buttonStyle(.plain)
                .help("打开/关闭实时终端指令窗口")

                Button(action: onOpenOpenBot) {
                    Text("打开 OpenBot")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundColor(InoriTheme.sakura)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(InoriTheme.sakura.opacity(0.14))
                                .overlay(Capsule().stroke(InoriTheme.sakura.opacity(0.35), lineWidth: 0.6))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 312)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(colors: [InoriTheme.glassTop, InoriTheme.glassBottom],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [InoriTheme.sakura.opacity(0.42), Color.white.opacity(0.10), InoriTheme.crimson.opacity(0.25)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 8)
    }

    private var primarySpeedNumber: String {
        let v = uiState.preferCharsPerSec ? snap.liveCharsPerSec : snap.liveTokensPerSec
        if v < 0.05 { return "0.0" }
        return v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }

    private var primarySpeedLabel: String {
        uiState.preferCharsPerSec
            ? String(format: "%.1f 字/s", snap.liveCharsPerSec)
            : String(format: "%.1f tok/s", snap.liveTokensPerSec)
    }

    private var secondarySpeedText: String {
        if uiState.preferCharsPerSec {
            let tag = snap.isExactTokenSpeed ? "实测" : "约"
            return String(format: "%@ %.1f tok/s", tag, snap.liveTokensPerSec)
        } else {
            return String(format: "%.0f 字/s", snap.liveCharsPerSec)
        }
    }
}

// MARK: - Step Row View

private struct StepRowView: View {
    let step: LiveStep

    private var rowColor: Color {
        switch step.kind {
        case .thinking: return InoriTheme.sakura
        case .tool: return InoriTheme.amber
        case .note: return Color(red: 0.65, green: 0.78, blue: 1.0)
        case .answer: return InoriTheme.crimson
        }
    }

    private var iconName: String {
        switch step.kind {
        case .thinking: return "sparkles"
        case .tool: return "wrench.and.screwdriver.fill"
        case .note: return "text.bubble.fill"
        case .answer: return "paperplane.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            ZStack {
                Circle()
                    .fill(rowColor.opacity(step.status == .running ? 0.25 : 0.14))
                    .frame(width: 18, height: 18)
                if step.status == .running {
                    Image(systemName: iconName)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(rowColor)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(rowColor.opacity(0.9))
                }
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(step.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(step.status == .running ? .white : InoriTheme.textPrimary.opacity(0.88))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let tok = step.outputTokens, tok > 0 {
                        Text("\(tok)t")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(rowColor.opacity(0.85))
                    } else if step.charCount > 0 {
                        Text("\(step.charCount)字")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(InoriTheme.textMuted)
                    }

                    if step.durationSec >= 0.1 {
                        Text(String(format: "%.1fs", step.durationSec))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(InoriTheme.textMuted)
                    }
                }

                if !step.detail.isEmpty {
                    Text(step.detail)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundColor(step.status == .running ? InoriTheme.textSecondary : InoriTheme.textMuted)
                        .lineLimit(step.status == .running ? 2 : 1)
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(step.status == .running ? rowColor.opacity(0.11) : Color.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(step.status == .running ? rowColor.opacity(0.35) : Color.clear, lineWidth: 0.7)
                )
        )
    }
}

// MARK: - Breathing Status Dot

private struct PulseDot: View {
    let color: Color
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !active)) { timeline in
            let p = (timeline.date.timeIntervalSinceReferenceDate * 0.9).truncatingRemainder(dividingBy: 1.0)
            ZStack {
                if active {
                    Circle()
                        .fill(color.opacity(0.45))
                        .frame(width: 12, height: 12)
                        .scaleEffect(0.75 + CGFloat(p) * 0.7)
                        .opacity((1.0 - p) * 0.85)
                }
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .shadow(color: color.opacity(0.8), radius: 3)
            }
            .frame(width: 12, height: 12)
        }
    }
}
