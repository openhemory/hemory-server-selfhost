//
//  User.swift
//  Hemory
//
//  用户实体
//

import Foundation

struct User: Codable, Identifiable {
    let id: String
    let appleUserId: String
    var name: String?
    var email: String?
    let createdAt: Date
    
    init(appleUserId: String, name: String? = nil, email: String? = nil) {
        self.id = appleUserId
        self.appleUserId = appleUserId
        self.name = name
        self.email = email
        self.createdAt = Date()
    }
}
