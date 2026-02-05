//
//  BreathingAuraView.swift
//  Hemory Watch App
//
//  v4.0 Breathing Aura - Calm listener interface
//  Replaces waveform with gentle breathing animation
//

import SwiftUI

// MARK: - Theme Colors
struct AuraTheme {
    static let deepBlue = Color(red: 0.11, green: 0.11, blue: 0.24)        // #1C1C3C
    static let midBlue = Color(red: 0.18, green: 0.18, blue: 0.29)         // #2D2D4A
    static let lavender = Color(red: 0.61, green: 0.54, blue: 0.65)        // #9B8AA5
    static let amber = Color(red: 0.83, green: 0.65, blue: 0.45)           // #D4A574
    static let softGreen = Color(red: 0.47, green: 0.71, blue: 0.47)       // #78B478

    static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [deepBlue, midBlue, deepBlue],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Shared Corner Button
struct AuraCornerButton: View {
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.15))
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(color.opacity(0.3), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Breathing Aura View (Main Recording Interface)
struct BreathingAuraView: View {
    @ObservedObject var viewModel: RecordingViewModel
    var onSwipeUp: (() -> Void)?

    // Digital Crown state for glow rotation control
    @State private var crownValue: Double = 0
    @State private var lastCrownValue: Double = 0
    @State private var crownRotationBoost: Double = 0  // 额外旋转量
    @FocusState private var isCrownFocused: Bool

    // Track press for long press detection
    @State private var pressStartTime: Date?
    @State private var lastActionTime: Date?  // 防双击：上次操作时间
    @State private var showStopHint = false   // 显示 "Hold 2s to stop" 提示
    @State private var hideHintTask: Task<Void, Never>?  // Task to hide hint after delay

    var body: some View {
        GeometryReader { geometry in
            let screenSize = min(geometry.size.width, geometry.size.height)
            let isActive = viewModel.isRecording && !viewModel.isPaused

            ZStack {
                // Background: 长按时逐渐变黑
                Color.black
                    .edgesIgnoringSafeArea(.all)

                if isActive {
                    AuraTheme.backgroundGradient
                        .edgesIgnoringSafeArea(.all)
                        .opacity(viewModel.isPreparingToStop ? 1 - viewModel.stopProgress : 1)
                }

                // Status dot at top
                VStack {
                    AuraStatusDot(isActive: isActive)
                        .padding(.top, 30)
                    Spacer()
                }

                // Center content: Clock with Aura glow overlay
                ZStack {
                    // Clock face - always shown
                    ClockFaceView(screenSize: screenSize)
                    
                    // Aura glow rings overlay - shown when recording
                    if isActive {
                        AuraGlowOverlay(
                            screenSize: screenSize,
                            crownRotationBoost: crownRotationBoost,
                            isPreparingToStop: viewModel.isPreparingToStop,
                            stopProgress: viewModel.stopProgress
                        )
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.5), value: isActive)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            handlePressStart()
                        }
                        .onEnded { _ in
                            handlePressEnd()
                        }
                )

                // Brand name at bottom (or hint when preparing to stop, or too short warning)
                VStack(spacing: 4) {
                    Spacer()
                    // Show "too short" hint after discarding short recording
                    if viewModel.showTooShortHint {
                        Text("Too short, discarded")
                            .font(.system(size: screenSize * 0.07, weight: .medium))
                            .foregroundColor(AuraTheme.amber)
                        Text("Min 10 seconds")
                            .font(.system(size: screenSize * 0.05, weight: .regular))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    // Only show hint when actively recording AND (user tapped OR holding to stop)
                    else if isActive && (showStopHint || viewModel.isPreparingToStop) {
                        // Show elapsed recording time
                        if viewModel.currentSegmentIndex > 0 {
                            // Multiple segments: show total time and current segment time
                            Text(formatElapsedTime(viewModel.totalSessionElapsedSeconds))
                                .font(.system(size: screenSize * 0.09, weight: .medium, design: .monospaced))
                                .foregroundColor(.white.opacity(0.9))
                            Text("Part \(viewModel.currentSegmentIndex + 1): \(formatElapsedTime(viewModel.elapsedSeconds))")
                                .font(.system(size: screenSize * 0.05, weight: .regular, design: .monospaced))
                                .foregroundColor(AuraTheme.lavender.opacity(0.8))
                        } else {
                            // First segment: just show elapsed time
                            Text(formatElapsedTime(viewModel.elapsedSeconds))
                                .font(.system(size: screenSize * 0.09, weight: .medium, design: .monospaced))
                                .foregroundColor(.white.opacity(0.9))
                        }
                        Text("Hold 2s to stop")
                            .font(.system(size: screenSize * 0.06, weight: .medium))
                            .foregroundColor(AuraTheme.amber)
                    } else {
                        Text("HEMORY")
                            .font(.system(size: screenSize * 0.07, weight: .light))
                            .tracking(3)
                            .foregroundColor(.white.opacity(isActive ? 0.4 : 0.2))
                    }
                }
                .padding(.bottom, screenSize * 0.15)
                .animation(.easeInOut(duration: 0.2), value: showStopHint)
                .animation(.easeInOut(duration: 0.2), value: viewModel.isPreparingToStop)
                .animation(.easeInOut(duration: 0.2), value: viewModel.showTooShortHint)
                .animation(.easeInOut(duration: 0.2), value: viewModel.currentSegmentIndex)

                // Sci-Fi Interruption Warning Overlay
                if viewModel.showInterruptionWarning {
                    SciFiWarningOverlay(
                        title: viewModel.interruptionType.title,
                        message: viewModel.interruptionType.message,
                        canResume: viewModel.interruptionType.canAutoResume && viewModel.autoResumeAfterInterruption,
                        recordingSaved: viewModel.interruptionType.recordingSaved,
                        onDismiss: {
                            viewModel.dismissWarningAndResume()
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 1.1)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.3), value: viewModel.showInterruptionWarning)
            .animation(.easeInOut(duration: 0.5), value: isActive)
        }
        .edgesIgnoringSafeArea(.all)
        .focusable(true)
        .focused($isCrownFocused)
        .digitalCrownRotation(
            $crownValue,
            from: -1000,
            through: 1000,
            sensitivity: .medium,
            isContinuous: true,
            isHapticFeedbackEnabled: true
        )
        .onChange(of: crownValue) { _, newValue in
            // 只在录音时响应旋钮
            let isActive = viewModel.isRecording && !viewModel.isPaused
            if isActive {
                let delta = newValue - lastCrownValue
                // 将旋钮增量转换为角度（放大效果）
                crownRotationBoost += delta * 30  // 30x 放大系数
            }
            lastCrownValue = newValue
        }
        .onAppear {
            isCrownFocused = true
        }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    // Swipe up to show file list
                    if value.translation.height < -30 {
                        onSwipeUp?()
                    }
                }
        )
    }

    // MARK: - Press Handlers

    /// 防双击最小间隔（秒）
    private let minActionInterval: TimeInterval = 0.8

    private func handlePressStart() {
        // Only handle first press (ignore continued drag)
        guard pressStartTime == nil else {
            print("🔵 [PRESS] onChanged ignored - already pressing")
            return
        }

        // 防双击：检查距离上次操作的时间间隔
        if let lastAction = lastActionTime {
            let timeSinceLastAction = Date().timeIntervalSince(lastAction)
            if timeSinceLastAction < minActionInterval {
                print("🔵 [PRESS] Ignored - too soon after last action (\(String(format: "%.2f", timeSinceLastAction))s < \(minActionInterval)s)")
                return
            }
        }

        pressStartTime = Date()
        print("🟢 [PRESS] Started at \(Date()), isRecording: \(viewModel.isRecording), isPaused: \(viewModel.isPaused)")

        // If recording (and not just started), show hint and start the long press timer
        // Skip if recording just started (< 1 second) to avoid showing hint immediately after tap to start
        if viewModel.isRecording && !viewModel.isPaused && viewModel.elapsedSeconds >= 1 {
            showStopHint = true
            print("🟢 [PRESS] Recording state - starting long press timer")
            viewModel.startLongPressTimer()
        } else {
            print("🟢 [PRESS] Not recording or just started - will handle on release")
        }
    }

    private func handlePressEnd() {
        defer {
            print("🔴 [PRESS] Cleared pressStartTime")
            pressStartTime = nil
        }

        guard let startTime = pressStartTime else {
            print("🔴 [PRESS] End ignored - no start time")
            return
        }

        let pressDuration = Date().timeIntervalSince(startTime)
        print("🔴 [PRESS] Ended after \(String(format: "%.2f", pressDuration))s, isRecording: \(viewModel.isRecording)")

        // 录音中松手：取消长按，延迟隐藏提示
        if viewModel.isRecording && !viewModel.isPaused {
            print("🔴 [PRESS] Released while recording - cancel long press, hide hint after 2s")
            viewModel.cancelLongPress()

            // Cancel previous hide task if any
            hideHintTask?.cancel()

            // Schedule new hide task after 2 seconds
            hideHintTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                showStopHint = false
                print("🔴 [PRESS] Hide hint after 2s delay")
            }
            return
        }

        // 非录音状态：短按才触发开始录音
        if pressDuration < 0.5 && !viewModel.isRecording {
            print("🔴 [PRESS] Short tap - starting recording")
            lastActionTime = Date()  // 记录操作时间，防止双击
            viewModel.startRecording()
        } else {
            print("🔴 [PRESS] Long press in non-recording state - no action")
        }
    }

    // MARK: - Time Formatting

    /// Format elapsed seconds as HH:MM:SS or MM:SS
    private func formatElapsedTime(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%02d:%02d", minutes, secs)
        }
    }
}

