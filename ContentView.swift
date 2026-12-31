import SwiftUI
import Network

// MARK: - Wi-Fi TCP Bağlantı Yöneticisi
class SM3ConnectionManager: ObservableObject {
    @Published var isConnected = false
    @Published var statusText = "Bağlı Değil"
    @Published var rpm: Int = 0
    @Published var speed: Int = 0
    @Published var ectTemp: Int = 0
    @Published var voltage: Double = 0.0
    @Published var rawLog: String = ""
    @Published var isSimulating = false
    
    // SM3 Pro Wi-Fi varsayılan IP ve Port (Cihaz ayarlarınıza göre güncelleyin)
    @Published var ipAddress: String = "192.168.4.1"
    @Published var portString: String = "35000"
    
    private var connection: NWConnection?
    private var pollTimer: Timer?
    private var simTimer: Timer?
    
    func connect() {
        stopSimulation()
        guard let port = NWEndpoint.Port(portString) else {
            statusText = "Geçersiz Port"
            return
        }
        
        let host = NWEndpoint.Host(ipAddress)
        connection = NWConnection(host: host, port: port, using: .tcp)
        
        statusText = "Bağlanıyor..."
        connection?.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isConnected = true
                    self?.statusText = "Bağlandı (Wi-Fi)"
                    self?.appendLog("TCP bağlantısı kuruldu: \(self?.ipAddress ?? ""):\(self?.portString ?? "")")
                    self?.receiveData()
                    self?.startPolling()
                case .failed(let error):
                    self?.isConnected = false
                    self?.statusText = "Hata: \(error.localizedDescription)"
                    self?.appendLog("Bağlantı hatası: \(error.localizedDescription)")
                case .cancelled:
                    self?.isConnected = false
                    self?.statusText = "Bağlantı Kesildi"
                default:
                    break
                }
            }
        }
        
        connection?.start(queue: .global())
    }
    
    func disconnect() {
        pollTimer?.invalidate()
        pollTimer = nil
        connection?.cancel()
        connection = nil
        isConnected = false
        statusText = "Bağlı Değil"
    }
    
    func sendCommand(_ cmd: String) {
        guard let connection = connection, isConnected else { return }
        let data = (cmd + "\r").data(using: .utf8)!
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error = error {
                DispatchQueue.main.async {
                    self?.appendLog("Gönderme hatası: \(error.localizedDescription)")
                }
            }
        })
    }
    
    private func receiveData() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, isComplete, error in
            if let data = data, !data.isEmpty, let response = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async {
                    let clean = response.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        self?.appendLog("RX: \(clean)")
                        self?.parseOBDResponse(clean)
                    }
                }
            }
            if error == nil && !isComplete {
                self?.receiveData()
            }
        }
    }
    
    private func startPolling() {
        // Temel OBD2 / K-Line sorguları (AT/PID sırası)
        let commands = ["010C", "010D", "0105", "ATRV"]
        var index = 0
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, self.isConnected else { return }
            self.sendCommand(commands[index % commands.count])
            index += 1
        }
    }
    
    private func parseOBDResponse(_ text: String) {
        let hex = text.replacingOccurrences(of: " ", with: "").uppercased()
        
        // RPM (PID 010C)
        if let range = hex.range(of: "410C"), hex.distance(from: range.upperBound, to: hex.endIndex) >= 4 {
            let start = range.upperBound
            let end = hex.index(start, offsetBy: 4)
            if let val = Int(hex[start..<end], radix: 16) {
                self.rpm = val / 4
            }
        }
        // Hız (PID 010D)
        else if let range = hex.range(of: "410D"), hex.distance(from: range.upperBound, to: hex.endIndex) >= 2 {
            let start = range.upperBound
            let end = hex.index(start, offsetBy: 2)
            if let val = Int(hex[start..<end], radix: 16) {
                self.speed = val
            }
        }
        // Motor Su Sıcaklığı (PID 0105)
        else if let range = hex.range(of: "4105"), hex.distance(from: range.upperBound, to: hex.endIndex) >= 2 {
            let start = range.upperBound
            let end = hex.index(start, offsetBy: 2)
            if let val = Int(hex[start..<end], radix: 16) {
                self.ectTemp = val - 40
            }
        }
        // Voltaj
        else if text.uppercased().contains("V") {
            let numStr = text.replacingOccurrences(of: "[^0-9.]", with: "", options: .regularExpression)
            if let v = Double(numStr) {
                self.voltage = v
            }
        }
    }
    
    // Test / Simülasyon Modu
    func toggleSimulation() {
        if isSimulating {
            stopSimulation()
        } else {
            disconnect()
            isSimulating = true
            statusText = "Simülasyon Aktif"
            var tick: Double = 0
            simTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                tick += 0.1
                self?.rpm = Int(1650 + abs(sin(tick * 0.6)) * 7500)
                self?.speed = Int(abs(sin(tick * 0.6)) * 128)
                self?.ectTemp = Int(82 + sin(tick * 0.2) * 8)
                self?.voltage = 13.8 + sin(tick * 0.5) * 0.4
            }
        }
    }
    
    private func stopSimulation() {
        simTimer?.invalidate()
        simTimer = nil
        isSimulating = false
        if !isConnected { statusText = "Bağlı Değil" }
    }
    
    private func appendLog(_ line: String) {
        let lines = (rawLog + "\n" + line).split(separator: "\n")
        rawLog = lines.suffix(8).joined(separator: "\n")
    }
}

