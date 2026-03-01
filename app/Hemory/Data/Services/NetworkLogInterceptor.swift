//
//  NetworkLogInterceptor.swift
//  Hemory
//
//  URLProtocol 拦截器 — 将所有网络请求/响应写入 iPhoneLogger 今日日志
//

import Foundation

final class NetworkLogInterceptor: URLProtocol {

    private static let handledKey = "app.hemory.networklog.handled"

    /// 内部转发用的 session（不带拦截器，避免递归）
    private static let forwardSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        return URLSession(configuration: config)
    }()

    private var forwardTask: URLSessionDataTask?

    // MARK: - URLProtocol

    override class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: handledKey, in: request) == nil else {
            return false
        }
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let tagged = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        URLProtocol.setProperty(true, forKey: Self.handledKey, in: tagged)

        let method = request.httpMethod ?? "GET"
        let url = request.url?.absoluteString ?? "?"
        let bodySize = request.httpBody?.count ?? 0
        iPhoneLogger.shared.info("→ \(method) \(url) body=\(bodySize)B", category: "Network")

        let start = CFAbsoluteTimeGetCurrent()

        forwardTask = Self.forwardSession.dataTask(with: tagged as URLRequest) { [weak self] data, response, error in
            guard let self = self else { return }
            let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let respSize = data?.count ?? 0

            if let error = error {
                iPhoneLogger.shared.error("← \(method) \(url) error=\(error.localizedDescription) \(elapsed)ms", category: "Network")
            } else if status >= 400 {
                iPhoneLogger.shared.warn("← \(method) \(url) \(status) \(respSize)B \(elapsed)ms", category: "Network")
            } else {
                iPhoneLogger.shared.info("← \(method) \(url) \(status) \(respSize)B \(elapsed)ms", category: "Network")
            }

            if let response = response {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if let data = data {
                self.client?.urlProtocol(self, didLoad: data)
            }
            if let error = error {
                self.client?.urlProtocol(self, didFailWithError: error)
            } else {
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }
        forwardTask?.resume()
    }

    override func stopLoading() {
        forwardTask?.cancel()
    }

    // MARK: - Registration

    /// 注册到 URLSession.shared 的默认配置
    static func register() {
        URLProtocol.registerClass(NetworkLogInterceptor.self)
    }

    /// 返回注入了拦截器的 URLSessionConfiguration（用于自定义 session）
    static func configuration(base: URLSessionConfiguration = .default) -> URLSessionConfiguration {
        let config = base
        var protocols = config.protocolClasses ?? []
        protocols.insert(NetworkLogInterceptor.self, at: 0)
        config.protocolClasses = protocols
        return config
    }
}
