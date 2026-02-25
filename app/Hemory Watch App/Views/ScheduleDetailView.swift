//
//  ScheduleDetailView.swift
//  Hemory Watch App
//
//  录音调度只读详情 — 仅在 iPhone 端修改
//

import SwiftUI

struct ScheduleDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var schedule: RecordingSchedule?
    
    var body: some View {
        ZStack {
            AuraTheme.backgroundGradient.ignoresSafeArea()
            
            VStack(spacing: 0) {
                HStack {
                    AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                        dismiss()
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, -30)
                .padding(.bottom, 6)
                
                ScrollView {
                    VStack(spacing: 10) {
                        if let schedule = schedule, schedule.enabled {
                            infoRow("Status", "Enabled")
                            infoRow("Repeat", schedule.repeatMode.displayName)
                            infoRow("Slot 1", schedule.timeSlot1.displayString)
                            if let slot2 = schedule.timeSlot2 {
                                infoRow("Slot 2", slot2.displayString)
                            }
                        } else {
                            infoRow("Status", "Off")
                        }
                        
                        Text("Edit on iPhone")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.3))
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
        .toolbar(.hidden)
        .onAppear {
            schedule = RecordingSchedule.load()
        }
    }
    
    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(AuraTheme.amber.opacity(0.85))
            Spacer()
            Text(value)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.6))
        }
        .padding(10)
        .background(Color.white.opacity(0.03))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AuraTheme.lavender.opacity(0.15), lineWidth: 1)
        )
    }
}
