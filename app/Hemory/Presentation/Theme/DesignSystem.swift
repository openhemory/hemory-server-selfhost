//
//  DesignSystem.swift
//  Hemory
//
//  设计系统 - 颜色、字体、间距
//

import SwiftUI

// MARK: - Colors
extension Color {
    static let hemoryBackground = Color(hex: "05050A")
    static let hemoryCard = Color(hex: "1A1A26")
    static let hemoryCardBorder = Color.white.opacity(0.1)
    static let hemoryGray800 = Color(hex: "1F2937")
    static let hemoryGray700 = Color(hex: "374151")
    static let hemoryGray600 = Color(hex: "4B5563")
    static let hemoryGray500 = Color(hex: "6B7280")
    static let hemoryGray400 = Color(hex: "9CA3AF")
    static let hemoryGray300 = Color(hex: "D1D5DB")
    static let hemoryBlue = Color(hex: "3B82F6")
    static let hemoryPurple = Color(hex: "8B5CF6")
    static let hemoryRed = Color(hex: "EF4444")
    static let hemoryGreen = Color(hex: "22C55E")
    static let hemoryYellow = Color(hex: "EAB308")
    
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

// MARK: - Gradients
extension LinearGradient {
    static let hemoryPrimaryGradient = LinearGradient(
        colors: [Color.hemoryPurple, Color.hemoryBlue],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let hemoryBlueGlow = LinearGradient(
        colors: [Color.hemoryBlue.opacity(0.6), Color.hemoryBlue.opacity(0.2)],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Typography
struct HemoryFont {
    static func title(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .bold) }
    static func headline(_ size: CGFloat = 18) -> Font { .system(size: size, weight: .semibold) }
    static func body(_ size: CGFloat = 14) -> Font { .system(size: size, weight: .regular) }
    static func caption(_ size: CGFloat = 12) -> Font { .system(size: size, weight: .medium) }
    static func small(_ size: CGFloat = 10) -> Font { .system(size: size, weight: .medium) }
}

// MARK: - Spacing
struct HemorySpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

// MARK: - Corner Radius
struct HemoryRadius {
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let full: CGFloat = 9999
}
