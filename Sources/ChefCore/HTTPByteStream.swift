import Foundation

/// The body of a streaming reply, byte by byte, as it arrives.
///
/// On macOS this is URLSession's own `AsyncBytes`. FoundationNetworking (Windows) has no `bytes(for:)`,
/// so there the same shape is built from a data task's delegate callbacks.
#if canImport(FoundationNetworking)
import FoundationNetworking

struct HTTPByteStream: AsyncSequence, Sendable {
    typealias Element = UInt8
    let chunks: AsyncThrowingStream<Data, Error>

    struct AsyncIterator: AsyncIteratorProtocol {
        var chunks: AsyncThrowingStream<Data, Error>.AsyncIterator
        var current = Data()
        var index = 0

        mutating func next() async throws -> UInt8? {
            while index >= current.count {
                try Task.checkCancellation()
                guard let chunk = try await chunks.next() else {
                    try Task.checkCancellation()
                    return nil
                }
                current = Data(chunk) // rebased to start at 0
                index = 0
            }
            defer { index += 1 }
            return current[index]
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(chunks: chunks.makeAsyncIterator()) }

    /// The body's lines, without their line endings. Empty lines are dropped, as in `AsyncLineSequence`.
    var lines: AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var splitter = HTTPLineSplitter()
                do {
                    for try await byte in self {
                        if let line = splitter.push(byte), !line.isEmpty { continuation.yield(line) }
                    }
                    if let line = splitter.finish(), !line.isEmpty { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Turns one data task's callbacks into a response and a stream of chunks.
private final class HTTPStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var response: CheckedContinuation<URLResponse, Error>?
    private let body: AsyncThrowingStream<Data, Error>.Continuation

    init(response: CheckedContinuation<URLResponse, Error>, body: AsyncThrowingStream<Data, Error>.Continuation) {
        self.response = response
        self.body = body
    }

    private func answer(_ result: Result<URLResponse, Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<URLResponse, Error>? in
            defer { response = nil }
            return response
        }
        waiting?.resume(with: result)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        answer(.success(response))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Some protocols deliver data without announcing the response first.
        if let response = dataTask.response { answer(.success(response)) }
        body.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            answer(.failure(error))
            body.finish(throwing: error)
        } else {
            if let response = task.response { answer(.success(response)) } else { answer(.failure(URLError(.badServerResponse))) }
            body.finish()
        }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        HTTPRedirectGuard.shared.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                            newRequest: request, completionHandler: completionHandler)
    }
}

extension URLSession {
    /// Starts `request` and returns once the response headers are in; the body follows as it arrives.
    /// Runs in a session of its own with this one's configuration, because FoundationNetworking reports
    /// data only to the session's delegate. Redirects always follow `HTTPRedirectGuard`.
    func byteStream(for request: URLRequest) async throws -> (HTTPByteStream, URLResponse) {
        let (chunks, body) = AsyncThrowingStream<Data, Error>.makeStream()
        let box = OSAllocatedUnfairLock<(task: URLSessionDataTask?, cancelled: Bool)>(initialState: (nil, false))
        let cancel: @Sendable () -> Void = {
            box.withLock { state in
                state.cancelled = true
                state.task?.cancel()
            }
        }
        body.onTermination = { reason in
            if case .cancelled = reason { cancel() }
        }
        let configuration = self.configuration
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URLResponse, Error>) in
                let delegate = HTTPStreamDelegate(response: continuation, body: body)
                let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
                let task = session.dataTask(with: request)
                box.withLock { state in
                    state.task = task
                    task.resume()
                    if state.cancelled { task.cancel() }
                }
            }
        } onCancel: {
            cancel()
        }
        return (HTTPByteStream(chunks: chunks), response)
    }
}
#else
typealias HTTPByteStream = URLSession.AsyncBytes

extension URLSession {
    /// Starts `request` and returns once the response headers are in. Redirects always follow `HTTPRedirectGuard`.
    func byteStream(for request: URLRequest) async throws -> (HTTPByteStream, URLResponse) {
        try await bytes(for: request, delegate: HTTPRedirectGuard.shared)
    }
}
#endif
