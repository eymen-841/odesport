// ============================================================
// ODESport - iPhone Tek Uygulama - DÜZELTİLMİŞ V2
// JFIND JF327 BLE için - Windows + AltStore ile kurulacak
// ============================================================
import SwiftUI
import CoreBluetooth
import MapKit
import Speech
import AVFoundation
import MediaPlayer
import CoreLocation

// Fren yönü: arabada ters çıkarsa true yap
let FREN_TERS: Bool = false

struct VehicleData {
    var rpm: Int = 0
    var speed: Int = 0
    var coolant: Int = 0
    var fuelLevel: Double = 0
    var throttle: Double = 0
    var voltage: Double = 0
    var frenRaw: Int = 0
    var fren: String = "BIRAKILI"
    var connected: Bool = false
    var lastUpdate: Date = Date()
}

// ---------- BLE ----------
class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var vehicle = VehicleData()
    @Published var status: String = "Bağlı değil"
    @Published var foundDevices: [CBPeripheral] = []
    @Published var selectedName: String = ""
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var buffer = ""
    private var polling = false
    private var pollTask: Task<Void, Never>?
    private var frenSay = 0
    private var frenSon = -1
    private var frenKararli = 0

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func startScan() {
        guard central.state == .poweredOn else { status = "Bluetooth kapalı"; return }
        foundDevices.removeAll()
        status = "ELM327 aranıyor... Listeden seç"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { self.central.stopScan() }
    }

    func connect(to p: CBPeripheral) {
        central.stopScan()
        self.peripheral = p
        selectedName = p.name ?? "Bilinmeyen"
        status = "\(selectedName) bağlanılıyor..."
        central.connect(p, options: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { status = "Bluetooth kapalı" }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        if !foundDevices.contains(where: { $0.identifier == peripheral.identifier }) {
            DispatchQueue.main.async { self.foundDevices.append(peripheral) }
        }
        if let n = peripheral.name, !selectedName.isEmpty, n == selectedName {
            connect(to: peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices(nil)
        status = "Bağlandı, servis aranıyor..."
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for s in services { peripheral.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for c in chars {
            if c.properties.contains(.notify) || c.properties.contains(.indicate) { notifyChar = c; peripheral.setNotifyValue(true, for: c) }
            if c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse) { writeChar = c }
        }
        if writeChar != nil && notifyChar != nil { Task { await initELM() } }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, let str = String(data: data, encoding: .utf8) else { return }
        buffer += str
        while let idx = buffer.firstIndex(of: ">") {
            let packet = String(buffer[..<idx])
            buffer = String(buffer[buffer.index(after: idx)...])
            parseResponse(packet)
        }
        if buffer.count > 2048 { buffer = "" }
    }

    private func send(_ cmd: String) async {
        guard let p = peripheral, let c = writeChar else { return }
        let data = (cmd + "\r").data(using: .utf8)!
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(data, for: c, type: type)
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func initELM() async {
        status = "ELM327 başlatılıyor..."
        for cmd in ["ATZ","ATE0","ATL0","ATS0","ATH0","ATSP0","0100"] {
            await send(cmd); try? await Task.sleep(nanoseconds: 400_000_000)
        }
        await MainActor.run { self.status = "ELM327 hazır"; self.vehicle.connected = true }
        startPolling()
    }

    private func startPolling() {
        guard !polling else { return }; polling = true
        pollTask = Task {
            let pids = ["010C","010D","0105","012F","0111","ATRV","221102"]
            var i = 0
            while polling && !Task.isCancelled {
                await send(pids[i % pids.count]); i += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func hv(_ s: String, _ idx: Int) -> Int {
        guard s.count >= idx + 2 else { return 0 }
        let a = s.index(s.startIndex, offsetBy: idx)
        let b = s.index(a, offsetBy: 2)
        return Int(s[a..<b], radix: 16) ?? 0
    }

    private func parseResponse(_ resp: String) {
        let clean = resp.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").uppercased()
        if clean.isEmpty { return }
        if let r = clean.range(of: "410C") {
            let t = String(clean[r.upperBound...]); if t.count >= 4 { let v = (hv(t,0)*256+hv(t,2))/4; DispatchQueue.main.async { self.vehicle.rpm = v } }
        }
        if let r = clean.range(of: "410D") {
            let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.speed = self.hv(t,0) } }
        }
        if let r = clean.range(of: "4105") {
            let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.coolant = self.hv(t,0)-40 } }
        }
        if let r = clean.range(of: "412F") {
            let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.fuelLevel = Double(self.hv(t,0))*100/255 } }
        }
        if let r = clean.range(of: "4111") {
            let t = String(clean[r.upperBound...]); if t.count >= 2 { DispatchQueue.main.async { self.vehicle.throttle = Double(self.hv(t,0))*100/255 } }
        }
        if clean.contains("V") && clean.count < 8 {
            let v = clean.replacingOccurrences(of: "V", with: ""); if let d = Double(v) { DispatchQueue.main.async { self.vehicle.voltage = d } }
        }
        if let r = clean.range(of: "621102") {
            let t = String(clean[r.upperBound...]); if t.count >= 2 {
                let raw = hv(t,0)
                var ham = (raw & 16) != 0 ? 1 : 0
                if FREN_TERS { ham = ham == 1 ? 0 : 1 }
                if ham == frenSon { frenSay += 1 } else { frenSon = ham; frenSay = 1 }
                if frenSay >= 3 { frenKararli = ham }
                DispatchQueue.main.async { self.vehicle.frenRaw = raw; self.vehicle.fren = self.frenKararli == 1 ? "BASILI" : "BIRAKILI" }
            }
        }
        DispatchQueue.main.async { self.vehicle.lastUpdate = Date() }
    }
}

