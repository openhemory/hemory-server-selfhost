//
//  ConnectionMode.swift
//  Hemory
//
//  selfhost/cloud 连接模式
//

import Foundation

enum ConnectionMode: String, Codable {
    case cloud
    case selfhost
}

extension ConnectionMode {
    private static let key = "hemory_connection_mode"
    
    static var current: ConnectionMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: key),
                  let mode = ConnectionMode(rawValue: raw) else { return .cloud }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }
}
