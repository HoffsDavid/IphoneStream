import ReplayKit
import CoreMedia

/// Extensão de transmissão: recebe os quadros da tela, codifica em H.264
/// e envia ao servidor. Cabeçalho de cada mensagem binária (10 bytes):
///   [0] bit 0 = keyframe   [1] orientação (EXIF)   [2..9] pts em µs (Float64, big-endian)
class SampleHandler: RPBroadcastSampleHandler {
    private var socket: FrameSocket?
    private let encoder = H264Encoder(bitrate: 25_000_000)

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let config = SharedConfig.load()
        guard !config.host.isEmpty, !config.code.isEmpty,
              let socket = FrameSocket(host: config.host, code: config.code) else {
            finish("Abra o app e informe o endereço do PC e o código.")
            return
        }
        self.socket = socket

        socket.onText = { [weak self] text in
            // O servidor manda "start" quando o painel conecta; o painel pede "keyframe" ao perder sincronia.
            guard let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String else { return }
            if type == "start" || type == "keyframe" { self?.encoder.requestKeyframe() }
        }
        socket.onClosed = { [weak self] reason in
            self?.finish("Conexão com o PC encerrada: \(reason)")
        }

        encoder.onPacket = { [weak socket] packet in
            var message = Data(capacity: 10 + packet.data.count)
            message.append(packet.isKey ? 1 : 0)
            message.append(packet.orientation)
            var bits = packet.ptsMicros.bitPattern.bigEndian
            withUnsafeBytes(of: &bits) { message.append(contentsOf: $0) }
            message.append(packet.data)
            socket?.send(message)
        }

        socket.connect()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let socket = socket else { return }

        // Rede lenta: descarta o quadro e força keyframe no próximo, para o painel não ficar corrompido.
        if socket.isBusy {
            encoder.requestKeyframe()
            return
        }

        var orientation: UInt8 = 1
        if let value = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber {
            orientation = value.uint8Value
        }
        encoder.encode(pixelBuffer, pts: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), orientation: orientation)
    }

    override func broadcastFinished() {
        socket?.onClosed = nil
        encoder.stop()
        socket?.close()
    }

    private func finish(_ message: String) {
        finishBroadcastWithError(NSError(
            domain: "iPhoneStream", code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        ))
    }
}
