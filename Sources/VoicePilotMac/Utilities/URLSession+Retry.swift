import Foundation

extension URLSession {
    /// Local servers close idle keep-alive connections after a few seconds;
    /// a request that lands on one fails with "connection lost" before the
    /// server reads it, so sending it once more is safe.
    func dataRetryingDroppedConnection(for request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await data(for: request)
        } catch let error as URLError where error.code == .networkConnectionLost {
            return try await data(for: request)
        }
    }
}
