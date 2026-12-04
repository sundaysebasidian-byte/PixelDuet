#if os(macOS)
import Foundation
import os

// Keep a single bounded buffer. URLSession already delivers whole chunks; expanding them into
// AsyncBytes and appending one byte at a time adds hot-loop work for multi-megabyte archives.
struct PixelUpdateBuffer {
    let limit: Int
    private(set) var data = Data()

    mutating func prepare(expected: Int64) throws {
        guard expected <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        if expected > 0 { data.reserveCapacity(Int(expected)) }
    }

    mutating func append(_ chunk: Data) throws {
        guard chunk.count <= limit - data.count else { throw URLError(.dataLengthExceedsMaximum) }
        data.append(chunk)
    }
}

final class PixelUpdateTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Policy {
        let origin: URL
        let limit: Int
        let timeout: TimeInterval
        var allowAssetCDN = false
        var allowMissing = false

        // Never follow a feed/API redirect. Only an archive requested from its exact official
        // release URL may use GitHub's signed asset CDN; browser URLs from the feed/API do not set this.
        func accepts(_ url: URL) -> Bool {
            if url == origin { return true }
            guard allowAssetCDN, url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
                  let host = url.host
            else { return false }
            return host == "release-assets.githubusercontent.com" || host == "objects.githubusercontent.com"
        }
    }

    private struct State {
        var buffer: PixelUpdateBuffer
        var continuation: CheckedContinuation<Data?, Error>?
        var session: URLSession?
        var finished = false
        var redirects = 0
    }

    private let policy: Policy
    private let state: OSAllocatedUnfairLock<State>
    private init(_ policy: Policy) {
        self.policy = policy
        state = OSAllocatedUnfairLock(initialState: State(buffer: PixelUpdateBuffer(limit: policy.limit)))
    }

    static func get(_ request: URLRequest, policy: Policy,
                    configuration: URLSessionConfiguration = .ephemeral) async throws -> Data? {
        guard request.url == policy.origin, policy.origin.scheme == "https", policy.origin.host != nil,
              policy.origin.user == nil, policy.origin.password == nil, policy.origin.port == nil,
              policy.limit >= 0 else { throw URLError(.badURL) }
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = policy.timeout
        return try await PixelUpdateTransfer(policy).run(request, configuration: configuration)
    }

    private func run(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                let task = session.dataTask(with: request)
                let start = state.withLock { state in
                    guard !state.finished else { return false }
                    state.continuation = continuation
                    state.session = session
                    return true
                }
                if start {
                    task.resume()
                } else {
                    session.invalidateAndCancel()
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    private func finish(_ result: Result<Data?, Error>) {
        let handoff = state.withLock { state in
            guard !state.finished else {
                return (nil as CheckedContinuation<Data?, Error>?, nil as URLSession?)
            }
            state.finished = true
            let resources = (state.continuation, state.session)
            state.continuation = nil
            state.session = nil
            return resources
        }
        handoff.1?.invalidateAndCancel()
        handoff.0?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let follow = state.withLock { state in
            guard !state.finished, policy.allowAssetCDN, let url = request.url, url != policy.origin,
                  policy.accepts(url), state.redirects < 3 else { return false }
            state.redirects += 1
            return true
        }
        completionHandler(follow ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, let url = http.url, policy.accepts(url) else {
            finish(.failure(URLError(.badServerResponse)))
            completionHandler(.cancel)
            return
        }
        if policy.allowMissing && http.statusCode == 404 && url == policy.origin {
            finish(.success(nil))
            completionHandler(.cancel)
            return
        }
        guard http.statusCode == 200 else {
            finish(.failure(URLError(.badServerResponse)))
            completionHandler(.cancel)
            return
        }
        do {
            try state.withLock { state in
                guard !state.finished else { throw CancellationError() }
                try state.buffer.prepare(expected: http.expectedContentLength)
            }
            completionHandler(.allow)
        } catch {
            finish(.failure(error))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try state.withLock { state in
                guard !state.finished else { return }
                try state.buffer.append(data)
            }
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
        else { finish(.success(state.withLock { $0.buffer.data })) }
    }
}
#endif
