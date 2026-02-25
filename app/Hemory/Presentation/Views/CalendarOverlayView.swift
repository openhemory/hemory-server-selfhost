//
//  CalendarOverlayView.swift
//  Hemory
//
//  时间线日程叠加视图 — 蓝色线框块 + 右上角标题
//

import SwiftUI

struct CalendarOverlayView: View {
    let events: [CalendarEvent]
    let hourHeight: CGFloat
    var leadingOffset: CGFloat = 52
    
    var body: some View {
        ForEach(events) { event in
            eventBlock(event)
        }
        .allowsHitTesting(false)
    }
    
    private func eventBlock(_ event: CalendarEvent) -> some View {
        let cal = Calendar.current
        let startHour = cal.component(.hour, from: event.startDate)
        let startMinute = cal.component(.minute, from: event.startDate)
        let startMinutes = startHour * 60 + startMinute
        let yOffset = CGFloat(startMinutes) / 60.0 * hourHeight
        
        let height: CGFloat
        if event.isAllDay {
            height = 16
        } else {
            let durationMinutes = event.endDate.timeIntervalSince(event.startDate) / 60
            height = max(CGFloat(durationMinutes) / 60.0 * hourHeight, 16)
        }
        
        return RoundedRectangle(cornerRadius: 4)
            .strokeBorder(Color.hemoryBlue.opacity(0.6), lineWidth: 1)
            .overlay(alignment: .topTrailing) {
                Text(event.title)
                    .font(.system(size: 9))
                    .foregroundColor(.hemoryBlue)
                    .lineLimit(1)
                    .padding(3)
            }
            .frame(height: height)
            .padding(.leading, leadingOffset)
            .padding(.trailing, HemorySpacing.md)
            .offset(y: event.isAllDay ? 0 : yOffset)
    }
}