// ---------- ASİSTAN ----------
enum AssistantTool: String { case playMusic, stopMusic, openCamera, closeCamera, navigateTo, mapControl, getVehicleStatus, selectDriver, getSavedAddresses, recenterMap, toggleTraffic }

class AIAssistant: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var lastHeard = ""
    @Published var lastAnswer = ""
    var onTool: ((AssistantTool, [String: Any]) -> Void)?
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
        guard let req = request else { return }; req.shouldReportPartialResults = false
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
            var q = t.replacingOccurrences(of: "çal", with: "").replacingOccurrences(of: "müziği", with: "").replacingOccurrences(of: "şarkıyı", with: "").trimmingCharacters(in: .whitespaces)
            if q.isEmpty { q = "müzik" }
            onTool?(.playMusic, ["query": q]); speak("\(q) çalınıyor."); return
        }
        if t.contains("müziği durdur") || t.contains("müziği kapat") { onTool?(.stopMusic, [:]); speak("Müzik durduruldu."); return }
        if t.contains("kamera") && t.contains("aç") { onTool?(.openCamera, [:]); speak("Kamera açıldı."); return }
        if t.contains("kamera") && t.contains("kapat") { onTool?(.closeCamera, [:]); speak("Kamera kapatıldı."); return }
        if t.contains("merkeze al") || t.contains("takip et") || t.contains("beni göster") { onTool?(.mapControl, ["action": "merkez"]); speak("Merkeze aldım, takip başladı."); return }
        if t.contains("genel görünüm") || t.contains("tüm rota") || t.contains("uzaklaştır") || t.contains("yukarıdan bak") { onTool?(.mapControl, ["action": "genel"]); speak("Genel görünüm, tüm rota gösteriliyor."); return }
        if t.contains("yakınlaştır") { onTool?(.mapControl, ["action": "yakin"]); speak("Bir kademe yakınlaştırdım."); return }
        if t.contains("trafik") { onTool?(.toggleTraffic, [:]); speak("Trafik durumu değiştirildi."); return }
        if t.contains("haritayı ortala") || t.contains("konuma dön") { onTool?(.recenterMap, [:]); speak("Harita ortalandı."); return }
        if t.contains("git") || t.contains("rota") || t.contains("navigasyon") {
            var dest = t.replacingOccurrences(of: "git", with: "").replacingOccurrences(of: "rota", with: "").replacingOccurrences(of: "navigasyon", with: "").trimmingCharacters(in: .whitespaces)
            if dest.isEmpty { dest = "Ev" }
            onTool?(.navigateTo, ["destination": dest]); speak("\(dest) için rota oluşturuluyor."); return
        }
        if t.contains("hızım") || t.contains("araba") || t.contains("durum") || t.contains("devir") || t.contains("yakıt") {
            if let v = getVehicle?() { speak("Hızın \(v.speed), devrin \(v.rpm), yakıtın yüzde \(Int(v.fuelLevel)), fren \(v.fren).") } else { speak("Araba bağlı değil.") }
            return
        }
        if t.contains("sürücü") { onTool?(.selectDriver, ["driver": t]); speak("Sürücü değiştirildi."); return }
        if t.contains("kayıtlı yer") { onTool?(.getSavedAddresses, [:]); speak("Kayıtlı yerler: Ev, İş."); return }
        speak("Anlamadım, tekrar söyler misin?")
    }
}

