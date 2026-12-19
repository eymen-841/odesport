// ODESport - iPhone Tam Sürüm - JFIND JF327
// Android'deki localhost:8765 ekranının aynısı
import SwiftUI
import CoreBluetooth
import MapKit
import Speech
import AVFoundation
import CoreLocation
import MessageUI

// --- AYAR: Fren ters ise true yap ---
let FREN_TERS: Bool = false

struct VehicleData {
    var rpm = 0
    var speed = 0
    var coolant = 0
    var fuelLevel: Double = 0
    var throttle: Double = 0
    var voltage: Double = 0
    var load: Double = 0
    var intakeTemp = 0
    var maf = 0.0
    var advance: Double = 0
    var frenRaw = 0
    var fren = "BIRAKILI"
    var connected = false
}

// ---------- BLE - JFIND JF327 ----------
class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var vehicle = VehicleData()
    @Published var status = "Bağlı değil"
    @Published var foundDevices: [CBPeripheral] = []
    @Published var selectedName = ""
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var buffer = ""
    private var polling = false

    override init() { super.init(); central = CBCentralManager(delegate: self, queue: nil) }

    func startScan() {
        guard central.state == .poweredOn else { status = "Bluetooth kapalı"; return }
        foundDevices.removeAll()
        status = "JFIND JF327 aranıyor..."
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.central.stopScan() }
    }
    func connect(to p: CBPeripheral) {
        central.stopScan(); peripheral = p; selectedName = p.name ?? ""
        status = "\(selectedName) bağlanılıyor..."; central.connect(p, options: nil)
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { startScan() }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        if !foundDevices.contains(where: { $0.identifier == peripheral.identifier }) {
            DispatchQueue.main.async { self.foundDevices.append(peripheral) }
        }
        // JFIND JF327'yi otomatik bulup bağlan
        let n = (peripheral.name ?? "").uppercased()
        if n.contains("JFIND") || n.contains("JF327") {
            connect(to: peripheral)
        }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self; peripheral.discoverServices(nil)
        status = "Bağlandı, servis aranıyor..."
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.properties.contains(.notify) || c.properties.contains(.indicate) { notifyChar = c; peripheral.setNotifyValue(true, for: c) }
            if c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse) { writeChar = c }
        }
        if writeChar != nil && notifyChar != nil { Task { await initELM() } }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, let str = String(data: data, encoding: .utf8) else { return }
        buffer += str
        while let idx = buffer.firstIndex(of: ">") {
            let packet = String(buffer[..<idx]); buffer = String(buffer[buffer.index(after: idx)...])
            parseResponse(packet)
        }
        if buffer.count > 2048 { buffer = "" }
    }
    private func send(_ cmd: String) async {
        guard let p = peripheral, let c = writeChar else { return }
        p.writeValue((cmd + "\r").data(using: .utf8)!, for: c, type: c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    private func initELM() async {
        status = "ELM327 başlatılıyor..."
        for cmd in ["ATZ","ATE0","ATL0","ATS0","ATH0","ATSP0","0100"] { await send(cmd); try? await Task.sleep(nanoseconds: 400_000_000) }
        await MainActor.run { self.status = "ELM327 hazır"; self.vehicle.connected = true }
        startPolling()
    }
    private func startPolling() {
        guard !polling else { return }; polling = true
        Task {
            let pids = ["010C","010D","0105","012F","0111","ATRV","0104","010F","0110","010E","221102"]
            var i = 0
            while polling && !Task.isCancelled {
                await send(pids[i % pids.count]); i += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }
    private func hv(_ s: String, _ idx: Int) -> Int {
        guard s.count >= idx + 2 else { return 0 }
        let a = s.index(s.startIndex, offsetBy: idx); let b = s.index(a, offsetBy: 2)
        return Int(s[a..<b], radix: 16) ?? 0
    }
    private func parseResponse(_ resp: String) {
        let clean = resp.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").uppercased()
        if clean.isEmpty { return }
        if let r = clean.range(of: "410C") { let t = String(clean[r.upperBound...]); if t.count >= 4 { DispatchQueue.main.async { self.vehicle.rpm = (self.hv(t,0)*256+self.hv(t,2))/4 } } }
        if let r = clean.range(of: "410D") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.speed = self.hv(t,0) } } }
        if let r = clean.range(of: "4105") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.coolant = self.hv(t,0)-40 } } }
        if let r = clean.range(of: "412F") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.fuelLevel = Double(self.hv(t,0))*100/255 } } }
        if let r = clean.range(of: "4111") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.throttle = Double(self.hv(t,0))*100/255 } } }
        if let r = clean.range(of: "4104") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.load = Double(self.hv(t,0))*100/255 } } }
        if let r = clean.range(of: "410F") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.intakeTemp = self.hv(t,0)-40 } } }
        if let r = clean.range(of: "4110") { let t = String(clean[r.upperBound...]); if t.count >= 4 { DispatchQueue.main.async { self.vehicle.maf = Double(self.hv(t,0)*256+self.hv(t,2))/100 } } }
        if let r = clean.range(of: "410E") { let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.advance = Double(self.hv(t,0))/2 - 64 } } }
        if clean.contains("V") && clean.count < 8 { let v = clean.replacingOccurrences(of: "V", with: ""); if let d = Double(v) { DispatchQueue.main.async { self.vehicle.voltage = d } } }
        if let r = clean.range(of: "621102") {
            let t = String(clean[r.upperBound...]); if t.count >= 2 {
                var ham = (hv(t,0) & 16) != 0 ? 1 : 0
                if FREN_TERS { ham = ham == 1 ? 0 : 1 }
                DispatchQueue.main.async { self.vehicle.frenRaw = self.hv(t,0); self.vehicle.fren = ham == 1 ? "BASILI" : "BIRAKILI" }
            }
        }
    }
}