// MARK: - Aura Status Dot
struct AuraStatusDot: View {
    let isActive: Bool
    @State private var opacity: Double = 0.6

    var body: some View {
        Circle()
            .fill(isActive ? AuraTheme.amber : AuraTheme.lavender.opacity(0.5))
            .frame(width: 6, height: 6)
            .shadow(color: isActive ? AuraTheme.amber.opacity(0.5) : .clear, radius: 5)
            .opacity(opacity)
            .animation(.easeInOut(duration: 0.3), value: isActive)
            .onAppear {
                if isActive {
                    startPulse()
                }
            }
            .onChange(of: isActive) { _, newValue in
                if newValue {
                    startPulse()
                } else {
                    opacity = 0.5
                }
            }
    }

    private func startPulse() {
        withAnimation(
            Animation.easeInOut(duration: 3)
                .repeatForever(autoreverses: true)
        ) {
            opacity = 1.0
        }
    }
}

// MARK: - Aura Rings View (Breathing Animation with Moon Glow)
struct AuraRingsView: View {
    let isActive: Bool
    let screenSize: CGFloat
    var crownRotationBoost: Double = 0  // 旋钮额外旋转量
    var isPreparingToStop: Bool = false  // 长按停止中
    var stopProgress: Double = 0  // 长按进度 0-1

