//
//  AuraAudioPlayer.swift
//  Hemory Watch App
//

import Foundation
import AVFoundation
import Combine

class AuraAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var currentTime: Int = 0
    @Published var didFinishPlaying = false
    @Published var playbackError: String?
    
    private var audioPlayer: AVAudioPlayer?
    private var timer: Timer?
    
    override init() {
        super.init()
    }
    
    func play(url: URL) {
        // 清除之前的错误
        playbackError = nil
        
        // 诊断：检查文件是否存在
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            print("❌ [AuraAudioPlayer] File not found: \(url.path)")
            
            // 检查临时文件是否存在（以 _ 开头）
            let directory = url.deletingLastPathComponent()
            let fileName = url.lastPathComponent
            let tempFileName = "_\(fileName)"
            let tempURL = directory.appendingPathComponent(tempFileName)
            if fm.fileExists(atPath: tempURL.path) {
                print("⚠️ [AuraAudioPlayer] Found temp file instead: \(tempURL.path)")
                print("   Recording may not have been finalized properly")
            }
            
            // 列出目录中的文件
            if let files = try? fm.contentsOfDirectory(atPath: directory.path) {
                print("📂 [AuraAudioPlayer] Files in directory:")
                for file in files.prefix(10) {
                    print("   - \(file)")
                }
                if files.count > 10 {
                    print("   ... and \(files.count - 10) more")
                }
            }
            
            playbackError = "File not found"
            return
        }
        
        // 诊断：检查文件大小
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            print("📁 [AuraAudioPlayer] File size: \(size) bytes")
            if size == 0 {
                print("❌ [AuraAudioPlayer] File is empty")
                playbackError = "File is empty"
                return
            }
        }
        
        do {
            let audioSession = AVAudioSession.sharedInstance()
            
            // 使用 playAndRecord 允许录音和播放同时进行
            // 不要调用 setActive - 让现有的 session 继续工作
            if audioSession.category != .playAndRecord {
                try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
            }
            try audioSession.setActive(true, options: [])
            
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.delegate = self
            audioPlayer?.prepareToPlay()
            
            if audioPlayer?.play() == true {
                isPlaying = true
                didFinishPlaying = false
                startTimer()
                print("▶️ [AuraAudioPlayer] Playing: \(url.lastPathComponent)")
            } else {
                throw NSError(domain: "AuraAudioPlayer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to start playback"])
            }
        } catch {
            let nsError = error as NSError
            print("❌ [AuraAudioPlayer] Error playing audio: \(error)")
            print("   Domain: \(nsError.domain), Code: \(nsError.code)")
            print("   File: \(url.path)")
            playbackError = "Cannot play audio"
            cleanup()
        }
    }
    
    func pause() {
        audioPlayer?.pause()
        isPlaying = false
        stopTimer()
    }
    
    func resume() {
        if audioPlayer?.play() == true {
            isPlaying = true
            startTimer()
        }
    }
    
    func stop() {
        audioPlayer?.stop()
        cleanup()
    }
    
    func seek(to time: TimeInterval) {
        audioPlayer?.currentTime = time
        currentTime = Int(time)
    }
    
    private func cleanup() {
        stopTimer()
        audioPlayer = nil
        isPlaying = false
        currentTime = 0
        // 不要 deactivate session - 让录音继续使用
    }
    
    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, let player = self.audioPlayer else { return }
            self.currentTime = Int(player.currentTime)
        }
    }
    
    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
    
    // MARK: - AVAudioPlayerDelegate
    
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.isPlaying = false
            self.didFinishPlaying = true
            self.stopTimer()
            self.audioPlayer = nil
            print("✅ [AuraAudioPlayer] Playback finished")
        }
    }
    
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async {
            print("❌ [AuraAudioPlayer] Decode error: \(error?.localizedDescription ?? "unknown")")
            self.playbackError = "Playback error"
            self.isPlaying = false
            self.stopTimer()
            self.audioPlayer = nil
        }
    }
}
