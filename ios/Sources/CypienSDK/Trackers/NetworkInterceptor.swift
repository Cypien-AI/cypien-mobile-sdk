import Foundation

/// Intercepts outgoing network requests and checks them against
/// `workspaceSettings.conversionSettings.networkPatterns`.
/// Mobile equivalent of `fetchTracker.ts` in the web script.
///
/// Uses `URLProtocol` subclassing — no swizzle required.
/// Opt-in: enabled only when `CypienConfig.autoInterceptNetwork = true` (default: false).
///
/// When a request URL matches a pattern, the corresponding conversion event is fired
/// and the request continues normally — no blocking or modification.
internal final class NetworkInterceptor: URLProtocol {

    // MARK: - Registration

    static func register() {
        URLProtocol.registerClass(NetworkInterceptor.self)
    }

    static func unregister() {
        URLProtocol.unregisterClass(NetworkInterceptor.self)
    }

    // MARK: - URLProtocol overrides

    /// Only intercept requests that haven't been tagged already (prevent infinite loop)
    override class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: "cypien_intercepted", in: request) == nil else {
            return false
        }
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        // Tag request to prevent re-interception
        let mutable = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        URLProtocol.setProperty(true, forKey: "cypien_intercepted", in: mutable)

        // Check URL against workspace networkPattern rules
        if let url = request.url?.absoluteString {
            Cypien.shared.screenManager?.checkNetworkPattern(url: url)
        }

        // Forward request normally
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: mutable as URLRequest)
        task.resume()
    }

    override func stopLoading() {}
}

// MARK: - URLSessionDataDelegate (forward response to client)

extension NetworkInterceptor: URLSessionDataDelegate {

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        client?.urlProtocol(self, didLoad: data)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            client?.urlProtocol(self, didFailWithError: error)
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

// MARK: - CypienConfig extension

extension CypienConfig {

    /// Opt-in flag to enable network request interception.
    /// When true, `NetworkInterceptor` is registered as a `URLProtocol`.
    /// Default: false (manual opt-in only)
    public static var autoInterceptNetwork: Bool = false
}