    // Animation states
    @State private var coreScale: CGFloat = 1.0
    @State private var baseRotation: Double = 180  // 基础旋转（自动动画）
    @State private var glowOpacity: Double = 0.6  // 未工作时较暗

    // 实际显示的旋转角度 = 基础旋转 + 旋钮加速
    private var glowRotation: Double {
        baseRotation + crownRotationBoost
    }

    var body: some View {
        let baseSize = screenSize * 0.8
        let coreSize = baseSize * 0.55  // 月球核心大小

        ZStack {
            // Moon Core with gradient (深蓝色月球 - 无泛光)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.10, green: 0.12, blue: 0.18),  // 中心稍亮
                            Color(red: 0.06, green: 0.08, blue: 0.14),  // 边缘更暗
                            Color(red: 0.03, green: 0.04, blue: 0.08)   // 最外边缘
                        ],
                        center: UnitPoint(x: 0.4, y: 0.35),
                        startRadius: 0,
                        endRadius: coreSize * 0.6
                    )
                )
                .frame(width: coreSize, height: coreSize)
                .scaleEffect(coreScale)
                .overlay(
                    // 月球表面纹理
                    MoonSurfaceTexture(size: coreSize)
                        .clipShape(Circle())
                )

            // Blue Arc Glow (底部弧形光晕 - 下弦月效果)
            // 长按停止时，光晕从正常弧线(40%)增长到完整圆环(100%)，但保持旋转
            MoonGlowArc(
                size: coreSize,
                glowColor: Color(red: 0.2, green: 0.5, blue: 1.0),
                progress: isPreparingToStop ? stopProgress : 0.0
            )
            .rotationEffect(.degrees(glowRotation))
            .opacity(glowOpacity)

            // Secondary glow layer for more depth (录音时更明显)
            if isActive {
                MoonGlowArc(
                    size: coreSize * 0.98,
                    glowColor: Color(red: 0.3, green: 0.6, blue: 1.0).opacity(0.6),
                    progress: isPreparingToStop ? stopProgress : 0.0
                )
                .rotationEffect(.degrees(glowRotation))
                .blur(radius: 2)
                .opacity(glowOpacity)
            }
        }
        .animation(.easeInOut(duration: 0.1), value: stopProgress)
        .onAppear {
            // 始终显示下弦月光晕（默认在底部）
            baseRotation = 180  // 底部位置
            if isActive {
                startGlowRotation()
                withAnimation(.easeInOut(duration: 0.5)) {
                    glowOpacity = 1.0
                }
            }
        }
        .onChange(of: isActive) { _, newValue in
            if newValue {
                // 开始录音：旋转 + 变亮
                startGlowRotation()
                withAnimation(.easeInOut(duration: 0.5)) {
                    glowOpacity = 1.0
                }
            } else {
                // 停止录音：停止旋转回到底部 + 变暗
                withAnimation(.easeOut(duration: 1.0)) {
                    baseRotation = 180  // 回到底部
                    glowOpacity = 0.6
                }
            }
        }
    }

    private func startGlowRotation() {
        // 从当前位置开始持续旋转动画
        withAnimation(
            Animation.linear(duration: 8.0)
                .repeatForever(autoreverses: false)
        ) {
            baseRotation = 180 + 360  // 从底部开始转一圈
        }
    }
}

