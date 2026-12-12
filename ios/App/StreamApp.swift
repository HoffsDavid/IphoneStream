import SwiftUI
import ReplayKit

@main
struct StreamApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var host = SharedConfig.load().host
    @State private var code = SharedConfig.load().code
    @State private var status = "Informe o endereço do PC e o código mostrado no painel."

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Screen Stream").font(.title2.bold())

            VStack(alignment: .leading, spacing: 6) {
                Text("Endereço do PC").font(.subheadline).foregroundColor(.secondary)
                TextField("192.168.1.50:3000", text: $host)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Código de pareamento").font(.subheadline).foregroundColor(.secondary)
                TextField("123456", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numberPad)
            }

            Button("Salvar e testar conexão") {
                SharedConfig.save(host: host, code: code)
                testConnection()
            }
            .buttonStyle(.borderedProminent)

            Text(status).font(.footnote).foregroundColor(.secondary)

            Divider()

            Text("Para transmitir, toque no botão abaixo e escolha “Iniciar transmissão”.")
                .font(.footnote)
            BroadcastPicker().frame(width: 64, height: 64)

            Spacer()
        }
        .padding(24)
    }

    // Também serve para o iOS pedir a permissão de rede local.
    private func testConnection() {
        guard let url = URL(string: "http://\(SharedConfig.hostWithPort(host))/") else {
            status = "Endereço inválido."
            return
        }
        status = "Testando…"
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request) { _, response, error in
            DispatchQueue.main.async {
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    status = "Servidor encontrado. Pode iniciar a transmissão."
                } else if let error = error {
                    status = "Sem conexão: \(error.localizedDescription)"
                } else {
                    status = "O servidor respondeu, mas algo está errado."
                }
            }
        }.resume()
    }
}

struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        if let id = Bundle.main.bundleIdentifier {
            picker.preferredExtension = id + ".broadcast"
        }
        picker.showsMicrophoneButton = false
        return picker
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