// ---------- ASİSTAN ----------
class AIAssistant: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var lastHeard = ""
    @Published var lastAnswer = ""
    var onTool: ((String, [String: Any]) -> Void)?
    var getVehicle: (() -> VehicleData)?
    private let synth = AVSpeechSynthesizer()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "tr-TR"))
    private var audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    func speak(_ text: String) {
        let u = AVSpeechUtterance(string: text); u.voice = AVSpeechSynthesisVoice(language: "tr-TR"); u.rate = 0.52
        synth.speak(u); lastAnswer = text
    }
    func listen() {
        guard !isListening else { return }; isListening = true
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
        audioEngine = AVAudioEngine(); request = SFSpeechAudioBufferRecognitionRequest()
        guard let req = request else { return }
        let input = audioEngine.inputNode; let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in req.append(buf) }
        try? audioEngine.start()
        recognizer?.recognitionTask(with: req) { res, _ in
            if let t = res?.bestTranscription.formattedString, res?.isFinal == true {
                self.isListening = false; self.audioEngine.stop(); input.removeTap(onBus: 0)
                self.lastHeard = t; self.handleCommand(t)
            }
        }
    }
    func handleCommand(_ text: String) {
        let t = text.lowercased()
        if t.contains("müzik") || t.contains("şarkı") || t.contains("çal") {
            var q = t.replacingOccurrences(of: "çal", with: "").trimmingCharacters(in: .whitespaces)
            if q.isEmpty { q = "müzik" }
            onTool?("playMusic", ["query": q]); speak("\(q) YouTube'da açılıyor."); return
        }
        if t.contains("müziği durdur") || t.contains("müziği kapat") { onTool?("stopMusic", [:]); speak("Müzik durduruldu."); return }
        if t.contains("kamera") && t.contains("aç") { onTool?("openCamera", [:]); speak("Kamera açıldı."); return }
        if t.contains("kamera") && t.contains("kapat") { onTool?("closeCamera", [:]); speak("Kamera kapatıldı."); return }
        if t.contains("fren analizi") || t.contains("fren") { onTool?("frenAnalizi", [:]); speak("Fren analizi yapılıyor."); return }
        if t.contains("e-mail") || t.contains("mail gönder") || t.contains("eposta") { onTool?("sendMail", [:]); speak("E-mail gönderiliyor."); return }
        if t.contains("harita") { onTool?("showMap", [:]); speak("Harita açılıyor."); return }
        if t.contains("hızım") || t.contains("durum") || t.contains("devir") || t.contains("yakıt") {
            if let v = getVehicle?() { speak("Hızın \(v.speed), devrin \(v.rpm), yakıtın yüzde \(Int(v.fuelLevel)), fren \(v.fren).") }
            return
        }
        speak("Anlamadım, tekrar söyler misin?")
    }
}