// MARK: - Aura Glow Overlay (光晕叠加层 - 用于时钟上方)
struct AuraGlowOverlay: View {
    let screenSize: CGFloat
    var crownRotationBoost: Double = 0
    var isPreparingToStop: Bool = false
    var stopProgress: Double = 0

    @State private var baseRotation: Double = 180
    @State private var glowOpacity: Double = 0.0

    private var glowRotation: Double {
        baseRotation + crownRotationBoost
    }

    var body: some View {
        let clockSize = screenSize * 0.85

        ZStack {
            // Primary glow arc
            MoonGlowArc(
                size: clockSize,
                glowColor: Color(red: 0.2, green: 0.5, blue: 1.0),
                progress: isPreparingToStop ? stopProgress : 0.0
            )
            .rotationEffect(.degrees(glowRotation))
            .opacity(glowOpacity)

            // Secondary glow layer
            MoonGlowArc(
                size: clockSize * 0.98,
                glowColor: Color(red: 0.3, green: 0.6, blue: 1.0).opacity(0.6),
                progress: isPreparingToStop ? stopProgress : 0.0
            )
            .rotationEffect(.degrees(glowRotation))
            .blur(radius: 2)
            .opacity(glowOpacity)
        }
        .animation(.easeInOut(duration: 0.1), value: stopProgress)
        .onAppear {
            startGlowRotation()
            withAnimation(.easeInOut(duration: 0.5)) {
                glowOpacity = 1.0
            }
        }
    }

    private func startGlowRotation() {
        withAnimation(
            Animation.linear(duration: 8.0)
                .repeatForever(autoreverses: false)
        ) {
            baseRotation = 180 + 360
        }
    }
}

