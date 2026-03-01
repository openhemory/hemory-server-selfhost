//
//  VoiceBandMeter.swift
//  Hemory
//
//  人声频段能量提取 — 基于 AVAudioEngine + vDSP FFT
//  仅计算 85Hz–3000Hz 频段的 RMS，用于驱动波形显示
//

import Foundation
import AVFoundation
import Accelerate
import Combine

final class VoiceBandMeter {

    let levelSubject = CurrentValueSubject<Float, Never>(-160)

    private let voiceLowFreq: Float = 85
    private let voiceHighFreq: Float = 3000
    private let fftSize = 1024

    private var audioEngine: AVAudioEngine?
    private var isRunning = false

    // FFT 预分配
    private var fftSetup: FFTSetup?
    private var log2n: vDSP_Length = 0
    private var window: [Float] = []
    private var realPart: [Float] = []
    private var imagPart: [Float] = []

    init() {
        log2n = vDSP_Length(log2(Float(fftSize)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        realPart = [Float](repeating: 0, count: fftSize / 2)
        imagPart = [Float](repeating: 0, count: fftSize / 2)
    }

    deinit {
        stop()
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        let sampleRate = Float(format.sampleRate)

        let lowBin = Int(ceil(voiceLowFreq * Float(fftSize) / sampleRate))
        let highBin = Int(floor(voiceHighFreq * Float(fftSize) / sampleRate))
        let binRange = max(lowBin, 0)...min(highBin, fftSize / 2 - 1)

        inputNode.installTap(onBus: 0, bufferSize: AVAudioFrameCount(fftSize), format: format) { [weak self] buffer, _ in
            self?.processBuffer(buffer, binRange: binRange)
        }

        do {
            try engine.start()
            audioEngine = engine
            isRunning = true
            return true
        } catch {
            inputNode.removeTap(onBus: 0)
            print("[VoiceBandMeter] engine start failed: \(error)")
            return false
        }
    }

    func stop() {
        guard isRunning, let engine = audioEngine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        audioEngine = nil
        isRunning = false
        levelSubject.send(-160)
    }

    private func processBuffer(_ buffer: AVAudioPCMBuffer, binRange: ClosedRange<Int>) {
        guard let setup = fftSetup,
              let channelData = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        let n = min(frameCount, fftSize)

        // 加窗
        var windowed = [Float](repeating: 0, count: fftSize)
        vDSP_vmul(channelData, 1, window, 1, &windowed, 1, vDSP_Length(n))

        // 拆分为实部/虚部（packed format）
        var localReal = realPart
        var localImag = imagPart
        windowed.withUnsafeBufferPointer { ptr in
            var split = DSPSplitComplex(realp: &localReal, imagp: &localImag)
            ptr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complexPtr in
                vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
            }
        }

        // FFT
        var split = DSPSplitComplex(realp: &localReal, imagp: &localImag)
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

        // 计算人声频段的功率
        var sumPower: Float = 0
        let count = binRange.count
        guard count > 0 else { return }

        for i in binRange {
            sumPower += localReal[i] * localReal[i] + localImag[i] * localImag[i]
        }

        let meanPower = sumPower / Float(count)
        let rms = sqrtf(meanPower) / Float(fftSize)
        let db = rms > 0 ? 20 * log10f(rms) : -160

        levelSubject.send(max(-160, min(0, db)))
    }
}