// MARK: - Spor Gösterge Arayüzü
struct ContentView: View {
    @StateObject private var manager = SM3ConnectionManager()
    
    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.07).ignoresSafeArea()
            
            VStack(spacing: 20) {
                // Üst Başlık ve Durum
                HStack {
                    VStack(alignment: .leading) {
                        Text("PCX CANLI TELEMETRİ")
                            .font(.headline.bold())
                            .foregroundColor(.white)
                        Text(manager.statusText)
                            .font(.caption)
                            .foregroundColor(manager.isConnected ? .green : (manager.isSimulating ? .orange : .gray))
                    }
                    Spacer()
                    Button(action: { manager.toggleSimulation() }) {
                        Text(manager.isSimulating ? "Sim Durdur" : "Simülasyon")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.orange.opacity(0.2))
                            .foregroundColor(.orange)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal)
                
                // Wi-Fi IP & Port Ayarları
                HStack(spacing: 10) {
                    TextField("IP Adresi", text: $manager.ipAddress)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.decimalPad)
                    TextField("Port", text: $manager.portString)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .keyboardType(.numberPad)
                    Button(action: {
                        manager.isConnected ? manager.disconnect() : manager.connect()
                    }) {
                        Text(manager.isConnected ? "Kes" : "Bağlan")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(manager.isConnected ? Color.red : Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal)
                
                // Büyük RPM ve Hız Kartları
                HStack(spacing: 14) {
                    GaugeCard(title: "DEVİR (RPM)", value: "\(manager.rpm)", unit: "d/dk", accent: manager.rpm > 8500 ? .red : .cyan)
                    GaugeCard(title: "HIZ", value: "\(manager.speed)", unit: "km/s", accent: .green)
                }
                .padding(.horizontal)
                
                // Sıcaklık ve Voltaj Kartları
                HStack(spacing: 14) {
                    GaugeCard(title: "MOTOR SICAKLIĞI", value: "\(manager.ectTemp)°", unit: "ECT", accent: manager.ectTemp > 98 ? .red : .yellow)
                    GaugeCard(title: "AKÜ VOLTAJI", value: String(format: "%.1f", manager.voltage), unit: "Volt", accent: .purple)
                }
                .padding(.horizontal)
                
                // Ham TCP Veri Konsolu
                VStack(alignment: .leading, spacing: 6) {
                    Text("TCP Konsol (Ham Veri)")
                        .font(.caption.bold())
                        .foregroundColor(.gray)
                    ScrollView {
                        Text(manager.rawLog.isEmpty ? "Henüz veri yok..." : manager.rawLog)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)
                    .padding(10)
                    .background(Color.black.opacity(0.6))
                    .cornerRadius(10)
                }
                .padding(.horizontal)
                
                Spacer()
            }
            .padding(.top)
        }
        .preferredColorScheme(.dark)
    }
}

struct GaugeCard: View {
    let title: String
    let value: String
    let unit: String
    let accent: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.bold())
                .foregroundColor(.gray)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundColor(accent)
                    .minimumScaleFactor(0.6)
                Text(unit)
                    .font(.caption2)
                    .foregroundColor(.gray)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.white.opacity(0.06))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(accent.opacity(0.35), lineWidth: 1)
        )
    }
}