// MARK: - AppIcon Surface Texture (AppIcon图案)
struct MoonSurfaceTexture: View {
    let size: CGFloat

    var body: some View {
        Image("HemoryLogo")
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: size, height: size)
    }
}

// MARK: - Moon Glow Arc (月球边缘光晕弧线)
struct MoonGlowArc: View {
    let size: CGFloat
    let glowColor: Color
    var progress: Double = 0.0  // 0.0 = 正常弧线(40%), 1.0 = 完整圆环(100%)

    // 弧线长度：从 40% 增长到 100%
    private var arcLength: CGFloat {
        0.4 + 0.6 * CGFloat(progress)
    }

    private var innerArcLength: CGFloat {
        0.3 + 0.7 * CGFloat(progress)
    }

    var body: some View {
        ZStack {
            // Main glow arc - 使用原来的渐变效果
            Circle()
                .trim(from: 0, to: arcLength)
                .stroke(
                    AngularGradient(
                        colors: [
                            glowColor.opacity(0),
                            glowColor.opacity(0.3),
                            glowColor.opacity(0.8),
                            glowColor,
                            glowColor.opacity(0.8),
                            glowColor.opacity(0.3),
                            glowColor.opacity(0)
                        ],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * Double(arcLength))
                    ),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .frame(width: size, height: size)
                .shadow(color: glowColor, radius: 8)
                .shadow(color: glowColor.opacity(0.5), radius: 15)

            // Inner white glow
            Circle()
                .trim(from: 0, to: innerArcLength)
                .stroke(
                    AngularGradient(
                        colors: [
                            Color.white.opacity(0),
                            Color.white.opacity(0.5),
                            Color.white.opacity(0.8),
                            Color.white.opacity(0.5),
                            Color.white.opacity(0)
                        ],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * Double(innerArcLength))
                    ),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )
                .frame(width: size, height: size)
        }
        // 旋转使弧线居中在底部
        .rotationEffect(.degrees(90 + 180 * Double(1 - arcLength)))
    }
}

// MARK: - Sci-Fi Warning Overlay (Inspired by sci-fi movies)
struct SciFiWarningOverlay: View {
    let title: String
    let message: String
    let canResume: Bool
    let recordingSaved: Bool
    let onDismiss: () -> Void

    @State private var glitchOffset: CGFloat = 0
    @State private var scanlineOffset: CGFloat = 0
    @State private var blinkOpacity: Double = 1.0

