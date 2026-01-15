//
//  SRTParser.swift
//  Hemory
//
//  SRT 字幕文件解析器
//

import Foundation

class SRTParser {
    static let shared = SRTParser()
    
    private init() {}
    
    // MARK: - Parsing
    
    func parse(_ content: String) -> [SRTEntry] {
        var entries: [SRTEntry] = []
        let blocks = content.components(separatedBy: "\n\n")
        
        for block in blocks {
            if let entry = parseBlock(block.trimmingCharacters(in: .whitespacesAndNewlines)) {
                entries.append(entry)
            }
        }
        
        return entries
    }
    
    func parseFile(at url: URL) throws -> [SRTEntry] {
        let content = try String(contentsOf: url, encoding: .utf8)
        return parse(content)
    }
    
    private func parseBlock(_ block: String) -> SRTEntry? {
        let lines = block.components(separatedBy: .newlines)
        guard lines.count >= 3 else { return nil }
        
        // 第一行：序号
        guard let index = Int(lines[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        
        // 第二行：时间戳
        let timeLine = lines[1]
        guard let (startTime, endTime) = parseTimestamp(timeLine) else { return nil }
        
        // 剩余行：文本内容（可能包含说话人标签）
        let textLines = lines[2...].joined(separator: "\n")
        let (speaker, text) = extractSpeaker(from: textLines)
        
        return SRTEntry(
            index: index,
            startTime: startTime,
            endTime: endTime,
            text: text,
            speaker: speaker
        )
    }
    
    private func parseTimestamp(_ line: String) -> (TimeInterval, TimeInterval)? {
        let parts = line.components(separatedBy: " --> ")
        guard parts.count == 2 else { return nil }
        
        guard let start = parseTime(parts[0].trimmingCharacters(in: .whitespaces)),
              let end = parseTime(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        
        return (start, end)
    }
    
    private func parseTime(_ timeStr: String) -> TimeInterval? {
        // 格式: HH:MM:SS,mmm 或 HH:MM:SS.mmm
        let normalized = timeStr.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.components(separatedBy: ":")
        guard parts.count == 3 else { return nil }
        
        guard let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else {
            return nil
        }
        
        return hours * 3600 + minutes * 60 + seconds
    }
    
    private func extractSpeaker(from text: String) -> (String?, String) {
        // 常见格式: "Speaker_1: 文本内容" 或 "[Speaker_1] 文本内容"
        let patterns = [
            #"^(Speaker_\d+):\s*(.+)$"#,
            #"^\[(Speaker_\d+)\]\s*(.+)$"#,
            #"^(\w+):\s*(.+)$"#
        ]
        
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let speakerRange = Range(match.range(at: 1), in: text),
                   let textRange = Range(match.range(at: 2), in: text) {
                    return (String(text[speakerRange]), String(text[textRange]))
                }
            }
        }
        
        return (nil, text)
    }
    
    // MARK: - Generation
    
    func generate(from entries: [SRTEntry]) -> String {
        entries.map { entry in
            let startStr = formatTime(entry.startTime)
            let endStr = formatTime(entry.endTime)
            var text = entry.text
            if let speaker = entry.speaker {
                text = "\(speaker): \(text)"
            }
            return "\(entry.index)\n\(startStr) --> \(endStr)\n\(text)"
        }.joined(separator: "\n\n")
    }
    
    private func formatTime(_ time: TimeInterval) -> String {
        let hours = Int(time / 3600)
        let minutes = Int((time.truncatingRemainder(dividingBy: 3600)) / 60)
        let seconds = time.truncatingRemainder(dividingBy: 60)
        return String(format: "%02d:%02d:%06.3f", hours, minutes, seconds).replacingOccurrences(of: ".", with: ",")
    }
    
    // MARK: - Speaker Extraction
    
    func extractSpeakers(from entries: [SRTEntry]) -> [String] {
        Array(Set(entries.compactMap { $0.speaker })).sorted()
    }
    
    func groupBySpeaker(_ entries: [SRTEntry]) -> [String: [SRTEntry]] {
        Dictionary(grouping: entries.filter { $0.speaker != nil }, by: { $0.speaker! })
    }
    
    func getTextForSpeaker(_ speaker: String, from entries: [SRTEntry]) -> String {
        entries.filter { $0.speaker == speaker }.map { $0.text }.joined(separator: " ")
    }
    
    // MARK: - Time-based Operations
    
    func getEntries(from startTime: TimeInterval, to endTime: TimeInterval, in entries: [SRTEntry]) -> [SRTEntry] {
        entries.filter { $0.startTime >= startTime && $0.endTime <= endTime }
    }
    
    func getEntry(at time: TimeInterval, in entries: [SRTEntry]) -> SRTEntry? {
        entries.first { $0.startTime <= time && $0.endTime >= time }
    }
}

// MARK: - Models

struct SRTEntry: Identifiable {
    let index: Int
    let startTime: TimeInterval
    let endTime: TimeInterval
    let text: String
    let speaker: String?
    
    var id: Int { index }
    var duration: TimeInterval { endTime - startTime }
}
