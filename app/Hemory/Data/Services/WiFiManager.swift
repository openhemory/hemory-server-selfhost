//
//  WiFiManager.swift
//  Hemory
//
//  WiFi Direct connection manager for Turbo sync mode
//  参考 hearme 项目实现
//

import Foundation
import Network
import Combine
import SystemConfiguration.CaptiveNetwork
import CoreLocation

/// WiFi Direct connection manager for fast file transfers
@MainActor
final class WiFiManager: NSObject, ObservableObject {
    static let shared = WiFiManager()

    // Server configuration (device acts as WiFi hotspot)
    private let serverIP = "192.168.43.1"
    private let dataPort: UInt16 = 3005
    private let commandPort: UInt16 = 3006
    private let connectionTimeout: TimeInterval = 5.0

    // Connection state
    @Published private(set) var isConnected = false
    @Published private(set) var connectionStatus: ConnectionStatus = .disconnected
    @Published private(set) var currentSSID: String?

    // Location manager for WiFi SSID access
    private let locationManager = CLLocationManager()

    private var dataConnection: NWConnection?
    private var commandConnection: NWConnection?

    private let dataSubject = PassthroughSubject<Data, Never>()
    private let commandSubject = PassthroughSubject<Data, Never>()

    var dataStream: AnyPublisher<Data, Never> {
        dataSubject.eraseToAnyPublisher()
    }

    var commandStream: AnyPublisher<Data, Never> {
        commandSubject.eraseToAnyPublisher()
    }

    enum ConnectionStatus {
        case disconnected
        case connecting
        case connected
        case failed(Error)
    }

    enum WiFiError: LocalizedError {
        case connectionFailed(String)
        case notConnected
        case sendFailed
        case timeout
        case locationPermissionDenied
        case ssidNotAvailable

        var errorDescription: String? {
            switch self {
            case .connectionFailed(let reason):
                return "WiFi connection failed: \(reason)"
            case .notConnected:
                return "Not connected to WiFi"
            case .sendFailed:
                return "Failed to send data"
            case .timeout:
                return "Connection timeout"
            case .locationPermissionDenied:
                return "Location permission is required to get WiFi SSID"
            case .ssidNotAvailable:
                return "Unable to retrieve WiFi SSID"
            }
        }
    }

    private override init() {
        super.init()
        setupLocationManager()
    }

    // MARK: - Location & WiFi SSID

    private func setupLocationManager() {
        locationManager.delegate = self
    }

    /// Request location permission (required for WiFi SSID access on iOS 13+)
    func requestLocationPermission() {
        let status = locationManager.authorizationStatus

        switch status {
        case .notDetermined:
            print("📍 Requesting location permission for WiFi SSID access...")
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            print("⚠️ Location permission denied - cannot access WiFi SSID")
        case .authorizedWhenInUse, .authorizedAlways:
            print("✅ Location permission already granted")
        @unknown default:
            break
        }
    }

    /// Get current WiFi SSID
    func getWiFiSSID() -> String? {
        let status = locationManager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            print("⚠️ Location permission not granted - cannot get SSID")
            return nil
        }

        guard let interfaces = CNCopySupportedInterfaces() as? [String] else {
            print("⚠️ No WiFi interfaces found")
            return nil
        }

        for interface in interfaces {
            guard let interfaceInfo = CNCopyCurrentNetworkInfo(interface as CFString) as? [String: AnyObject],
                  let ssid = interfaceInfo[kCNNetworkInfoKeySSID as String] as? String else {
                continue
            }

            print("📡 Current WiFi SSID: \(ssid)")
            self.currentSSID = ssid
            return ssid
        }