    // Warning colors - red/orange sci-fi palette
    private let warningRed = Color(red: 1.0, green: 0.2, blue: 0.2)
    private let warningOrange = Color(red: 1.0, green: 0.5, blue: 0.1)
    private let terminalGreen = Color(red: 0.2, green: 1.0, blue: 0.4)
    private let cyberBlue = Color(red: 0.2, green: 0.6, blue: 1.0)

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)

            ZStack {
                // Dark translucent background with red tint
                Color.black.opacity(0.9)
                    .overlay(
                        warningRed.opacity(0.1)
                    )

                // Scanline effect
                VStack(spacing: 2) {
                    ForEach(0..<50, id: \.self) { _ in
                        Rectangle()
                            .fill(Color.white.opacity(0.02))
                            .frame(height: 1)
                    }
                }
                .offset(y: scanlineOffset)

                // Main warning content
                VStack(spacing: 6) {
                    // Warning icon - triangle with exclamation
                    ZStack {
                        // Outer glow
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: size * 0.12, weight: .bold))
                            .foregroundColor(warningRed)
                            .blur(radius: 6)
                            .opacity(0.5)

                        // Main icon
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: size * 0.12, weight: .bold))
                            .foregroundColor(warningOrange)
                    }
                    .offset(x: glitchOffset)

                    // Title with glitch effect
                    Text(title)
                        .font(.system(size: size * 0.08, weight: .heavy, design: .monospaced))
                        .foregroundColor(warningRed)
                        .tracking(2)
                        .shadow(color: warningRed, radius: 3)
                        .offset(x: -glitchOffset * 0.5)
                        .opacity(blinkOpacity)

                    // Divider line
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [.clear, warningOrange, warningOrange, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 1)
                        .padding(.horizontal, 20)

                    // Message
                    Text(message)
                        .font(.system(size: size * 0.05, weight: .medium, design: .monospaced))
                        .foregroundColor(terminalGreen)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .padding(.horizontal, 8)

                    // Status indicator - Recording saved or discarded
                    HStack(spacing: 4) {
                        Circle()
                            .fill(recordingSaved ? terminalGreen : warningOrange)
                            .frame(width: 5, height: 5)
                            .opacity(blinkOpacity)

                        Text(recordingSaved ? "RECORDING SAVED" : "RECORDING DISCARDED")
                            .font(.system(size: size * 0.035, weight: .regular, design: .monospaced))
                            .foregroundColor((recordingSaved ? terminalGreen : warningOrange).opacity(0.7))
                    }

                    Spacer().frame(height: 4)

                    // Action button - shows what will happen
                    Button(action: onDismiss) {
                        HStack(spacing: 6) {
                            Image(systemName: canResume ? "arrow.clockwise.circle.fill" : "checkmark.circle.fill")
                                .font(.system(size: size * 0.06))

                            Text(canResume ? "RESUME" : "OK")
                                .font(.system(size: size * 0.055, weight: .bold, design: .monospaced))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(canResume ? cyberBlue : terminalGreen)
                                .shadow(color: canResume ? cyberBlue.opacity(0.5) : terminalGreen.opacity(0.5), radius: 6)
                        )
                    }
                    .buttonStyle(.plain)

                    // Action hint - what happens when tapped
                    Text(canResume ? "Tap to start new recording" : "Tap to dismiss")
                        .font(.system(size: size * 0.032, weight: .regular))
                        .foregroundColor(.white.opacity(0.4))
                }

                // Corner brackets (sci-fi targeting reticle style)
                VStack {
                    HStack {
                        CornerBracket(corner: .topLeft, color: warningRed)
                        Spacer()
                        CornerBracket(corner: .topRight, color: warningRed)
                    }
                    Spacer()
                    HStack {
                        CornerBracket(corner: .bottomLeft, color: warningRed)
                        Spacer()
                        CornerBracket(corner: .bottomRight, color: warningRed)
                    }
                }
                .padding(6)
            }
        }
        .edgesIgnoringSafeArea(.all)
        .onAppear {
            startAnimations()
        }
    }

    private func startAnimations() {
        // Glitch effect
        withAnimation(
            Animation.easeInOut(duration: 0.1)
                .repeatForever(autoreverses: true)
        ) {
            glitchOffset = 2
        }

        // Scanline scroll
        withAnimation(
            Animation.linear(duration: 2.0)
                .repeatForever(autoreverses: false)
        ) {
            scanlineOffset = 100
        }

        // Blink effect
        withAnimation(
            Animation.easeInOut(duration: 0.5)
                .repeatForever(autoreverses: true)
        ) {
            blinkOpacity = 0.7
        }
    }
}

// Corner bracket for sci-fi frame
struct CornerBracket: View {
    enum Corner {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    let corner: Corner
    let color: Color

    var body: some View {
        let size: CGFloat = 12
        let thickness: CGFloat = 2

        ZStack {
            // Horizontal line
            Rectangle()
                .fill(color)
                .frame(width: size, height: thickness)
                .offset(
                    x: corner == .topLeft || corner == .bottomLeft ? size/2 - thickness/2 : -size/2 + thickness/2,
                    y: corner == .topLeft || corner == .topRight ? thickness/2 : -thickness/2
                )

            // Vertical line
            Rectangle()
                .fill(color)
                .frame(width: thickness, height: size)
                .offset(
                    x: corner == .topLeft || corner == .bottomLeft ? thickness/2 : -thickness/2,
                    y: corner == .topLeft || corner == .topRight ? size/2 - thickness/2 : -size/2 + thickness/2
                )
        }
        .frame(width: size, height: size)
    }
}

#Preview {
    BreathingAuraView(viewModel: RecordingViewModel())
}