// ---------- KAMERA - iPhone için düzeltildi ----------
struct CameraView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController(); p.sourceType = .camera; return p
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
}

// ---------- DASHBOARD - Senin fotoğraftaki ekran ----------
struct ContentView: View {
    @StateObject var ble = BLEManager()
    @StateObject var assistant = AIAssistant()
    @State private var selectedTab = 0
    @State private var showCamera = false
    @State private var showMail = false
    @State private var showDevices = false
    @State private var showFrenAnaliz = false

    var body: some View {
        VStack(spacing: 0) {
            // ÜST BAR - Fotoğraftaki gibi
            HStack {
                Text("ODESPORT").bold().foregroundColor(.white)
                Spacer()
                Text("Sinan Dündar").font(.caption).foregroundColor(.white)
                Text(ble.status).font(.caption2).foregroundColor(ble.vehicle.connected ? .green : .red)
            }.padding().background(Color(red: 0.05, green: 0.1, blue: 0.2))
            HStack {
                TopStat(title: "HIZ", value: "\(ble.vehicle.speed)")
                TopStat(title: "DEVİR", value: "\(ble.vehicle.rpm)")
                TopStat(title: "VİTES", value: "P/N")
                TopStat(title: "YAKIT", value: "%\(Int(ble.vehicle.fuelLevel))")
                TopStat(title: "SOĞUTMA", value: "\(ble.vehicle.coolant)°")
            }.padding(8).background(Color(red: 0.08, green: 0.13, blue: 0.25))

            TabView(selection: $selectedTab) {
                // GENEL - Kartlar
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        Card(title: "MOTOR DEVRİ", value: "\(ble.vehicle.rpm)", unit: "rpm")
                        Card(title: "HIZ", value: "\(ble.vehicle.speed)", unit: "km/h")
                        Card(title: "MOTOR SICAKLIĞI", value: "\(ble.vehicle.coolant)", unit: "°C")
                        Card(title: "YAKIT SEVİYESİ", value: String(format: "%.1f", ble.vehicle.fuelLevel), unit: "%")
                        Card(title: "BATARYA", value: String(format: "%.1f", ble.vehicle.voltage), unit: "V")
                        Card(title: "GAZ PEDALI", value: String(format: "%.1f", ble.vehicle.throttle), unit: "%")
                        Card(title: "MOTOR YÜKÜ", value: String(format: "%.1f", ble.vehicle.load), unit: "%")
                        Card(title: "EMME SICAKLIĞI", value: "\(ble.vehicle.intakeTemp)", unit: "°C")
                        Card(title: "MAF", value: String(format: "%.1f", ble.vehicle.maf), unit: "g/s")
                        Card(title: "ATEŞLEME AVANSI", value: String(format: "%.1f", ble.vehicle.advance), unit: "°")
                        Card(title: "FREN", value: ble.vehicle.fren, unit: "", isAlert: ble.vehicle.fren == "BASILI")
                        Card(title: "VİTES", value: "P/N", unit: "")
                    }.padding()
                    Button("ELM327'yi Ara - JFIND JF327") { ble.startScan(); showDevices = true }.buttonStyle(.borderedProminent)
                    if showDevices {
                        ForEach(ble.foundDevices, id: \.identifier) { dev in
                            Button(dev.name ?? "İsimsiz") { ble.connect(to: dev); showDevices = false }.buttonStyle(.bordered)
                        }
                    }
                }.tabItem { Label("Genel", systemImage: "gauge.with.dots.needle") }.tag(0)

                // HARİTA
                MapViewWrapper().tabItem { Label("Harita", systemImage: "map") }.tag(1)
                // MOTOR / YAKIT özet
                VStack { Text("Fren Analizi").font(.title2).bold(); Text("Fren: \(ble.vehicle.fren) (raw: \(ble.vehicle.frenRaw))"); Button("Fren Analizi Yap") { showFrenAnaliz = true } }.tabItem { Label("Motor", systemImage: "engine.combustion") }.tag(2)
                // ASİSTAN
                AssistantPanel(assistant: assistant).tabItem { Label("Asistan", systemImage: "mic") }.tag(3)
                // AYARLAR
                VStack(spacing: 16) {
                    Button("E-mail Gönder") { showMail = true }
                    Button("Kamerayı Aç") { showCamera = true }
                    Text("Cihaz: JFIND JF327").font(.caption)
                    Text(ble.status).font(.caption)
                }.tabItem { Label("Ayarlar", systemImage: "gear") }.tag(4)
            }