// ---------- HARİTA ----------
class MapViewModel: ObservableObject {
    @Published var position = MapCameraPosition.userLocation(fallback: .automatic)
    @Published var showTraffic = false
    @Published var route: MKRoute?
    @Published var destinationText = ""
    func mapControl(_ action: String) {
        switch action {
        case "merkez": position = .userLocation(fallback: .automatic)
        case "genel": if let r = route { position = .rect(r.polyline.boundingMapRect) }
        case "yakin": position = .userLocation(fallback: .automatic)
        case "uzak": position = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 36.9, longitude: 30.7), span: MKCoordinateSpan(latitudeDelta: 0.3, longitudeDelta: 0.3)))
        default: break
        }
    }
    func navigate(to dest: String) {
        let req = MKLocalSearch.Request(); req.naturalLanguageQuery = dest.isEmpty ? "Ev" : dest
        MKLocalSearch(request: req).start { resp, _ in
            guard let item = resp?.mapItems.first else { return }
            let d = MKDirections.Request(); d.source = .forCurrentLocation(); d.destination = item; d.transportType = .automobile
            MKDirections(request: d).calculate { res, _ in if let r = res?.routes.first { DispatchQueue.main.async { self.route = r; self.position = .rect(r.polyline.boundingMapRect) } } }
        }
    }
    func toggleTraffic() { showTraffic.toggle() }
    func recenter() { position = .userLocation(fallback: .automatic) }
}
struct MapView: View {
    @ObservedObject var vm: MapViewModel
    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $vm.position) {
                UserAnnotation()
                if let r = vm.route { MapPolyline(r.polyline).stroke(.blue, lineWidth: 6) }
            }.mapStyle(vm.showTraffic ? .standard(traffic: .automatic) : .standard)
            HStack {
                TextField("Nereye?", text: $vm.destinationText).textFieldStyle(.roundedBorder).background(.white)
                Button("Rota") { vm.navigate(to: vm.destinationText) }.buttonStyle(.borderedProminent)
            }.padding()
        }
    }
}

// ---------- MÜZİK ----------
class MusicManager: ObservableObject {
    @Published var nowPlaying = "Müzik yok (30sn önizleme)"
    private var player: AVPlayer?
    func play(query: String) {
        nowPlaying = "\(query) çalınıyor... (önizleme)"
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "https://itunes.apple.com/search?term=\(q)&media=music&limit=1") else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let d = data, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let res = j["results"] as? [[String: Any]], let f = res.first,
                  let pv = f["previewUrl"] as? String, let pu = URL(string: pv) else { return }
            DispatchQueue.main.async { self.player = AVPlayer(url: pu); self.player?.play(); self.nowPlaying = (f["trackName"] as? String ?? query) + " (önizleme)" }
        }.resume()
    }
    func stop() { player?.pause(); nowPlaying = "Müzik durduruldu." }
}

// ---------- KAMERA ----------
class CameraManager: ObservableObject { @Published var isOpen = false; func open() { isOpen = true }; func close() { isOpen = false } }
struct CameraView: View { var body: some View { CameraPreview().ignoresSafeArea() } }
struct CameraPreview: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView(); let s = AVCaptureSession(); s.sessionPreset = .high
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let inp = try? AVCaptureDeviceInput(device: dev) else { return v }
        s.addInput(inp); let l = AVCaptureVideoPreviewLayer(session: s); l.videoGravity = .resizeAspectFill; l.frame = UIScreen.main.bounds; v.layer.addSublayer(l)
        context.coordinator.session = s
        DispatchQueue.global().async { s.startRunning() }; return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    class Coordinator { var session: AVCaptureSession?; deinit { session?.stopRunning() } }
}

