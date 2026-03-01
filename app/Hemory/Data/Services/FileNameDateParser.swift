//
//  FileNameDateParser.swift
//  Hemory
//
//  从文件名中模糊匹配日期时间信息
//

import Foundation

struct FileNameDateParser {
    
    /// 尝试从文件名中解析日期时间，返回 nil 表示无法识别
    static func parse(_ fileName: String) -> Date? {
        let name = fileName.replacingOccurrences(of: "\\.[^.]+$", with: "", options: .regularExpression)
        
        for rule in rules {
            if let match = try? rule.regex.firstMatch(in: name),
               let date = rule.extract(match, name) {
                return date
            }
        }
        return nil
    }
    
    // MARK: - Rules
    
    private struct Rule {
        let regex: Regex<AnyRegexOutput>
        let extract: (Regex<AnyRegexOutput>.Match, String) -> Date?
    }
    
    private static let calendar = Calendar.current
    
    private static let rules: [Rule] = [
        // yyyyMMdd_HHmmss / yyyyMMdd-HHmmss / yyyyMMddHHmmss (with optional prefix like IMG_ VID_ REC_ voice_ audio_)
        Rule(
            regex: try! Regex("(20\\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\\d|3[01])[_\\-\\s]?([01]\\d|2[0-3])([0-5]\\d)([0-5]\\d)"),
            extract: { match, _ in
                buildDate(from: match, indices: [1, 2, 3, 4, 5, 6])
            }
        ),
        // yyyy-MM-dd_HH-mm-ss / yyyy-MM-dd HH:mm:ss / yyyy-MM-ddTHH:mm:ss
        Rule(
            regex: try! Regex("(20\\d{2})[\\-\\.](0[1-9]|1[0-2])[\\-\\.](0[1-9]|[12]\\d|3[01])[T_\\s]+([01]\\d|2[0-3])[\\-\\.:h]([0-5]\\d)[\\-\\.:m]([0-5]\\d)"),
            extract: { match, _ in
                buildDate(from: match, indices: [1, 2, 3, 4, 5, 6])
            }
        ),
        // yyyy-MM-dd HH.mm.ss (macOS Screen Recording / iOS 语音备忘录)
        Rule(
            regex: try! Regex("(20\\d{2})[\\-\\.](0[1-9]|1[0-2])[\\-\\.](0[1-9]|[12]\\d|3[01])[\\s_]+(?:at\\s+)?([01]\\d|2[0-3])\\.([0-5]\\d)\\.([0-5]\\d)"),
            extract: { match, _ in
                buildDate(from: match, indices: [1, 2, 3, 4, 5, 6])
            }
        ),
        // yyyy-MM-dd HH:mm (no seconds)
        Rule(
            regex: try! Regex("(20\\d{2})[\\-\\.](0[1-9]|1[0-2])[\\-\\.](0[1-9]|[12]\\d|3[01])[T_\\s]+([01]\\d|2[0-3])[\\-\\.:h]([0-5]\\d)"),
            extract: { match, _ in
                buildDate(from: match, indices: [1, 2, 3, 4, 5], defaultSecond: 0)
            }
        ),
        // yyyyMMdd only (no time)
        Rule(
            regex: try! Regex("(20\\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\\d|3[01])"),
            extract: { match, _ in
                buildDate(from: match, indices: [1, 2, 3], defaultHour: 0, defaultMinute: 0, defaultSecond: 0)
            }
        ),
        // yyyy-MM-dd / yyyy.MM.dd only (no time)
        Rule(
            regex: try! Regex("(20\\d{2})[\\-\\.](0[1-9]|1[0-2])[\\-\\.](0[1-9]|[12]\\d|3[01])"),
            extract: { match, _ in
                buildDate(from: match, indices: [1, 2, 3], defaultHour: 0, defaultMinute: 0, defaultSecond: 0)
            }
        ),
    ]
    
    // MARK: - Helpers
    
    private static func buildDate(
        from match: Regex<AnyRegexOutput>.Match,
        indices: [Int],
        defaultHour: Int? = nil,
        defaultMinute: Int? = nil,
        defaultSecond: Int? = nil
    ) -> Date? {
        func intAt(_ i: Int) -> Int? {
            guard i < match.output.count else { return nil }
            guard let sub = match.output[i].substring else { return nil }
            return Int(sub)
        }
        
        guard indices.count >= 3,
              let year = intAt(indices[0]),
              let month = intAt(indices[1]),
              let day = intAt(indices[2]) else { return nil }
        
        let hour = indices.count > 3 ? intAt(indices[3]) : defaultHour
        let minute = indices.count > 4 ? intAt(indices[4]) : defaultMinute
        let second = indices.count > 5 ? intAt(indices[5]) : defaultSecond
        
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour ?? 0
        components.minute = minute ?? 0
        components.second = second ?? 0
        components.timeZone = .current
        
        return calendar.date(from: components)
    }
}