            // ALTTA ASİSTAN BAR - Fotoğraftaki gibi
            VStack {
                Text("ODESPORT ASİSTAN - \(assistant.lastAnswer.isEmpty ? "HAZIR" : assistant.lastAnswer)").font(.caption).foregroundColor(.white)
                Text("Duydum: \(assistant.lastHeard)").font(.caption2).foregroundColor(.gray)
                Button(action: { assistant.listen() }) {
                    Image(systemName: assistant.isListening ? "mic.fill" : "mic").font(.title).foregroundColor(.white).padding(16).background(assistant.isListening ? Color.red : Color.blue).clipShape(Circle())
                }
            }.padding().background(Color(red: 0.05, green: 0.1, blue: 0.2))
        }
        .sheet(isPresented: $showCamera) { CameraView() }
        .onAppear {
            assistant.onTool = { tool, params in
                if tool == "playMusic" {
                    let q = (params["query"] as? String ?? "müzik").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let url = URL(string: "https://www.youtube.com/results?search_query=\(q)") { UIApplication.shared.open(url) }
                }
                if tool == "openCamera" { showCamera = true }
                if tool == "closeCamera" { showCamera = false }
                if tool == "showMap" { selectedTab = 1 }
                if tool == "sendMail" { showMail = true }
                if tool == "frenAnalizi" { showFrenAnaliz = true }
            }
            assistant.getVehicle = { ble.vehicle }
        }
    }
}

struct TopStat: View { var title: String; var value: String; var body: some View { VStack { Text(title).font(.caption2).foregroundColor(.gray); Text(value).bold().foregroundColor(.white) } } }
struct Card: View { var title: String; var value: String; var unit: String; var isAlert = false; var body: some View { VStack { Text(title).font(.caption2).foregroundColor(.gray); Text(value).font(.title2).bold().foregroundColor(isAlert ? .red : .white); Text(unit).font(.caption).foregroundColor(.gray) }.frame(maxWidth: .infinity).padding().background(Color(red: 0.1, green: 0.16, blue: 0.3)).cornerRadius(12) } }
struct AssistantPanel: View { @ObservedObject var assistant: AIAssistant; var body: some View { VStack { Text("Asistan").font(.title2).bold(); Text(assistant.lastHeard).padding(); Text(assistant.lastAnswer).padding(); Button("🎤 Konuş") { assistant.listen() }.buttonStyle(.borderedProminent) } } }
struct MapViewWrapper: View { var body: some View { Text("Harita - Konum izni ver").padding() } }

@main
struct ODESportApp: App { var body: some Scene { WindowGroup { ContentView() } } }