        print("⚠️ No WiFi network connected or SSID unavailable")
        return nil
    }

    /// Check if connected to specific WiFi network
    func isConnectedToWiFi(ssid expectedSSID: String) -> Bool {
        guard let currentSSID = getWiFiSSID() else {
            return false
        }

        let cleanSSID = currentSSID.replacingOccurrences(of: "\"", with: "")
        let cleanExpected = expectedSSID.replacingOccurrences(of: "\"", with: "")

        return cleanSSID == cleanExpected
    }

    // MARK: - Connection Management

    /// Connect to device WiFi hotspot
    func connect() async throws {
        print("📡 Connecting to WiFi Direct server at \(serverIP)...")
        connectionStatus = .connecting

        try await establishDataConnection()
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms
        try await establishCommandConnection()

        isConnected = true
        connectionStatus = .connected
        print("✅ WiFi Direct connected successfully")
    }

    /// Disconnect from WiFi
    func disconnect() {
        print("🔌 Disconnecting WiFi Direct...")

        dataConnection?.cancel()
        commandConnection?.cancel()

        dataConnection = nil
        commandConnection = nil

        isConnected = false
        connectionStatus = .disconnected

        print("✅ WiFi Direct disconnected")
    }

    // MARK: - Data Transfer

    /// Download a file via WiFi
    func downloadFile(
        fileName: String,
        progressHandler: @escaping (Double, String) -> Void
    ) async throws -> Data {
        guard isConnected else {
            throw WiFiError.notConnected
        }

        print("📥 Requesting file download via WiFi: \(fileName)")

        let fileNameData = fileName.data(using: .utf8) ?? Data()
        let nameLength = UInt8(min(fileNameData.count, 255))

        var command = Data([0x04, nameLength])
        command.append(fileNameData)

        try await sendCommand(command)
        print("📤 Sent WiFi download request for: \(fileName)")

        return try await receiveFileData(progressHandler: progressHandler)
    }

    /// Receive file data from data channel with progress tracking
    private func receiveFileData(
        progressHandler: @escaping (Double, String) -> Void
    ) async throws -> Data {
        var downloadedData = Data()
        let startTime = Date()

        return try await withCheckedThrowingContinuation { continuation in
            var cancellable: AnyCancellable?
            var isCompleted = false

            cancellable = dataStream.sink { data in
                guard !isCompleted else { return }

                if data.count >= 2 && data[0] == 0x04 && data[1] == 0x02 {
                    print("✅ WiFi file download completed: \(downloadedData.count) bytes")
                    isCompleted = true
                    cancellable?.cancel()
                    continuation.resume(returning: downloadedData)
                    return
                }

                downloadedData.append(data)

                let elapsed = Date().timeIntervalSince(startTime)
                let speed = elapsed > 0 ? Double(downloadedData.count) / elapsed / 1024.0 : 0.0
                let speedString = String(format: "%.1f KB/s", speed)

                let progress = Double(downloadedData.count) / (1024.0 * 1024.0)
                progressHandler(progress, speedString)
            }

            Task {
                try await Task.sleep(nanoseconds: 60_000_000_000)
                if !isCompleted {
                    isCompleted = true
                    cancellable?.cancel()
                    continuation.resume(throwing: WiFiError.timeout)
                }
            }
        }
    }

    /// Send data through data channel
    func sendData(_ data: Data) async throws {
        guard let connection = dataConnection else {
            throw WiFiError.notConnected
        }

        return try await withCheckedThrowingContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error = error {
                    print("❌ Data send failed: \(error)")
                    continuation.resume(throwing: WiFiError.sendFailed)
                } else {
                    print("📤 Sent \(data.count) bytes via data channel")
                    continuation.resume()
                }
            })
        }
    }

    /// Send command through command channel
    func sendCommand(_ command: Data) async throws {
        guard let connection = commandConnection else {
            throw WiFiError.notConnected
        }

        return try await withCheckedThrowingContinuation { continuation in
            connection.send(content: command, completion: .contentProcessed { error in
                if let error = error {
                    print("❌ Command send failed: \(error)")
                    continuation.resume(throwing: WiFiError.sendFailed)
                } else {
                    print("📤 Sent command (\(command.count) bytes)")
                    continuation.resume()
                }
            })
        }
    }

    // MARK: - Private Helpers

    private func establishDataConnection() async throws {
        let host = NWEndpoint.Host(serverIP)
        let port = NWEndpoint.Port(rawValue: dataPort)!

        let connection = NWConnection(host: host, port: port, using: .tcp)
        self.dataConnection = connection

        setupReceiveHandler(for: connection, subject: dataSubject, channelName: "data")
        connection.start(queue: .global(qos: .userInitiated))

        try await waitForConnection(connection, channelName: "data channel")
        print("✅ Data channel connected on port \(dataPort)")
    }

    private func establishCommandConnection() async throws {
        let host = NWEndpoint.Host(serverIP)
        let port = NWEndpoint.Port(rawValue: commandPort)!

        let connection = NWConnection(host: host, port: port, using: .tcp)
        self.commandConnection = connection

        setupReceiveHandler(for: connection, subject: commandSubject, channelName: "command")
        connection.start(queue: .global(qos: .userInitiated))

        try await waitForConnection(connection, channelName: "command channel")
        print("✅ Command channel connected on port \(commandPort)")
    }

    private nonisolated func setupReceiveHandler(
        for connection: NWConnection,
        subject: PassthroughSubject<Data, Never>,
        channelName: String
    ) {
        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let error = error {
                    print("❌ \(channelName) receive error: \(error)")
                    return
                }

                if let data = data, !data.isEmpty {
                    subject.send(data)
                }

                if !isComplete {
                    receiveNext()
                }
            }
        }

        receiveNext()
    }

    private func waitForConnection(_ connection: NWConnection, channelName: String) async throws {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed {
                        resumed = true
                        print("✅ \(channelName) ready")
                        continuation.resume()
                    }
                case .failed(let error):
                    if !resumed {
                        resumed = true
                        print("❌ \(channelName) failed: \(error)")
                        continuation.resume(throwing: WiFiError.connectionFailed(error.localizedDescription))
                    }
                case .waiting(let error):
                    print("⏳ \(channelName) waiting: \(error)")
                default:
                    break
                }
            }

            Task {
                try await Task.sleep(nanoseconds: UInt64(connectionTimeout * 1_000_000_000))
                if !resumed {
                    resumed = true
                    print("⏱️ \(channelName) connection timeout")
                    continuation.resume(throwing: WiFiError.timeout)
                }
            }
        }
    }
}

// MARK: - CLLocationManagerDelegate

extension WiFiManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        print("📍 Location authorization changed: \(status.rawValue)")

        Task { @MainActor in
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                print("✅ Location permission granted - WiFi SSID access enabled")
                _ = self.getWiFiSSID()
            case .denied, .restricted:
                print("⚠️ Location permission denied - WiFi SSID access disabled")
            case .notDetermined:
                print("⏳ Location permission not determined yet")
            @unknown default:
                break
            }
        }
    }
}