// ---------- SEFER ----------
class TripManager: ObservableObject {
    @Published var distanceKm: Double = 0
    @Published var maxSpeed = 0
    @Published var maxRpm = 0
    @Published var hardBrake = 0
    @Published var hardAccel = 0
    private var active = false
    private var lastSpeed = 0
    private var lastTime = Date()
    private var lastEvent = Date.distantPast
    func update(_ v: VehicleData) {
        let now = Date()
        if v.rpm > 400 {
            if !active { active = true; lastSpeed = v.speed; lastTime = now }
            let dt = now.timeIntervalSince(lastTime)
            if dt > 0 && dt < 10 {
                distanceKm += Double(v.speed) * dt / 3600
                let ivme = Double(v.speed - lastSpeed) / dt
                if now.timeIntervalSince(lastEvent) > 3 {
                    if ivme > 8 { hardAccel += 1; lastEvent = now }
                    if ivme < -10 { hardBrake += 1; lastEvent = now }
                }
            }
            maxSpeed = max(maxSpeed, v.speed); maxRpm = max(maxRpm, v.rpm)
            lastSpeed = v.speed; lastTime = now
        } else if active && v.rpm <= 50 { active = false }
    }
}

// ---------- DASHBOARD ----------
struct ContentView: View {
    @StateObject var ble = BLEManager()
    @StateObject var assistant = AIAssistant()
    @StateObject var music = MusicManager()
    @StateObject var camera = CameraManager()
    @StateObject var trip = TripManager()
    @StateObject var mapVM = MapViewModel()
    @State private var showMap = false
    @State private var showDevices = false
    @State private var locManager = CLLocationManager()
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(ble.status).bold()
                Text("\(ble.vehicle.speed) km/h").font(.system(size: 64, weight: .bold))
                Text("Devir: \(ble.vehicle.rpm) rpm | Hararet: \(ble.vehicle.coolant)°C")
                Text("Yakıt: %\(Int(ble.vehicle.fuelLevel)) | Gaz: %\(Int(ble.vehicle.throttle)) | Voltaj: \(ble.vehicle.voltage, specifier: "%.1f")V")
                Text("Fren: \(ble.vehicle.fren) (raw: \(ble.vehicle.frenRaw))").foregroundColor(ble.vehicle.fren == "BASILI" ? .red : .green)
                Text("Sefer: \(trip.distanceKm, specifier: "%.1f") km | Maks: \(trip.maxSpeed) | Sert Fren: \(trip.hardBrake)")
                Text("🎵 \(music.nowPlaying)").font(.caption)
                Text("Asistan duydum: \(assistant.lastHeard)").font(.caption)
                Text("Asistan dedim: \(assistant.lastAnswer)").font(.caption)
                HStack {
                    Button("ELM327'yi Ara") { ble.startScan(); showDevices = true }
                    Button("🎤 Konuş") { assistant.listen() }
                    Button("🗺 Harita") { showMap.toggle() }
                }.buttonStyle(.bordered)
                if showDevices {
                    VStack(alignment: .leading) {
                        Text("Bulunan cihazlar - kendi adaptörüne bas:").bold().font(.caption)
                        ForEach(ble.foundDevices, id: \.identifier) { dev in
                            Button(dev.name ?? "İsimsiz - \(dev.identifier.uuidString.prefix(8))") { ble.connect(to: dev); showDevices = false }
                                .buttonStyle(.bordered).font(.caption)
                        }
                    }
                }
                if showMap { MapView(vm: mapVM).frame(height: 300) }
                if camera.isOpen { CameraView().frame(height: 220) }
            }.padding()
        }
        .onAppear {
            locManager.requestWhenInUseAuthorization()
            assistant.onTool = { tool, params in
                switch tool {
                case .playMusic: music.play(query: params["query"] as? String ?? "")
                case .stopMusic: music.stop()
                case .openCamera: camera.open()
                case .closeCamera: camera.close()
                case .mapControl: mapVM.mapControl(params["action"] as? String ?? "merkez")
                case .navigateTo: mapVM.navigate(to: params["destination"] as? String ?? ""); showMap = true
                case .toggleTraffic: mapVM.toggleTraffic()
                case .recenterMap: mapVM.recenter()
                default: break
                }
            }
            assistant.getVehicle = { ble.vehicle }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in trip.update(ble.vehicle) }
    }
}

@main
struct ODESportApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
