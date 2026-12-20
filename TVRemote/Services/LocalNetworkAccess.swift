import Foundation
import Network

enum LocalNetworkAccess {
    static func request(timeout: TimeInterval = 45) async -> Bool {
        await withCheckedContinuation { continuation in
            let session = PermissionProbe()
            session.start(timeout: timeout) { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

private final class PermissionProbe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "tvremote.localnetwork")
    private var browser: NWBrowser?
    private var finished = false
    private var retainedSelf: PermissionProbe?
    private var completion: ((Bool) -> Void)?

    func start(timeout: TimeInterval, completion: @escaping (Bool) -> Void) {
        retainedSelf = self
        self.completion = completion

        let browser = NWBrowser(for: .bonjour(type: "_airplay._tcp", domain: nil), using: .tcp)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.finish(true)
            case .waiting(let error):
                if Self.isPolicyDenied(error) {
                    self.finish(false)
                }
            case .failed(let error):
                self.finish(!Self.isPolicyDenied(error))
            default:
                break
            }
        }
        browser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(false)
        }
    }

    private func finish(_ granted: Bool) {
        queue.async {
            guard !self.finished else { return }
            self.finished = true
            self.browser?.cancel()
            self.browser = nil
            let completion = self.completion
            self.completion = nil
            completion?(granted)
            self.retainedSelf = nil
        }
    }

    static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error {
            return Int(code) == kDNSServiceErr_PolicyDenied
        }
        return false
    }
}
