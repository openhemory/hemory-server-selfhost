//
//  EnvironmentConfig.swift
//  Hemory
//
//  环境配置
//

import Foundation

final class EnvironmentConfig {
    static let shared = EnvironmentConfig()
    
    private init() {}
    
    var apiEndpoint: String {
        #if DEBUG
        return ProcessInfo.processInfo.environment["API_ENDPOINT"] ?? "https://hemory.net"
        #else
        return "https://api.hemory.app"
        #endif
    }
    
    var environment: String {
        #if DEBUG
        return "development"
        #else
        return "production"
        #endif
    }
    
    var tenantId: String {
        return "default"
    }
}
