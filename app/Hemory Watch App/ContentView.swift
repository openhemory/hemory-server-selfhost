//
//  ContentView.swift
//  Hemory Watch App
//
//  主视图
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appState: WatchAppState
    @StateObject private var audioService = WatchAudioService.shared
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // 波形显示
                if audioService.isRecording {
                    WaveformView(levels: audioService.audioLevels, barColor: .red)
                        .frame(height: 40)
                        .padding(.horizontal)
                    
                    Text(formatDuration(audioService.recordingDuration))
                        .font(.caption)
                        .foregroundColor(.red)
                }
                
                // 录音按钮
                RecordButton(isRecording: $audioService.isRecording) {
                    Task { await toggleRecording() }
                }
                
                // 最近录音
                if !appState.recentConversations.isEmpty {
                    List(appState.recentConversations) { conversation in
                        ConversationRow(conversation: conversation)
                    }
                    .listStyle(.carousel)
                } else {
                    Text("暂无录音")
                        .foregroundColor(.gray)
                        .font(.caption)
                }
            }
            .navigationTitle("Hemory")
        }
        .onAppear { loadRecordings() }
    }
    
    private func toggleRecording() async {
        if audioService.isRecording {
            if let result = audioService.stopRecording() {
                appState.addRecording(result)
            }
        } else {
            do {
                _ = try await audioService.startRecording()
            } catch {
                LogManager.shared.error(.app, "Recording failed: \(error.localizedDescription)")
            }
        }
    }
    
    private func loadRecordings() {
        let recordings = audioService.listRecordings()
        appState.recentConversations = recordings.prefix(5).map { info in
            WatchConversation(id: info.id, title: info.url.lastPathComponent, date: info.createdAt, duration: 0)
        }
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

struct RecordButton: View {
    @Binding var isRecording: Bool
    var action: () -> Void
    
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isRecording ? Color.red : Color.blue)
                    .frame(width: 80, height: 80)
                
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ConversationRow: View {
    let conversation: WatchConversation
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(conversation.title)
                .font(.headline)
                .lineLimit(1)
            
            HStack {
                Text(conversation.date, style: .time)
                Text("·")
                Text("\(conversation.duration / 60)分钟")
            }
            .font(.caption2)
            .foregroundColor(.gray)
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(WatchAppState())
}
