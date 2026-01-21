//
//  Recording.swift
//  hearme Watch App
//
//  Recording data model
//

import Foundation

struct Recording: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let duration: Int // in seconds
    let startTime: Date
    let fileSize: String
    var isSynced: Bool

    init(id: UUID = UUID(), fileName: String, duration: Int, startTime: Date, fileSize: String, isSynced: Bool = false) {
        self.id = id
        self.fileName = fileName
        self.duration = duration
        self.startTime = startTime
        self.fileSize = fileSize
        self.isSynced = isSynced
    }
}
