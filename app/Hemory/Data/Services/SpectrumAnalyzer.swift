//
//  SpectrumAnalyzer.swift
//  Hemory
//
//  轻量实时波形生成器 — 基于 AVAudioRecorder metering
//  低 CPU 设计：15fps Timer + 最小化数组操作
//

import Foundation
import Combine
import os

final class SpectrumAnalyzer {

    let waveformSubject = CurrentValueSubject<[Float], Never>([])

    // 保留接口兼容
    let spectrumSubject = CurrentValueSubject<[Float], Never>([])

    private let waveformLength: Int
    private let bandCount: Int
    private var timer: Timer?
    private var isRunning = false
    private var waveformBuffer: [Float]
    private var getLevel: (() -> (avg: Float, peak: Float))?

    private var recentMax: Float = 0.01
    private var gainDecay: Float = 0.995
    private var voiceBandMeter: VoiceBandMeter?
    private var voiceLevelCancellable: AnyCancellable?
    private var _latestVoiceLevel: Float = -160
    private let voiceLevelLock = OSAllocatedUnfairLock()
    private var latestVoiceLevel: Float {
        get { voiceLevelLock.withLock { _latestVoiceLevel } }
        set { voiceLevelLock.withLock { _latestVoiceLevel = newValue } }
    }

    init(bandCount: Int = 32, waveformLength: Int = 48) {
        self.bandCount = bandCount
        self.waveformLength = waveformLength
        self.waveformBuffer = Array(repeating: 0, count: waveformLength)
    }

    func attachRecorder(_ recorder: AnyObject?, levelProvider: @escaping () -> Float) {
        self.getLevel = {
            let avg = levelProvider()
            return (avg: avg, peak: avg + 3)
        }
    }

    func attachRecorderDual(_ recorder: AnyObject?,
                            levelProvider: @escaping () -> (avg: Float, peak: Float)) {
        self.getLevel = levelProvider
    }

    func attachVoiceBandMeter(_ meter: VoiceBandMeter) {
        voiceBandMeter = meter
        voiceLevelCancellable = meter.levelSubject
            .sink { [weak self] level in
                self?.latestVoiceLevel = level
            }
    }

    func detachVoiceBandMeter() {
        voiceLevelCancellable?.cancel()
        voiceLevelCancellable = nil
        voiceBandMeter = nil
        latestVoiceLevel = -160
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        waveformBuffer = Array(repeating: 0, count: waveformLength)
        recentMax = 0.01

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func stop() {
        guard isRunning else { return }
        timer?.invalidate()
        timer = nil
        isRunning = false
        detachVoiceBandMeter()

        let zero = Array(repeating: Float(0), count: waveformLength)
        waveformBuffer = zero
        waveformSubject.send(zero)
        spectrumSubject.send([])
    }

    private func tick() {
        let db: Float
        if voiceBandMeter != nil {
            db = max(-60, min(0, latestVoiceLevel))
        } else {
            guard let getLevel = getLevel else { return }
            let levels = getLevel()
            db = max(-60, min(0, levels.avg))
        }
        // dB -> 线性，/40 比 /20 更敏感
        let linear = powf(10, db / 40)

        // 简易自适应增益：追踪近期峰值
        if linear > recentMax { recentMax = linear }
        recentMax *= gainDecay
        recentMax = max(recentMax, 0.01)
        let gain = min(0.85 / recentMax, 5.0)
        let value = min(1.0, linear * gain)

        // 滚动 buffer：直接用 replaceSubrange 避免 removeFirst + append
        waveformBuffer.replaceSubrange(0..<(waveformLength - 1),
                                       with: waveformBuffer[1..<waveformLength])
        waveformBuffer[waveformLength - 1] = value
        waveformSubject.send(waveformBuffer)
    }
}
