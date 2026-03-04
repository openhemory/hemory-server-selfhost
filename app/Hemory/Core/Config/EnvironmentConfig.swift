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
        switch ConnectionMode.current {
        case .cloud:
            #if DEBUG
            return ProcessInfo.processInfo.environment["API_ENDPOINT"] ?? "https://hemory.net"
            #else
            return "https://hemory.net"
            #endif
        case .selfhost:
            return KeychainService.shared.getSelfHostVaultURL() ?? "http://localhost:8034"
        }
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
