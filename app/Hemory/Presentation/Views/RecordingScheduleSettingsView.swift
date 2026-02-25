//
//  RecordingScheduleSettingsView.swift
//  Hemory
//
//  录音调度设置界面 — 配置 Watch 自动录音时间规则
//

import SwiftUI

struct RecordingScheduleSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    
    @State private var schedule: RecordingSchedule = RecordingSchedule.load() ?? .defaultSchedule
    @State private var showSlot2 = false
    @State private var validationError: String?
    @State private var isSaving = false
    
    // DatePicker 绑定用的 Date
    @State private var slot1Start = Date()
    @State private var slot1End = Date()
    @State private var slot2Start = Date()
    @State private var slot2End = Date()
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                headerView
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: HemorySpacing.lg) {
                        enableSection
                        
                        if schedule.enabled {
                            repeatModeSection
                            timeSlot1Section
                            timeSlot2Section
                        }
                        
                        if let error = validationError {
                            Text(error)
                                .font(HemoryFont.small())
                                .foregroundColor(.hemoryRed)
                                .padding(.horizontal, 4)
                        }
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.bottom, HemorySpacing.xxl)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            schedule = RecordingSchedule.load() ?? .defaultSchedule
            showSlot2 = schedule.timeSlot2 != nil
            syncDatesFromSchedule()
        }
    }
    
    // MARK: - Header
    
    private var headerView: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
            Spacer()
            Text("录音调度")
                .font(HemoryFont.headline(18))
                .foregroundColor(.white)
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - Enable Toggle
    
    private var enableSection: some View {
        CardView {
            Toggle(isOn: $schedule.enabled) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("启用调度")
                        .font(HemoryFont.body())
                        .foregroundColor(.white)
                    Text("Watch 将在设定时间自动开始和停止录音")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            }
            .tint(.hemoryGreen)
            .onChange(of: schedule.enabled) { _, _ in saveSchedule() }
        }
    }
    
    // MARK: - Repeat Mode
    
    private var repeatModeSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("重复")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView {
                Picker("重复模式", selection: $schedule.repeatMode) {
                    ForEach(RepeatMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: schedule.repeatMode) { _, _ in saveSchedule() }
            }
        }
    }
    
    // MARK: - Time Slot 1
    
    private var timeSlot1Section: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("时间段 1")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView {
                VStack(spacing: 12) {
                    timeRow(label: "开始", date: $slot1Start) { newDate in
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                        schedule.timeSlot1.startHour = comps.hour ?? 0
                        schedule.timeSlot1.startMinute = comps.minute ?? 0
                        saveSchedule()
                    }
                    
                    Divider().background(Color.hemoryGray800)
                    
                    timeRow(label: "结束", date: $slot1End) { newDate in
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                        schedule.timeSlot1.endHour = comps.hour ?? 0
                        schedule.timeSlot1.endMinute = comps.minute ?? 0
                        saveSchedule()
                    }
                }
            }
        }
    }
    
    // MARK: - Time Slot 2
    
    private var timeSlot2Section: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            if !showSlot2 && schedule.timeSlot2 == nil {
                Button {
                    withAnimation {
                        showSlot2 = true
                        schedule.timeSlot2 = TimeSlot(startHour: 13, startMinute: 0, endHour: 18, endMinute: 0)
                        syncDatesFromSchedule()
                        saveSchedule()
                    }
                } label: {
                    HStack {
                        Image(systemName: "plus.circle.fill")
                            .foregroundColor(.hemoryBlue)
                        Text("添加时间段 2")
                            .font(HemoryFont.body())
                            .foregroundColor(.hemoryBlue)
                    }
                    .padding(.horizontal, 4)
                }
            } else if showSlot2 || schedule.timeSlot2 != nil {
                HStack {
                    Text("时间段 2")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                        .padding(.horizontal, 4)
                    
                    Spacer()
                    
                    Button {
                        withAnimation {
                            showSlot2 = false
                            schedule.timeSlot2 = nil
                            saveSchedule()
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundColor(.hemoryRed.opacity(0.7))
                    }
                }
                
                CardView {
                    VStack(spacing: 12) {
                        timeRow(label: "开始", date: $slot2Start) { newDate in
                            let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                            schedule.timeSlot2?.startHour = comps.hour ?? 0
                            schedule.timeSlot2?.startMinute = comps.minute ?? 0
                            saveSchedule()
                        }
                        
                        Divider().background(Color.hemoryGray800)
                        
                        timeRow(label: "结束", date: $slot2End) { newDate in
                            let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                            schedule.timeSlot2?.endHour = comps.hour ?? 0
                            schedule.timeSlot2?.endMinute = comps.minute ?? 0
                            saveSchedule()
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - Helpers
    
    private func timeRow(label: String, date: Binding<Date>, onChange: @escaping (Date) -> Void) -> some View {
        HStack {
            Text(label)
                .font(HemoryFont.body())
                .foregroundColor(.white)
            
            Spacer()
            
            DatePicker("", selection: date, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .tint(.hemoryBlue)
                .onChange(of: date.wrappedValue) { _, newValue in
                    onChange(newValue)
                }
        }
    }
    
    private func syncDatesFromSchedule() {
        slot1Start = dateFrom(hour: schedule.timeSlot1.startHour, minute: schedule.timeSlot1.startMinute)
        slot1End = dateFrom(hour: schedule.timeSlot1.endHour, minute: schedule.timeSlot1.endMinute)
        
        if let slot2 = schedule.timeSlot2 {
            showSlot2 = true
            slot2Start = dateFrom(hour: slot2.startHour, minute: slot2.startMinute)
            slot2End = dateFrom(hour: slot2.endHour, minute: slot2.endMinute)
        }
    }
    
    private func dateFrom(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps) ?? Date()
    }
    
    private func saveSchedule() {
        // 关闭调度时绕过时段校验，确保 enabled=false 能立即保存/同步
        if !schedule.enabled {
            validationError = nil
            Task {
                await UserConfigService.shared.saveSchedule(schedule)
            }
            return
        }
        
        validationError = schedule.validationError
        guard schedule.isValid else { return }
        
        Task {
            await UserConfigService.shared.saveSchedule(schedule)
        }
    }
}
