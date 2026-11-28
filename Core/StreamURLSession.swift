import Foundation

extension URLSession {
    func streamData(for request: URLRequest) async throws -> (Data, URLResponse) {
        if #available(iOS 15, macOS 12, tvOS 15, *) { return try await data(for: request) }
        return try await performStreamTask { completion in
            dataTask(with: request) { data, response, error in
                if let error { completion(.failure(error)) }
                else if let data, let response { completion(.success((data, response))) }
                else { completion(.failure(SourceError.invalidResponse)) }
            }
        }
    }

    func streamDownload(for request: URLRequest) async throws -> (URL, URLResponse) {
        if #available(iOS 15, macOS 12, tvOS 15, *) { return try await download(for: request) }
        return try await performStreamTask { completion in
            downloadTask(with: request) { file, response, error in
                if let error { completion(.failure(error)); return }
                guard let file, let response else { completion(.failure(SourceError.invalidResponse)); return }
                let persistent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                do {
                    // URLSession removes its own temporary file when this callback returns.
                    try FileManager.default.moveItem(at: file, to: persistent)
                    completion(.success((persistent, response)))
                } catch { completion(.failure(error)) }
            }
        }
    }

    private func performStreamTask<Value>(
        _ make: (@escaping @Sendable (Result<Value, Error>) -> Void) -> URLSessionTask
    ) async throws -> Value {
        let handle = StreamTaskHandle()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                handle.start(make { continuation.resume(with: $0) })
            }
        }, onCancel: { handle.cancel() })
    }
}

private final class StreamTaskHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    func start(_ task: URLSessionTask) {
        lock.lock()
        self.task = task
        let cancelled = self.cancelled
        lock.unlock()
        if cancelled { task.cancel() }
        task.resume()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
}
