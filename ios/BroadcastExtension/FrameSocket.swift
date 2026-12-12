import Foundation

/// Conexão WebSocket com o servidor (papel "source").
final class FrameSocket {
    var onText: ((String) -> Void)?
    var onClosed: ((String) -> Void)?

    private let url: URL
    private let session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private let lock = NSLock()
    private var pending = 0

    init?(host: String, code: String) {
        guard let url = URL(string: "ws://\(SharedConfig.hostWithPort(host))/?role=source&code=\(code)") else { return nil }
        self.url = url
    }

    /// Verdadeiro quando há muitos envios aguardando (rede lenta): o chamador descarta quadros.
    var isBusy: Bool {
        lock.lock(); defer { lock.unlock() }
        return pending >= 4
    }

    func connect() {
        let t = session.webSocketTask(with: url)
        t.maximumMessageSize = 16 * 1024 * 1024
        task = t
        t.resume()
        receiveLoop()
    }

    func close() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func send(_ data: Data) {
        lock.lock(); pending += 1; lock.unlock()
        task?.send(.data(data)) { [weak self] _ in
            guard let self = self else { return }
            self.lock.lock(); self.pending -= 1; self.lock.unlock()
        }
    }

    private func receiveLoop() {
        task?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                if case .string(let text) = message { self.onText?(text) }
                self.receiveLoop()
            case .failure(let error):
                self.onClosed?(error.localizedDescription)
            }
        }
    }
}
