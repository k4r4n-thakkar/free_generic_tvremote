import Foundation

enum LocalHTTPError: LocalizedError {
    case invalidResponse
    case httpStatus(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The TV returned an invalid response."
        case .httpStatus(let code, let message):
            return message.isEmpty ? "The TV returned HTTP \(code)." : message
        }
    }
}

enum LocalHTTPClient {
    static func get(_ url: URL, timeout: TimeInterval = 2.5) async throws -> (Data, HTTPURLResponse) {
        try await send(url: url, method: "GET", timeout: timeout)
    }

    static func post(_ url: URL, timeout: TimeInterval = 2.5) async throws -> (Data, HTTPURLResponse) {
        try await send(url: url, method: "POST", timeout: timeout)
    }

    private static func send(url: URL, method: String, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let host = url.host {
            let headerHost = NetworkInfo.urlHost(host)
            if let port = url.port {
                request.setValue("\(headerHost):\(port)", forHTTPHeaderField: "Host")
            } else {
                request.setValue(headerHost, forHTTPHeaderField: "Host")
            }
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LocalHTTPError.invalidResponse
        }
        return (data, http)
    }
}
