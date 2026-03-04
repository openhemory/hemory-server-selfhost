//
//  BiometricAuthService.swift
//  Hemory
//
//  生物识别认证服务 — Face ID / Touch ID
//

import Foundation
import LocalAuthentication

final class BiometricAuthService {
    static let shared = BiometricAuthService()
    
    private init() {}
    
    // MARK: - Biometric Availability
    
    /// 检查设备是否支持生物识别
    func isBiometricAvailable() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }
    
    /// 获取生物识别类型
    func biometricType() -> BiometricType {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .none
        }
        
        switch context.biometryType {
        case .faceID:
            return .faceID
        case .touchID:
            return .touchID
        case .opticID:
            return .opticID
        case .none:
            return .none
        @unknown default:
            return .none
        }
    }
    
    // MARK: - Authentication
    
    /// 执行生物识别验证
    func authenticate(reason: String = "验证以继续") async throws -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            if let error = error {
                throw BiometricError.notAvailable(error.localizedDescription)
            }
            throw BiometricError.notAvailable("生物识别不可用")
        }
        
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            )
            return success
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                throw BiometricError.canceled
            case .userFallback:
                throw BiometricError.fallback
            case .biometryNotAvailable:
                throw BiometricError.notAvailable("生物识别不可用")
            case .biometryNotEnrolled:
                throw BiometricError.notEnrolled
            case .biometryLockout:
                throw BiometricError.lockout
            default:
                throw BiometricError.failed(error.localizedDescription)
            }
        } catch {
            throw BiometricError.failed(error.localizedDescription)
        }
    }
}

// MARK: - Types

enum BiometricType {
    case none
    case touchID
    case faceID
    case opticID
    
    var displayName: String {
        switch self {
        case .none: return "无"
        case .touchID: return "Touch ID"
        case .faceID: return "Face ID"
        case .opticID: return "Optic ID"
        }
    }
}

enum BiometricError: Error, LocalizedError {
    case notAvailable(String)
    case notEnrolled
    case lockout
    case canceled
    case fallback
    case failed(String)
    
    var errorDescription: String? {
        switch self {
        case .notAvailable(let message):
            return message
        case .notEnrolled:
            return "未设置生物识别"
        case .lockout:
            return "生物识别已锁定，请使用密码"
        case .canceled:
            return "用户取消"
        case .fallback:
            return "用户选择使用密码"
        case .failed(let message):
            return "验证失败：\(message)"
        }
    }
}
