// ODESport - PARCA 1 / 2
import SwiftUI
import CoreBluetooth
import MapKit
import Speech
import AVFoundation
import CoreLocation
import Foundation
import WebKit

let FREN_TERS: Bool = false
let GEMINI_API_KEY = ""

struct TripRecord: Codable, Identifiable {
    var id = UUID()
    var baslangic: String
    var bitis: String
    var sure_s: Int
    var mesafe_km: Double
    var ort_hiz_kmh: Double
    var maks_hiz_kmh: Int
    var maks_devir: Int
    var ort_voltaj: Double
    var ort_su_sicakligi: Double
    var ani_fren: Int
    var ani_hizlanma: Int
    var surucu: String
}

struct Driver: Codable, Identifiable {
    var id = UUID()
    var name: String
    var total_km: Double = 0
    var trips: Int = 0
    var max_speed: Int = 0
    var score: Int = 100
}

struct ValetEvent: Codable, Identifiable {
    var id = UUID()
    var date: String
    var text: String
}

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
    var gear = "P/N"
    var klima = "OFF"
    var disSicaklik = 0
    var stft: Double = 0
    var ltft: Double = 0
    var fuelLiters: Double = 0
    var rangeKm = 0
    var fuelRawPct: Double = -1
    var instantLh: Double = 0
    var updatedAt: Date = Date.distantPast
    var kompresor = "OFF"
    var kompresorRaw = 0
    var mil = false
    var dtcs: [String] = []
    var gearRaw = 0
    var klimaRaw = 0
}

struct DriveRecord: Codable {
    var date: String
    var rpm: Int
    var speed: Int
    var coolant: Int
    var voltage: Double
    var fuelLevel: Double
    var gear: String
    var klima: String
    var load: Double
    var throttle: Double
}

class DriveLogger: ObservableObject {
    @Published var drives: [DriveRecord] = []
    private let key = "odesport_drives"
    init() { load() }
    func load() {
        if let d = UserDefaults.standard.data(forKey: key) {
            if let decoded = try? JSONDecoder().decode([DriveRecord].self, from: d) {
                drives = decoded
            }
        }
    }
    func saveDrive(_ v: VehicleData) {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        let rec = DriveRecord(
            date: f.string(from: Date()),
            rpm: v.rpm,
            speed: v.speed,
            coolant: v.coolant,
            voltage: v.voltage,
            fuelLevel: v.fuelLevel,
            gear: v.gear,
            klima: v.klima,
            load: v.load,
            throttle: v.throttle
        )
        drives.append(rec)
        if drives.count > 500 { drives.removeFirst(drives.count - 500) }
        if let data = try? JSONEncoder().encode(drives) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    func summaryForAI() -> String {
        if drives.isEmpty { return "Henuz kayitli surus yok." }
        let last100 = drives.suffix(100)
        var s = "Toplam kayit var. Son surus ozeti:\n"
        for d in last100 {
            s += d.date + " hararet " + String(d.coolant) + " voltaj " + String(d.voltage) + " yakit " + String(Int(d.fuelLevel)) + " devir " + String(d.rpm) + " hiz " + String(d.speed) + " vites " + d.gear + "\n"
        }
        return s
    }
    func localAnalysis(days: Int) -> String {
        if drives.isEmpty { return "Son gunde kayitli sefer yok." }
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        let kes = Date().addingTimeInterval(Double(-days * 86400))
        let a = drives.filter { d in
            if let dt = f.date(from: d.date) { return dt >= kes } else { return false }
        }.sorted { (f.date(from: $0.date) ?? Date()) < (f.date(from: $1.date) ?? Date()) }
        if a.isEmpty { return "Son gunde kayitli sefer yok." }
        let avgCool = a.map { $0.coolant }.reduce(0, +) / max(1, a.count)
        let avgVolt = a.map { $0.voltage }.reduce(0, +) / Double(max(1, a.count))
        let maxSpeed = a.map { $0.speed }.max() ?? 0
        let maxRpm = a.map { $0.rpm }.max() ?? 0
        return "Son " + String(days) + " gun analizi: " + String(a.count) + " sefer. Ortalama hararet " + String(avgCool) + " derece. Ortalama voltaj " + String(avgVolt) + " volt. Maks hiz " + String(maxSpeed) + " km. Maks devir " + String(maxRpm) + " rpm."
    }
    func summaryEmail() -> String {
        if drives.isEmpty { return "Henuz kayitli surus yok." }
        let last = drives.suffix(50)
        let maxRpm = last.map { $0.rpm }.max() ?? 0
        let maxSpeed = last.map { $0.speed }.max() ?? 0
        let avgCool = last.map { $0.coolant }.reduce(0, +) / max(1, last.count)
        let avgVolt = last.map { $0.voltage }.reduce(0, +) / Double(max(1, last.count))
        return "Odesport Sefer Ozeti\nBaslangic: \(last.first?.date ?? "")\nBitis: \(last.last?.date ?? "")\nKayit sayisi: \(last.count)\nMaksimum hiz: \(maxSpeed) km/h\nMaksimum devir: \(maxRpm) rpm\nOrtalama hararet: \(avgCool) C\nOrtalama voltaj: \(avgVolt) V\nSon yakit: %\(Int(last.last?.fuelLevel ?? 0))\n"
    }
    func csvText() -> String {
        var csv = "tarih,hararet,voltaj,yakit,devir,hiz,vites,klima,yuk,gaz\n"
        for d in drives {
            csv += "\(d.date),\(d.coolant),\(d.voltage),\(d.fuelLevel),\(d.rpm),\(d.speed),\(d.gear),\(d.klima),\(d.load),\(d.throttle)\n"
        }
        return csv
    }
}

class TripManager: ObservableObject {
    @Published var trips: [TripRecord] = []
    @Published var aktifVar = false
    @Published var aktifMesafe: Double = 0
    @Published var aktifFren = 0
    @Published var aktifHizlanma = 0
    private let key = "odesport_trips_v7"
    private var bas: Date?
    private var son: Date?
    private var mesafe = 0.0
    private var hizTop = 0.0
    private var hizN = 0
    private var maksHiz = 0
    private var maksDevir = 0
    private var voltTop = 0.0
    private var voltN = 0
    private var suTop = 0.0
    private var suN = 0
    private var fren = 0
    private var hizlanma = 0
    private var oncekiHiz = 0.0
    private var oncekiZaman = Date()
    private var sonOlay = Date.distantPast
    var activeDriverName = "Sinan"
    init() {
        if let d = UserDefaults.standard.data(forKey: key) {
            if let dec = try? JSONDecoder().decode([TripRecord].self, from: d) { trips = dec }
        }
    }
    func save() {
        if let d = try? JSONEncoder().encode(trips) { UserDefaults.standard.set(d, forKey: key) }
    }
    func isle(_ v: VehicleData) {
        let simdi = Date()
        let rpm = v.rpm
        let hiz = Double(v.speed)
        if rpm > 400 {
            if bas == nil {
                bas = simdi
                son = simdi
                mesafe = 0
                hizTop = 0
                hizN = 0
                maksHiz = 0
                maksDevir = 0
                voltTop = 0
                voltN = 0
                suTop = 0
                suN = 0
                fren = 0
                hizlanma = 0
                oncekiHiz = hiz
                oncekiZaman = simdi
                sonOlay = Date.distantPast
                DispatchQueue.main.async { self.aktifVar = true }
            }
            let dt = simdi.timeIntervalSince(oncekiZaman)
            if dt > 0 && dt < 10 {
                mesafe += hiz * dt / 3600
                let ivme = (hiz - oncekiHiz) / dt
                if simdi.timeIntervalSince(sonOlay) > 3 && ivme > 8 { hizlanma += 1; sonOlay = simdi }
                if simdi.timeIntervalSince(sonOlay) > 3 && ivme < -10 { fren += 1; sonOlay = simdi }
            }
            hizTop += hiz
            hizN += 1
            maksHiz = max(maksHiz, v.speed)
            maksDevir = max(maksDevir, rpm)
            if v.voltage > 0 { voltTop += v.voltage; voltN += 1 }
            suTop += Double(v.coolant)
            suN += 1
            oncekiHiz = hiz
            oncekiZaman = simdi
            son = simdi
            DispatchQueue.main.async {
                self.aktifMesafe = self.mesafe
                self.aktifFren = self.fren
                self.aktifHizlanma = self.hizlanma
            }
        } else if bas != nil && rpm <= 50 {
            bitir()
        }
        if let s = son, bas != nil, simdi.timeIntervalSince(s) > 90 { bitir() }
    }
    func bitir() {
        guard let b = bas else { return }
        let bit = son ?? Date()
        let sure = Int(bit.timeIntervalSince(b))
        bas = nil
        son = nil
        DispatchQueue.main.async { self.aktifVar = false }
        if sure < 20 { return }
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        let rec = TripRecord(
            baslangic: f.string(from: b),
            bitis: f.string(from: bit),
            sure_s: sure,
            mesafe_km: (mesafe * 100).rounded() / 100,
            ort_hiz_kmh: hizN > 0 ? (hizTop / Double(hizN) * 10).rounded() / 10 : 0,
            maks_hiz_kmh: maksHiz,
            maks_devir: maksDevir,
            ort_voltaj: voltN > 0 ? (voltTop / Double(voltN) * 10).rounded() / 10 : 0,
            ort_su_sicakligi: suN > 0 ? (suTop / Double(suN) * 10).rounded() / 10 : 0,
            ani_fren: fren,
            ani_hizlanma: hizlanma,
            surucu: activeDriverName
        )
        trips.append(rec)
        save()
    }
    func ozet() -> String {
        guard let son = trips.last else { return "Henuz tamamlanmis sefer yok." }
        return "Son sefer: \(son.baslangic) - \(son.mesafe_km) km, \(son.sure_s / 60) dk, maks hiz \(son.maks_hiz_kmh), ani fren \(son.ani_fren), ani hizlanma \(son.ani_hizlanma), surucu \(son.surucu)."
    }
}

class DriverManager: ObservableObject {
    @Published var drivers: [Driver] = [Driver(name: "Sinan")]
    @Published var activeId: UUID?
    private let key = "odesport_drivers_v7"
    private let activeKey = "odesport_active_driver_v7"
    init() {
        if let d = UserDefaults.standard.data(forKey: key) {
            if let dec = try? JSONDecoder().decode([Driver].self, from: d) { drivers = dec }
        }
        if let s = UserDefaults.standard.string(forKey: activeKey), let id = UUID(uuidString: s) {
            activeId = id
        } else {
            activeId = drivers.first?.id
        }
    }
    func save() {
        if let d = try? JSONEncoder().encode(drivers) { UserDefaults.standard.set(d, forKey: key) }
        if let a = activeId { UserDefaults.standard.set(a.uuidString, forKey: activeKey) }
    }
    func add(name: String) {
        drivers.append(Driver(name: name))
        save()
    }
    func activeName() -> String {
        return drivers.first(where: { $0.id == activeId })?.name ?? "Sinan"
    }
}

class ValetManager: ObservableObject {
    @Published var enabled = false
    @Published var maxRpm = 3000
    @Published var maxSpeed = 90
    @Published var events: [ValetEvent] = []
    private let key = "odesport_valet_v7"
    init() {
        if let d = UserDefaults.standard.data(forKey: key) {
            if let dec = try? JSONDecoder().decode([ValetEvent].self, from: d) { events = dec }
        }
        enabled = UserDefaults.standard.bool(forKey: "odesport_valet_on")
    }
    func save() {
        if let d = try? JSONEncoder().encode(events) { UserDefaults.standard.set(d, forKey: key) }
        UserDefaults.standard.set(enabled, forKey: "odesport_valet_on")
    }
    func kontrol(_ v: VehicleData) -> String? {
        guard enabled else { return nil }
        var msg: String? = nil
        if v.rpm > maxRpm { msg = "Valet devir asti: \(v.rpm) rpm" }
        if v.speed > maxSpeed { msg = "Valet hiz asti: \(v.speed) km/h" }
        if let m = msg {
            let f = DateFormatter()
            f.dateFormat = "dd.MM HH:mm"
            events.append(ValetEvent(date: f.string(from: Date()), text: m))
            if events.count > 50 { events.removeFirst() }
            save()
        }
        return msg
    }
}

class EmailSender {
    static func send(to gmail: String, appPassword: String, csv: String, summary: String = "", completion: @escaping (Bool, String) -> Void) {
        guard !gmail.isEmpty, !appPassword.isEmpty else {
            completion(false, "Once Ayarlar'a Gmail adresini ve uygulama sifreni yazman lazim Sinan.")
            return
        }
        var input: InputStream?
        var output: OutputStream?
        Stream.getStreamsToHost(withName: "smtp.gmail.com", port: 465, inputStream: &input, outputStream: &output)
        guard let out = output, let inp = input else {
            completion(false, "Baglanti kurulamadi.")
            return
        }
        out.setProperty(StreamSocketSecurityLevel.negotiatedSSL, forKey: .socketSecurityLevelKey)
        inp.setProperty(StreamSocketSecurityLevel.negotiatedSSL, forKey: .socketSecurityLevelKey)
        out.open()
        inp.open()
        func readLine() -> String {
            var data = Data()
            var byte: UInt8 = 0
            while inp.streamStatus != .atEnd {
                if inp.read(&byte, maxLength: 1) > 0 {
                    data.append(byte)
                    if byte == 10 { break }
                } else { break }
            }
            return String(data: data, encoding: .utf8) ?? ""
        }
        func readResponse() -> String {
            var full = ""
            while true {
                let line = readLine()
                full += line
                if line.count >= 4 {
                    let idx = line.index(line.startIndex, offsetBy: 3)
                    if line[idx] == " " { break }
                    if line[idx] == "-" { continue }
                }
                if line.isEmpty { break }
            }
            return full
        }
        func sendLine(_ s: String) {
            let d = (s + "\r\n").data(using: .utf8)!
            _ = d.withUnsafeBytes { out.write($0.bindMemory(to: UInt8.self).baseAddress!, maxLength: d.count) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = readResponse()
            sendLine("EHLO ODESport")
            _ = readResponse()
            sendLine("AUTH LOGIN")
            _ = readResponse()
            sendLine(Data(gmail.utf8).base64EncodedString())
            _ = readResponse()
            sendLine(Data(appPassword.replacingOccurrences(of: " ", with: "").utf8).base64EncodedString())
            let authResp = readResponse()
            if !authResp.contains("235") {
                DispatchQueue.main.async { completion(false, "Gmail girisi olmadi. Kod: \(authResp)") }
                out.close()
                inp.close()
                return
            }
            sendLine("MAIL FROM:<\(gmail)>")
            _ = readResponse()
            sendLine("RCPT TO:<\(gmail)>")
            _ = readResponse()
            sendLine("DATA")
            _ = readResponse()
            let body = "To: \(gmail)\r\nSubject: Odesport Sefer Ozeti\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n\(summary)\nDetayli veriler:\n\(csv)\r\n.\r\n"
            sendLine(body)
            let dataResp = readResponse()
            sendLine("QUIT")
            out.close()
            inp.close()
            DispatchQueue.main.async {
                if dataResp.contains("250") {
                    completion(true, "Sürüşün mailine gönderildi Sinan.")
                } else {
                    completion(false, "Mail gönderilemedi.")
                }
            }
        }
    }
}
class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var vehicle = VehicleData()
    @Published var status = "Bağlı değil"
    @Published var foundDevices: [CBPeripheral] = []
    @Published var selectedName = ""
    @Published var lastRaw = "Henuz veri gelmedi"
    @Published var packetCount = 0
    @Published var protocolName = "-"
    @Published var dtcStatus = "Henuz okunmadi"
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var buffer = ""
    private var polling = false
    private var lastPacketTime = Date.distantPast
    private var waitContinuation: CheckedContinuation<String, Never>?
    private let contLock = NSLock()
    private func safeResume(_ s: String) {
        contLock.lock()
        defer { contLock.unlock() }
        if let c = waitContinuation {
            waitContinuation = nil
            c.resume(returning: s)
        }
    }
    var onValetAlert: ((String) -> Void)?
    var onVehicleUpdate: ((VehicleData) -> Void)?
    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }
    func startScan() {
        guard central.state == .poweredOn else { status = "Bluetooth kapalı"; return }
        foundDevices.removeAll()
        status = "JFIND JF327 aranıyor..."
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.central.stopScan() }
    }
    func connect(to p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        selectedName = p.name ?? ""
        status = "baglaniliyor..."
        central.connect(p, options: nil)
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { startScan() }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        if !foundDevices.contains(where: { $0.identifier == peripheral.identifier }) {
            DispatchQueue.main.async { self.foundDevices.append(peripheral) }
        }
        let n = (peripheral.name ?? "").uppercased()
        if n.contains("JFIND") || n.contains("JF327") { connect(to: peripheral) }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices(nil)
        status = "Bağlandı, servis aranıyor..."
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        polling = false
        status = "Bağlantı koptu, tekrar aranıyor..."
        DispatchQueue.main.async { self.vehicle.connected = false }
        startScan()
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.properties.contains(.notify) || c.properties.contains(.indicate) {
                notifyChar = c
                peripheral.setNotifyValue(true, for: c)
            }
            if c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse) { writeChar = c }
            if c.properties.contains(.read) && writeChar == nil { writeChar = c }
        }
        if writeChar != nil || notifyChar != nil {
            Task { await initELM() }
        } else {
            status = "Karakteristik bulunamadı"
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) ?? ""
        if str.isEmpty { return }
        buffer += str
        lastPacketTime = Date()
        while let idx = buffer.firstIndex(of: ">") {
            let packet = String(buffer[..<idx])
            buffer = String(buffer[buffer.index(after: idx)...])
            let up = packet.uppercased()
            if up.contains("NO DATA") || up.contains("SEARCHING") || up.contains("UNABLE") {
                safeResume(packet)
                continue
            }
            DispatchQueue.main.async {
                self.lastRaw = packet.trimmingCharacters(in: .whitespacesAndNewlines)
                self.packetCount += 1
            }
            safeResume(packet)
            parseResponse(packet)
        }
        if buffer.count > 4096 { buffer = "" }
    }
    private func sendRaw(_ cmd: String) {
        guard let p = peripheral, let c = writeChar else { return }
        p.writeValue((cmd + "\r").data(using: .utf8)!, for: c, type: c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }
    private func sendAndWait(_ cmd: String, timeoutMs: Int = 2000) async -> String {
        sendRaw(cmd)
        return await withCheckedContinuation { cont in
            contLock.lock()
            waitContinuation = cont
            contLock.unlock()
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeoutMs) * 1_000_000)
                self.safeResume("")
            }
        }
    }
    private func send(_ cmd: String) async {
        sendRaw(cmd)
        try? await Task.sleep(nanoseconds: 120_000_000)
    }
    private func initELM() async {
        await MainActor.run { self.status = "ELM327 başlatılıyor..." }
        _ = await sendAndWait("ATZ", timeoutMs: 3000)
        try? await Task.sleep(nanoseconds: 500_000_000)
        for cmd in ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT1"] {
            _ = await sendAndWait(cmd, timeoutMs: 1500)
        }
        let protocols = ["ATSP0", "ATSP1", "ATSP2", "ATSP3", "ATSP6", "ATSP0"]
        let names = ["OTOMATIK", "J1850 PWM FOCUS", "J1850 VPW", "ISO9141", "CAN", "OTOMATIK2"]
        var found = false
        for pi in 0..<protocols.count {
            await MainActor.run {
                self.status = "Protokol deneniyor"
                self.protocolName = names[pi]
            }
            _ = await sendAndWait(protocols[pi], timeoutMs: 1500)
            let r = await sendAndWait("0100", timeoutMs: 5000)
            if r.contains("4100") {
                found = true
                await MainActor.run {
                    self.status = "Protokol bulundu"
                    self.protocolName = names[pi]
                    self.lastRaw = r
                }
                break
            }
        }
        if !found {
            await MainActor.run { self.status = "Protokol bulunamadi - kontak acik mi?" }
            return
        }
        await MainActor.run {
            self.status = "ELM327 hazır - veri geliyor"
            self.vehicle.connected = true
        }
        startPolling()
    }
    private func startPolling() {
        guard !polling else { return }
        polling = true
        Task {
            let fast = ["010C", "010D", "0105"]
            let slow = ["0111", "ATRV", "0104", "010F", "0110", "010E", "0106", "0107", "0146"]
            var i = 0
            var slowIdx = 0
            while polling && !Task.isCancelled {
                let cmd = fast[i % fast.count]
                await send(cmd)
                i += 1
                if i % 4 == 0 {
                    let s = slow[slowIdx % slow.count]
                    slowIdx += 1
                    await send(s)
                }
                if i % 12 == 0 {
                    await send("ATSHC410F1")
                    await send("2216C1")
                    await send("221101")
                    await send("221103")
                    await send("2211B6")
                    await send("ATSH7DF")
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }
    func readDTCs() {
        Task {
            let r = await sendAndWait("03", timeoutMs: 5000)
            parseDTC(r)
        }
    }
    func clearDTCs() {
        Task {
            _ = await sendAndWait("04", timeoutMs: 5000)
            DispatchQueue.main.async {
                self.vehicle.dtcs = []
                self.vehicle.mil = false
                self.dtcStatus = "Kodlar silindi"
            }
        }
    }
    private func parseDTC(_ resp: String) {
        let clean = resp.replacingOccurrences(of: " ", with: "").uppercased()
        guard let r = clean.range(of: "43") else {
            DispatchQueue.main.async { self.dtcStatus = "Arıza kodu yok" }
            return
        }
        let t = String(clean[r.upperBound...])
        var codes: [String] = []
        var idx = t.startIndex
        if t.count >= 2 { idx = t.index(idx, offsetBy: 2) }
        while idx < t.endIndex {
            let n1 = t.index(idx, offsetBy: 2, limitedBy: t.endIndex) ?? t.endIndex
            let n2 = t.index(n1, offsetBy: 2, limitedBy: t.endIndex) ?? t.endIndex
            if n1 <= t.endIndex && n2 <= t.endIndex && n1 < n2 {
                let b1 = Int(t[idx..<n1], radix: 16) ?? 0
                let b2 = Int(t[n1..<n2], radix: 16) ?? 0
                if b1 == 0 && b2 == 0 { break }
                let harf = ["P", "C", "B", "U"][(b1 >> 6) & 3]
                let kod = String(format: "%@%d%02X%02X", harf, (b1 >> 4) & 3, b1 & 15, b2)
                codes.append(kod)
            }
            idx = n2
        }
        DispatchQueue.main.async {
            self.vehicle.dtcs = codes
            self.vehicle.mil = !codes.isEmpty
            self.dtcStatus = codes.isEmpty ? "Arıza kodu yok" : codes.joined(separator: ", ")
        }
    }
    private func hv(_ s: String, _ idx: Int) -> Int {
        guard s.count >= idx + 2 else { return 0 }
        let a = s.index(s.startIndex, offsetBy: idx)
        let b = s.index(a, offsetBy: 2)
        return Int(s[a..<b], radix: 16) ?? 0
    }
    private func lastByte(_ t: String) -> Int {
        if t.count >= 2 { return hv(t, t.count - 2) }
        return 0
    }
    private func parseResponse(_ resp: String) {
        let clean = resp.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").uppercased()
        if clean.isEmpty || clean.contains("NODATA") || clean.contains("SEARCHING") || clean.contains("UNABLE") || clean.contains("STOPPED") || clean.contains("7F") { return }
        if clean.hasPrefix("43") { parseDTC(resp); return }
        DispatchQueue.main.async { self.vehicle.updatedAt = Date() }
        if let r = clean.range(of: "621101") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 {
                let raw = self.lastByte(t)
                DispatchQueue.main.async {
                    self.vehicle.frenRaw = raw
                    self.vehicle.klimaRaw = raw
                    self.vehicle.klima = (raw & 1) == 1 ? "ON" : "OFF"
                    self.vehicle.fren = (raw & 2) == 2 ? "BASILI" : "BIRAKILI"
                }
            }
        }
        if let r = clean.range(of: "621103") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 {
                let raw = self.lastByte(t)
                DispatchQueue.main.async {
                    self.vehicle.kompresorRaw = raw
                    self.vehicle.kompresor = (raw & 1) == 1 ? "ON" : "OFF"
                }
            }
        }
        if let r = clean.range(of: "6216C1") {
            let t = String(clean[r.upperBound...])
            if t.count >= 4 {
                let rawPct = Double(self.hv(t, 0) * 256 + self.hv(t, 2)) / 256.0
                DispatchQueue.main.async {
                    if self.vehicle.fuelRawPct < 0 {
                        self.vehicle.fuelRawPct = rawPct
                    } else {
                        self.vehicle.fuelRawPct = self.vehicle.fuelRawPct * 0.8 + rawPct * 0.2
                    }
                    self.vehicle.fuelLevel = self.vehicle.fuelRawPct
                    self.vehicle.fuelLiters = self.vehicle.fuelLevel / 100 * 55
                    self.vehicle.rangeKm = Int(self.vehicle.fuelLiters / 9 * 100)
                }
            }
        }
        if let r = clean.range(of: "6211B6") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 {
                let g = self.hv(t, 0)
                DispatchQueue.main.async {
                    self.vehicle.gearRaw = g
                    let gs = g == 10 ? "P" : g == 128 ? "P/N" : g == 1 ? "R" : g == 16 ? "D" : g == 4 ? "2" : g == 2 ? "1" : "?(\(g))"
                    self.vehicle.gear = gs
                }
            }
        }
        if let r = clean.range(of: "410C") {
            let t = String(clean[r.upperBound...])
            if t.count >= 4 {
                DispatchQueue.main.async { self.vehicle.rpm = (self.hv(t, 0) * 256 + self.hv(t, 2)) / 4 }
            }
        }
        if let r = clean.range(of: "410D") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.speed = self.hv(t, 0) } }
        }
        if let r = clean.range(of: "4105") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.coolant = self.hv(t, 0) - 40 } }
        }
        if let r = clean.range(of: "4111") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.throttle = Double(self.hv(t, 0)) * 100 / 255 } }
        }
        if let r = clean.range(of: "4104") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.load = Double(self.hv(t, 0)) * 100 / 255 } }
        }
        if let r = clean.range(of: "410F") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.intakeTemp = self.hv(t, 0) - 40 } }
        }
        if let r = clean.range(of: "4110") {
            let t = String(clean[r.upperBound...])
            if t.count >= 4 {
                DispatchQueue.main.async {
                    self.vehicle.maf = Double(self.hv(t, 0) * 256 + self.hv(t, 2)) / 100
                    self.vehicle.instantLh = self.vehicle.maf * 0.329
                }
            }
        }
        if let r = clean.range(of: "410E") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.advance = Double(self.hv(t, 0)) / 2 - 64 } }
        }
        if let r = clean.range(of: "4106") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.stft = (Double(self.hv(t, 0)) - 128) * 100 / 128 } }
        }
        if let r = clean.range(of: "4107") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.ltft = (Double(self.hv(t, 0)) - 128) * 100 / 128 } }
        }
        if let r = clean.range(of: "4146") {
            let t = String(clean[r.upperBound...])
            if t.count >= 2 { DispatchQueue.main.async { self.vehicle.disSicaklik = self.hv(t, 0) - 40 } }
        }
        if clean.contains("V") && clean.count < 12 {
            let v = clean.replacingOccurrences(of: "V", with: "").replacingOccurrences(of: "ATRV", with: "")
            if let d = Double(v) { DispatchQueue.main.async { self.vehicle.voltage = d } }
        }
        DispatchQueue.main.async { self.onVehicleUpdate?(self.vehicle) }
    }
    func testRPM() {
        Task { _ = await sendAndWait("010C", timeoutMs: 3000) }
    }
     }
    // ODESport - PARCA 2 / 2 - Parca 1'in altina yapistir }

class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
     
    @Published var region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 41.0082, longitude: 28.9784), span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05))
    @Published var lastCoord: CLLocationCoordinate2D? = nil
    let manager = CLLocationManager()
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let loc = locations.last {
            DispatchQueue.main.async {
                self.region.center = loc.coordinate
                self.lastCoord = loc.coordinate
            }
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }
}

class NavManager: ObservableObject {
    @Published var destination: String = ""
    @Published var route: MKRoute? = nil
    @Published var mapMode = "takip"
    @Published var zoomLevel = 0
    @Published var routeCoords: [CLLocationCoordinate2D] = []
    var onSpeak: ((String) -> Void)?
    func searchAndRoute(from: CLLocationCoordinate2D, query: String, completion: @escaping (MKRoute?) -> Void) {
        destination = query
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        req.region = MKCoordinateRegion(center: from, latitudinalMeters: 50000, longitudinalMeters: 50000)
        MKLocalSearch(request: req).start { resp, _ in
            guard let item = resp?.mapItems.first else { completion(nil); return }
            let req2 = MKDirections.Request()
            req2.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
            req2.destination = item
            req2.transportType = .automobile
            MKDirections(request: req2).calculate { r, _ in
                let route = r?.routes.first
                DispatchQueue.main.async {
                    self.route = route
                    self.routeCoords = route?.polyline.coordinates ?? []
                }
                completion(route)
            }
        }
    }
    func mapControl(_ action: String, map: MKMapView?, userCoord: CLLocationCoordinate2D?) {
        guard let map = map else { return }
        if action == "genel" {
            mapMode = "genel"
            zoomLevel = 0
            if let rt = route {
                map.setVisibleMapRect(rt.polyline.boundingMapRect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: true)
            }
        } else if action == "yakin" || action == "uzak" {
            let d = action == "yakin" ? 1 : -1
            let nd = max(-3, min(3, zoomLevel + d))
            if nd == zoomLevel { return }
            zoomLevel = nd
            var reg = map.region
            reg.span.latitudeDelta /= d > 0 ? 1.6 : 0.625
            reg.span.longitudeDelta /= d > 0 ? 1.6 : 0.625
            map.setRegion(reg, animated: true)
        } else {
            mapMode = "takip"
            zoomLevel = 0
            if let c = userCoord {
                let cam = MKMapCamera(lookingAtCenter: c, fromDistance: 400, pitch: 65, heading: 0)
                map.setCamera(cam, animated: true)
            }
        }
    }
}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        var c = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&c, range: NSRange(location: 0, length: pointCount))
        return c
    }
}

struct NavMapView: UIViewControllerRepresentable {
    @ObservedObject var location: LocationManager
    @ObservedObject var nav: NavManager
    func makeUIViewController(context: Context) -> UIViewController {
        let vc = UIViewController()
        let map = MKMapView(frame: .zero)
        map.showsUserLocation = true
        map.delegate = context.coordinator
        vc.view.addSubview(map)
        map.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            map.topAnchor.constraint(equalTo: vc.view.topAnchor),
            map.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor),
            map.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor),
            map.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor)
        ])
        context.coordinator.map = map
        return vc
    }
    func updateUIViewController(_ ui: UIViewController, context: Context) {
        guard let map = context.coordinator.map else { return }
        if let rt = nav.route {
            map.removeOverlays(map.overlays)
            map.addOverlay(rt.polyline)
            if nav.mapMode == "genel" {
                map.setVisibleMapRect(rt.polyline.boundingMapRect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: true)
            }
        }
    }
    func makeCoordinator() -> Coord { Coord(nav: nav) }
    class Coord: NSObject, MKMapViewDelegate {
        var map: MKMapView?
        var nav: NavManager
        init(nav: NavManager) { self.nav = nav }
        func mapView(_ m: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
            if let p = o as? MKPolyline {
                let r = MKPolylineRenderer(polyline: p)
                r.strokeColor = .systemBlue
                r.lineWidth = 5
                return r
            }
            return MKOverlayRenderer(overlay: o)
        }
    }
}

class AIAssistant: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var lastHeard = ""
    @Published var lastAnswer = ""
    var onTool: ((String, [String: Any]) -> Void)?
    var getVehicle: (() -> VehicleData)?
    var getHistory: (() -> String)?
    var getEmailCSV: (() -> String)?
    var getEmailSummary: (() -> String)?
    var getAnalysis: ((Int) -> String)?
    var getLocation: (() -> (Double, Double))?
    var getTripSummary: (() -> String)?
    var getValet: (() -> String)?
    var getDTC: (() -> String)?
    private let synth = AVSpeechSynthesizer()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "tr-TR"))
    private var audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isFinishing = false
    private var silenceTimer: Timer?
    private var continuousMode = false
    private var userStoppedMic = false
    private var lastSpoken = ""
    private var isSpeaking = false
    private var lastHandled = ""
    private var lastHandledTime = Date.distantPast
    private let ownPhrases = ["bakiyorum", "bakiyor", "mikrofon kapatildi", "baska bir sey ister misin", "bir daha deneyelim", "deneyelim", "gemini su an", "gemini cevap vermedi", "gemini hatasi", "hadi gidelim mi", "rota aciliyor", "genel sekmesine", "genel sekmeye", "genel sekmesine geciyorum", "genel sekme", "harita aciliyor", "motor sekmesine", "motor sekmeye", "asistan sekmesine", "asistan sekmeye", "ayarlar sekmesine", "ayarlar sekmeye", "kamera acildi", "kamera kapatildi", "muzik durduruldu", "surus kaydedildi", "surusun mailine", "aciliyor", "geciyorum", "donuyorum", "kompresor", "valet", "ariza kodu"]
    override init() {
        super.init()
        synth.delegate = self
    }
    private func normalize(_ s: String) -> String {
        return s.lowercased().folding(options: .diacriticInsensitive, locale: .init(identifier: "tr-TR")).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "!", with: "").replacingOccurrences(of: "?", with: "")
    }
    private func isOwnSpeech(_ text: String) -> Bool {
        let low = normalize(text)
        let spoken = normalize(lastSpoken)
        if low.isEmpty || spoken.isEmpty { return false }
        if low == spoken { return true }
        if spoken.contains(low) || low.contains(spoken) { return true }
        let lowWords = Set(low.split(separator: " ").map(String.init))
        let spokenWords = Set(spoken.split(separator: " ").map(String.init))
        if !lowWords.isEmpty && !spokenWords.isEmpty {
            let ortak = lowWords.intersection(spokenWords).count
            if Double(ortak) / Double(max(lowWords.count, 1)) > 0.6 { return true }
        }
        for p in ownPhrases { if low.contains(normalize(p)) { return true } }
        return false
    }
    private func voltageText(_ v: VehicleData) -> String {
        if v.voltage <= 0 { return "Voltaj henuz okunmadi" }
        return "Voltaj \(v.voltage)"
    }
    private func vehicleSummaryText() -> String {
        guard let fn = getVehicle else { return "" }
        let v = fn()
        let fresh = v.connected && Date().timeIntervalSince(v.updatedAt) < 30
        if !fresh { return "" }
        return "Sinan, su anki verilerin: Devir \(v.rpm), Hiz \(v.speed), Hararet \(v.coolant) derece, \(voltageText(v)), Gaz \(Int(v.throttle)) yuzde, Yakit %\(Int(v.fuelLevel)), Menzil \(v.rangeKm) km, Vites \(v.gear), Klima \(v.klima), Kompresor \(v.kompresor), Fren \(v.fren)."
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        isSpeaking = false
        if continuousMode && !userStoppedMic {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.listen() }
        }
    }
    func speak(_ text: String) {
        lastSpoken = text.lowercased()
        isSpeaking = true
        stopListeningInternal()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetooth, .mixWithOthers])
        try? session.setActive(true)
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let warmText = text.replacingOccurrences(of: ". ", with: "., ").replacingOccurrences(of: "! ", with: "!, ").replacingOccurrences(of: "? ", with: "?, ")
        let u = AVSpeechUtterance(string: warmText)
        if let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language == "tr-TR" && $0.quality == .enhanced }) {
            u.voice = voice
        } else {
            u.voice = AVSpeechSynthesisVoice(language: "tr-TR")
        }
        u.rate = 0.45
        u.pitchMultiplier = 1.02
        u.volume = 1.0
        u.preUtteranceDelay = 0.2
        u.postUtteranceDelay = 0.25
        synth.speak(u)
        DispatchQueue.main.async { self.lastAnswer = text }
    }
    private func stopListeningInternal() {
        isFinishing = true
        silenceTimer?.invalidate()
        isListening = false
        recognitionTask?.cancel()
        recognitionTask = nil
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
    }
    func stopListening(speakText: Bool = true) {
        userStoppedMic = true
        continuousMode = false
        isSpeaking = false
        stopListeningInternal()
        if speakText {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.userStoppedMic = true
                self.continuousMode = false
                self.speak("Mikrofon kapatıldı Sinan.")
                self.userStoppedMic = true
                self.continuousMode = false
            }
        }
    }
    func toggleMic() {
        if isListening || continuousMode { stopListening() } else {
            userStoppedMic = false
            continuousMode = true
            isSpeaking = false
            listen()
        }
    }
    func listen() {
        guard !isListening else { return }
        if userStoppedMic && !continuousMode { return }
        if isSpeaking { return }
        isListening = true
        isFinishing = false
        recognitionTask?.cancel()
        recognitionTask = nil
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        request = nil
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetooth, .mixWithOthers])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        audioEngine = AVAudioEngine()
        request = SFSpeechAudioBufferRecognitionRequest()
        guard let req = request else { isListening = false; return }
        req.shouldReportPartialResults = true
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in req.append(buf) }
        do { try audioEngine.start() } catch { isListening = false; return }
        var lastText = ""
        func finish(with text: String) {
            guard !self.isFinishing else { return }
            self.isFinishing = true
            DispatchQueue.main.async {
                self.silenceTimer?.invalidate()
                self.isListening = false
                self.recognitionTask?.cancel()
                self.recognitionTask = nil
                self.audioEngine.stop()
                input.removeTap(onBus: 0)
                self.request?.endAudio()
                self.request = nil
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    if self.continuousMode && !self.userStoppedMic {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.listen() }
                    }
                    return
                }
                if self.isOwnSpeech(trimmed) {
                    if self.continuousMode && !self.userStoppedMic {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.listen() }
                    }
                    return
                }
                if trimmed.lowercased() == self.lastHandled.lowercased() && Date().timeIntervalSince(self.lastHandledTime) < 5 {
                    if self.continuousMode && !self.userStoppedMic {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.listen() }
                    }
                    return
                }
                self.lastHandled = trimmed
                self.lastHandledTime = Date()
                self.lastHeard = trimmed
                self.handleCommand(trimmed)
            }
        }
        recognitionTask = recognizer?.recognitionTask(with: req) { res, error in
            if self.isSpeaking { return }
            if let t = res?.bestTranscription.formattedString, !t.isEmpty {
                lastText = t
                let low = t.lowercased()
                if self.isOwnSpeech(low) { return }
                if low.contains("mikrofonu kapat") || low.contains("mikrofon kapat") || low.contains("dinlemeyi durdur") || low.contains("dinlemeyi kapat") || low.contains("sus") {
                    self.stopListening(speakText: true)
                    return
                }
                DispatchQueue.main.async {
                    self.silenceTimer?.invalidate()
                    self.silenceTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { _ in finish(with: lastText) }
                }
            }
            if res?.isFinal == true { finish(with: lastText) }
            if error != nil { finish(with: lastText) }
        }
    }
    private func cleanRouteDestination(_ original: String) -> String {
        var dest = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = dest.lowercased()
        let suffixes = [" için rota oluşturur musun", " için rota oluştur", " rota oluşturur musun", " rota oluştur", " için rota açar mısın", " rota açar mısın", " için rota aç", " rota aç", " için rota koyar mısın", " rota koyar mısın", " rota koy", " için yol tarifi", " yol tarifi", " için navigasyon", " navigasyon", " ya nasıl giderim", " nasıl giderim", " ya giderim", " giderim", " için rota", " rota", " lütfen", " lutfen"]
        for suf in suffixes {
            if low.hasSuffix(suf) {
                dest = String(dest.dropLast(suf.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        let lowers = dest.lowercased()
        if lowers.hasPrefix("tamam ") { dest = String(dest.dropFirst(6)) }
        if lowers.hasPrefix("bana ") { dest = String(dest.dropFirst(5)) }
        if lowers.hasPrefix("lütfen ") { dest = String(dest.dropFirst(7)) }
        if dest.isEmpty { dest = "Maltepe" }
        return dest
    }
    func handleCommand(_ text: String) {
        let sentences = text.components(separatedBy: ".").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let toHandle = sentences.count > 1 ? sentences : [text]
        for s in toHandle {
            handleSingleCommand(s)
            if s != toHandle.last { Thread.sleep(forTimeInterval: 0.3) }
        }
    }
    private func hasMusicWord(_ t: String) -> Bool {
        let words = t.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.contains("çal") || words.contains("cal") || words.contains("müzik") || words.contains("muzik") || words.contains("şarkı") || words.contains("sarki")
    }
    func handleSingleCommand(_ text: String) {
        let t = text.lowercased()
        if isOwnSpeech(t) {
            if continuousMode && !userStoppedMic {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.listen() }
            }
            return
        }
        if t.contains("mikrofonu kapat") || t.contains("mikrofon kapat") || t.contains("dinlemeyi") {
            speak("Mikrofon kapatıldı Sinan.")
            userStoppedMic = true
            continuousMode = false
            return
        }
        if t.contains("beni merkeze al") || t.contains("takip et") || t.contains("merkeze al") {
            onTool?("mapControl", ["action": "merkez"])
            speak("Merkeze aldim, takip basladi Sinan.")
            return
        }
        if (t.contains("genel gorunum") || t.contains("genel görünüm") || t.contains("tum rotayi goster") || t.contains("tüm rotayı göster") || t.contains("yukaridan bak") || t.contains("uzaklastir") || t.contains("uzaklaştır")) && (t.contains("rota") || t.contains("harita") || t.contains("gorunum") || t.contains("görünüm") || t.contains("bak") || t.contains("goster") || t.contains("göster")) {
            onTool?("mapControl", ["action": "genel"])
            speak("Genel gorunum, tum rota gosteriliyor.")
            return
        }
        if t.contains("bir kademe yakinlastir") || t.contains("bir kademe yakınlaştır") {
            onTool?("mapControl", ["action": "yakin"])
            speak("Bir kademe yakinlastirdim.")
            return
        }
        if t.contains("bir kademe uzaklastir") || t.contains("bir kademe uzaklaştır") {
            onTool?("mapControl", ["action": "uzak"])
            speak("Bir kademe uzaklastirdim.")
            return
        }
        if t.contains("valet") && (t.contains("ac") || t.contains("aç")) {
            onTool?("valetOn", [:])
            speak("Valet modu acildi Sinan. Devir 3000, hiz 90 gecerse uyaririm.")
            return
        }
        if t.contains("valet") && (t.contains("kapat") || t.contains("kapa")) {
            onTool?("valetOff", [:])
            speak("Valet modu kapatildi.")
            return
        }
        if t.contains("valet") {
            speak(getValet?() ?? "Valet kapali.")
            return
        }
        if t.contains("ariza") || t.contains("arıza") || t.contains("hata kodu") || t.contains("dtc") {
            if t.contains("sil") || t.contains("temizle") {
                onTool?("clearDTC", [:])
                speak("Ariza kodlari siliniyor.")
                return
            }
            onTool?("readDTC", [:])
            speak("Ariza kodlarina bakiyorum.")
            return
        }
        if t.contains("kompresor") || t.contains("kompresör") {
            if let fn = getVehicle {
                let v = fn()
                if v.connected && Date().timeIntervalSince(v.updatedAt) < 30 {
                    speak("Sinan, kompresor \(v.kompresor).")
                    return
                }
            }
            speak("Sinan, su an arac verisini goremiyorum.")
            return
        }
        if (t.contains("sefer") || t.contains("surus") || t.contains("sürüş")) && (t.contains("ozet") || t.contains("özet") || t.contains("son")) {
            speak(getTripSummary?() ?? "Henuz sefer yok.")
            return
        }
        if (t.contains("harita") || t.contains("motor") || t.contains("genel") || t.contains("ayar") || t.contains("asistan")) && t.contains("kapat") {
            onTool?("showTab", ["index": 0])
            speak("Genel sekmeye dönüyorum.")
            return
        }
        if (t.contains("yeter") || t.contains("yeter mi") || t.contains("gidecegim") || t.contains("gideceğim")) && (t.contains("yakit") || t.contains("yakıt")) {
            askGemini(text)
            return
        }
        if t.contains("rota") || t.contains("yol tarifi") || t.contains("navigasyon") || t.contains("nasıl giderim") || t.contains("giderim") {
            let dest = cleanRouteDestination(text)
            onTool?("showTab", ["index": 1])
            onTool?("openRoute", ["query": dest])
            speak("rota aciliyor Sinan.")
            return
        }
        if t.contains("benzin") || t.contains("benzinci") || t.contains("yakıt al") {
            onTool?("showTab", ["index": 1])
            onTool?("openRoute", ["query": "en yakın benzinci"])
            speak("En yakın benzinci rota açılıyor.")
            return
        }
        if t.contains("klima") && (t.contains("acik") || t.contains("açık") || t.contains("kapali") || t.contains("kapalı") || t.contains("mi") || t.contains("mı")) {
            if let fn = getVehicle {
                let v = fn()
                if v.connected && Date().timeIntervalSince(v.updatedAt) < 30 {
                    speak("Sinan, klima \(v.klima).")
                    return
                }
            }
            speak("Sinan, şu an araç verisini göremiyorum.")
            return
        }
        if t.contains("fren") && (t.contains("basili") || t.contains("basılı") || t.contains("mi") || t.contains("mı") || t.contains("birakili") || t.contains("bırakılı")) {
            if let fn = getVehicle {
                let v = fn()
                if v.connected && Date().timeIntervalSince(v.updatedAt) < 30 {
                    speak("Sinan, fren \(v.fren).")
                    return
                }
            }
            speak("Sinan, şu an araç verisini göremiyorum.")
            return
        }
        if (t.contains("veriler") || t.contains("verimi") || t.contains("verileri")) && (t.contains("oku") || t.contains("söyle") || t.contains("soyle") || t.contains("nedir") || t.contains("ne") || t.contains("anlat") || t.contains("bak")) {
            let s = vehicleSummaryText()
            if s.isEmpty {
                speak("Sinan, şu an araç verisini göremiyorum. ELM327 bağlantısı yok ya da veri gelmiyor.")
            } else {
                speak(s)
            }
            return
        }
        if (t.contains("devir") || t.contains("hararet") || t.contains("hız") || t.contains("hiz") || t.contains("voltaj") || t.contains("akü") || t.contains("aku") || t.contains("yakit") || t.contains("yakıt") || t.contains("menzil")) && (t.contains("kaç") || t.contains("kac") || t.contains("nedir") || t.contains("ne")) {
            let s = vehicleSummaryText()
            if s.isEmpty {
                speak("Sinan, şu an araç verisini göremiyorum.")
            } else {
                speak(s)
            }
            return
        }
        if t.contains("analiz") || t.contains("gecmis") || t.contains("geçmiş") || t.contains("egilim") || t.contains("eğilim") {
            var gun = 10
            if let m = t.range(of: "\\d+\\s*gün", options: .regularExpression) {
                let num = t[m].components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                if let g = Int(num) { gun = g }
            }
            speak(getAnalysis?(gun) ?? "Son 10 gunde kayitli sefer yok.")
            return
        }
        if (t.contains("mail") || t.contains("e-mail") || t.contains("e posta")) && (t.contains("ozet") || t.contains("özet") || t.contains("analiz") || t.contains("sefer")) {
            onTool?("sendMailDirect", ["withAnalysis": true])
            speak("Sürüş özetine bakıyorum, analizli özeti mailine gönderiyorum Sinan.")
            return
        }
        if t.contains("genel") && (t.contains("sekme") || t.contains("geç") || t.contains("aç")) {
            onTool?("showTab", ["index": 0])
            speak("Genel sekmesine geçiyorum.")
            return
        }
        if t.contains("harita") && (t.contains("sekme") || t.contains("geç") || t.contains("aç") || t.contains("göster")) {
            onTool?("showTab", ["index": 1])
            speak("Harita açılıyor.")
            return
        }
        if t.contains("motor") && (t.contains("sekme") || t.contains("geç") || t.contains("aç") || t.contains("göster")) {
            onTool?("showTab", ["index": 2])
            speak("Motor sekmesine geçiyorum.")
            return
        }
        if t.contains("asistan") && (t.contains("sekme") || t.contains("geç") || t.contains("aç") || t.contains("göster")) {
            onTool?("showTab", ["index": 3])
            speak("Asistan sekmesine geçiyorum.")
            return
        }
        if t.contains("ayar") && (t.contains("sekme") || t.contains("geç") || t.contains("aç") || t.contains("göster")) {
            onTool?("showTab", ["index": 4])
            speak("Ayarlar sekmesine geçiyorum.")
            return
        }
        if t.contains("harita") {
            onTool?("showTab", ["index": 1])
            speak("Harita açılıyor.")
            return
        }
        if t.contains("kamera") && t.contains("aç") {
            onTool?("openCamera", [:])
            speak("Kamera açıldı.")
            return
        }
        if t.contains("kamera") && t.contains("kapat") {
            onTool?("closeCamera", [:])
            speak("Kamera kapatıldı.")
            return
        }
        if t.contains("kamera") {
            onTool?("openCamera", [:])
            speak("Kamera açıldı.")
            return
        }
        if t.contains("müziği durdur") || t.contains("müziği kapat") || t.contains("muzigi kapat") || t.contains("muzigi durdur") {
            onTool?("stopMusic", [:])
            speak("Müzik durduruldu.")
            return
        }
        if t.contains("çalış") || t.contains("calis") {
            askGemini(text)
            return
        }
        if hasMusicWord(t) {
            var q = t.replacingOccurrences(of: "müzik", with: "").replacingOccurrences(of: "şarkı", with: "").replacingOccurrences(of: "aç", with: "").trimmingCharacters(in: .whitespaces)
            q = q.components(separatedBy: " ").filter { $0 != "çal" && $0 != "cal" }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if q.isEmpty { q = "müzik" }
            onTool?("playMusic", ["query": q])
            speak("\(q) caliniyor.")
            return
        }
        if t.contains("sürüş") && t.contains("kaydet") {
            onTool?("saveDrive", [:])
            speak("Sürüş kaydedildi.")
            return
        }
        if t.contains("e-mail") || t.contains("email") || t.contains("mail") || t.contains("e posta") {
            onTool?("sendMailDirect", [:])
            speak("Sürüşün mailine gönderiliyor Sinan.")
            return
        }
        askGemini(text)
    }
    func askGemini(_ text: String) {
        let v = getVehicle?()
        let fresh = (v?.connected ?? false) && Date().timeIntervalSince(v?.updatedAt ?? Date.distantPast) < 30
        let tLow = text.lowercased()
        let asksCar = tLow.contains("analiz") || tLow.contains("veriler") || tLow.contains("şu an") || tLow.contains("su an") || tLow.contains("motorum") || tLow.contains("aracım") || tLow.contains("aracim") || tLow.contains("hararetim") || tLow.contains("devirim") || tLow.contains("çalış") || tLow.contains("görebiliyor") || tLow.contains("gorebiliyor") || tLow.contains("yeter") || tLow.contains("yakit") || tLow.contains("yakıt") || tLow.contains("menzil")
        if !fresh && asksCar {
            speak("Sinan, şu an araç verisini göremiyorum. ELM327 bağlantısı yok ya da veri gelmiyor, o yüzden analiz yapamam. Arabada bağlantı kurulunca tekrar sor.")
            return
        }
        let vehicleText: String
        if fresh {
            let vv = v!
            let voltStr = vv.voltage <= 0 ? "voltaj henuz okunmadi" : "voltaj \(vv.voltage)"
            vehicleText = "Arac verisi: devir \(vv.rpm), hiz \(vv.speed), hararet \(vv.coolant), \(voltStr), gaz \(Int(vv.throttle)), yuk \(Int(vv.load)), vites \(vv.gear), klima \(vv.klima), kompresor \(vv.kompresor), fren \(vv.fren), yakit %\(Int(vv.fuelLevel)), yakit litre \(vv.fuelLiters), menzil \(vv.rangeKm) km, depo 55 litre, ortalama tuketim 9 litre / 100 km, ariza lambasi \(vv.mil ? "yaniyor" : "yanmiyor"), kodlar \(vv.dtcs.joined(separator: ","))"
        } else {
            vehicleText = "Arac verisi yok"
        }
        var locText = "Konum bilinmiyor"
        if let gl = getLocation {
            let c = gl()
            locText = "Su anki konum enlem \(c.0), boylam \(c.1)"
        }
        let isAnalysis = tLow.contains("analiz") || tLow.contains("sürüş") || tLow.contains("gecmis") || tLow.contains("geçmiş")
        let fullPrompt = text + " " + vehicleText + " " + locText + " Hedef mesafeyi konumdan tahmin et, yakit litresi ve menzilden yeter mi hesapla, net cevap ver. " + (isAnalysis ? " GECMIS SURUSLER" : "")
        let cleanKey = GEMINI_API_KEY.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanKey.isEmpty {
            speak("Sinan, API anahtari bos, GitHub Secrets kontrol edilmeli.")
            return
        }
        let models = ["gemini-3.5-flash-lite", "gemini-2.5-flash-lite", "gemini-3-flash-preview", "gemini-3.1-flash-lite"]
        tryNextModel(models, index: 0, fullPrompt: fullPrompt)
    }
    func tryNextModel(_ models: [String], index: Int, fullPrompt: String) {
        if index >= models.count {
            DispatchQueue.main.async { self.speak("Gemini hatası, hicbir model acilmadi.") }
            return
        }
        askGeminiWithModel(models[index], fullPrompt: fullPrompt) { result in
            if result == "OK" { return }
            self.tryNextModel(models, index: index + 1, fullPrompt: fullPrompt)
        }
    }
    private func askGeminiWithModel(_ model: String, fullPrompt: String, completion: @escaping (String) -> Void) {
        let cleanKey = GEMINI_API_KEY.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(cleanKey)") else {
            completion("HATA URL")
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let sysText = "Sen kullanicinin kisisel asistanisin. Kullaniciya Sinan diye hitap et. Turkce, dogal, samimi ve net cevap ver. Verilen arac verisini kullan, uydurma. Voltaj henuz okunmadi ise 0 deme. Yakit menzil hesabinda depo 55 litre, tuketim 9 litre / 100 km kullan."
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": sysText]]],
            "contents": [["parts": [["text": fullPrompt]]]],
            "generationConfig": ["maxOutputTokens": 300]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { data, response, error in
            if error != nil { completion("HATA"); return }
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { completion("HATA"); return }
            guard let data = data else { completion("HATA BOS"); return }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { completion("HATA BOS"); return }
            guard let cands = json["candidates"] as? [[String: Any]] else { completion("HATA BOS"); return }
            guard let content = cands.first?["content"] as? [String: Any] else { completion("HATA BOS"); return }
            guard let parts = content["parts"] as? [[String: Any]] else { completion("HATA BOS"); return }
            let answer = parts.compactMap { $0["text"] as? String }.joined()
            if answer.isEmpty { completion("HATA BOS"); return }
            DispatchQueue.main.async { self.speak(answer) }
            completion("OK")
        }.resume()
    }
}

struct CameraView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        return p
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
}

struct MusicWebView: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIViewController {
        let vc = UIViewController()
        let web = WKWebView(frame: .zero)
        web.load(URLRequest(url: url))
        web.translatesAutoresizingMaskIntoConstraints = false
        vc.view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: vc.view.topAnchor),
            web.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor)
        ])
        return vc
    }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

struct ContentView: View {
    @StateObject var ble = BLEManager()
    @StateObject var assistant = AIAssistant()
    @StateObject var location = LocationManager()
    @StateObject var logger = DriveLogger()
    @StateObject var trips = TripManager()
    @StateObject var drivers = DriverManager()
    @StateObject var valet = ValetManager()
    @StateObject var nav = NavManager()
    @State private var selectedTab = 0
    @State private var showCamera = false
    @State private var showDevices = false
    @State private var showFrenAnaliz = false
    @State private var showMusic = false
    @State private var musicURL: URL = URL(string: "https://www.youtube.com")!
    @State private var musicTitle = ""
    @State private var newDriverName = ""
    @AppStorage("userGmail") var userGmail = ""
    @AppStorage("gmailAppPass") var gmailAppPass = ""
    @State private var mailStatus = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("ODESPORT").bold().foregroundColor(.white)
                Spacer()
                Text("Sinan Dündar").font(.caption).foregroundColor(.white)
                Text(ble.status).font(.caption2).foregroundColor(ble.vehicle.connected ? .green : .red)
            }.padding().background(Color(red: 0.05, green: 0.1, blue: 0.2))
            HStack {
                TopStat(title: "HIZ", value: "\(ble.vehicle.speed)")
                TopStat(title: "DEVİR", value: "\(ble.vehicle.rpm)")
                TopStat(title: "VİTES", value: ble.vehicle.gear)
                TopStat(title: "YAKIT", value: "%\(Int(ble.vehicle.fuelLevel))")
                TopStat(title: "SOĞUTMA", value: "\(ble.vehicle.coolant)°")
            }.padding(8).background(Color(red: 0.08, green: 0.13, blue: 0.25))
            if trips.aktifVar {
                HStack {
                    Text("SEFER: \(String(format: "%.1f", trips.aktifMesafe)) km - Fren \(trips.aktifFren) - Hizlanma \(trips.aktifHizlanma)").font(.caption).foregroundColor(.yellow)
                    Spacer()
                    Text(drivers.activeName()).font(.caption).foregroundColor(.white)
                }.padding(6).background(Color.black)
            }
            if valet.enabled {
                HStack {
                    Text("VALET ACIK - Devir \(valet.maxRpm) / Hiz \(valet.maxSpeed)").font(.caption).foregroundColor(.orange)
                    Spacer()
                    Text("Olay: \(valet.events.count)").font(.caption).foregroundColor(.orange)
                }.padding(6).background(Color(red: 0.3, green: 0.1, blue: 0.1))
            }
            if ble.vehicle.mil {
                HStack {
                    Text("ARIZA LAMBASI YANIYOR: \(ble.vehicle.dtcs.joined(separator: ", "))").font(.caption).foregroundColor(.red)
                }.padding(6).background(Color.black)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("HAM VERI: \(ble.lastRaw)").font(.caption2).foregroundColor(.yellow).lineLimit(2)
                Text("Paket sayisi: \(ble.packetCount) Protokol: \(ble.protocolName)").font(.caption2).foregroundColor(.gray)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading).background(Color.black)
            TabView(selection: $selectedTab) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        Card(title: "MOTOR DEVRİ", value: "\(ble.vehicle.rpm)", unit: "rpm")
                        Card(title: "HIZ", value: "\(ble.vehicle.speed)", unit: "km/h")
                        Card(title: "MOTOR SICAKLIĞI", value: "\(ble.vehicle.coolant)", unit: "°C")
                        Card(title: "YAKIT SEVİYESİ", value: String(format: "%.1f", ble.vehicle.fuelLevel), unit: "%")
                        Card(title: "BATARYA", value: ble.vehicle.voltage <= 0 ? "okunmadı" : String(format: "%.1f", ble.vehicle.voltage), unit: "V")
                        Card(title: "GAZ PEDALI", value: String(format: "%.1f", ble.vehicle.throttle), unit: "%")
                        Card(title: "MOTOR YÜKÜ", value: String(format: "%.1f", ble.vehicle.load), unit: "%")
                        Card(title: "EMME SICAKLIĞI", value: "\(ble.vehicle.intakeTemp)", unit: "°C")
                        Card(title: "MAF", value: String(format: "%.1f", ble.vehicle.maf), unit: "g/s")
                        Card(title: "ATEŞLEME AVANSI", value: String(format: "%.1f", ble.vehicle.advance), unit: "°")
                        Card(title: "FREN", value: ble.vehicle.fren, unit: "", isAlert: ble.vehicle.fren == "BASILI")
                        Card(title: "VİTES", value: ble.vehicle.gear, unit: "")
                        Card(title: "KLİMA", value: ble.vehicle.klima, unit: "")
                        Card(title: "KOMPRESÖR", value: ble.vehicle.kompresor, unit: "", isAlert: ble.vehicle.kompresor == "ON")
                        Card(title: "DIŞ HAVA", value: "\(ble.vehicle.disSicaklik)", unit: "°C")
                        Card(title: "KISA TRIM", value: String(format: "%.1f", ble.vehicle.stft), unit: "%")
                        Card(title: "UZUN TRIM", value: String(format: "%.1f", ble.vehicle.ltft), unit: "%")
                        Card(title: "MENZİL", value: "\(ble.vehicle.rangeKm)", unit: "km")
                        Card(title: "YAKIT LİTRE", value: String(format: "%.1f", ble.vehicle.fuelLiters), unit: "L")
                    }.padding()
                    Button("ELM327'yi Ara - JFIND JF327") { ble.startScan(); showDevices = true }.buttonStyle(.borderedProminent)
                    Button("DEVİR TESTİ - 010C Sor") { ble.testRPM() }.buttonStyle(.bordered)
                    if showDevices {
                        ForEach(ble.foundDevices, id: \.identifier) { dev in
                            Button(dev.name ?? "İsimsiz") { ble.connect(to: dev); showDevices = false }.buttonStyle(.bordered)
                        }
                    }
                    Button("Sürüşü Kaydet") { logger.saveDrive(ble.vehicle); assistant.speak("Sürüş kaydedildi Sinan.") }.buttonStyle(.bordered)
                    Text("Kayıtlı Sürüş: \(logger.drives.count) - Sefer: \(trips.trips.count)").font(.caption).foregroundColor(.white)
                    Button("Son 10 Gün Analizi") { assistant.speak(logger.localAnalysis(days: 10)) }.buttonStyle(.bordered)
                    VStack(alignment: .leading) {
                        Text("SÜRÜCÜ").font(.caption).bold()
                        Picker("Surucu", selection: $drivers.activeId) {
                            ForEach(drivers.drivers) { d in Text(d.name).tag(d.id as UUID?) }
                        }.pickerStyle(.segmented)
                        HStack {
                            TextField("Yeni surucu", text: $newDriverName).textFieldStyle(.roundedBorder)
                            Button("Ekle") {
                                if !newDriverName.isEmpty {
                                    drivers.add(name: newDriverName)
                                    newDriverName = ""
                                }
                            }
                        }
                    }.padding().background(Color(red: 0.1, green: 0.16, blue: 0.3)).cornerRadius(12).padding(.horizontal)
                    if let son = trips.trips.last {
                        Text("Son Sefer: \(son.baslangic) - \(son.mesafe_km) km - \(son.sure_s / 60) dk - Fren \(son.ani_fren) - Hizlanma \(son.ani_hizlanma) - \(son.surucu)").font(.caption).foregroundColor(.white).padding()
                    }
                }.tabItem { Label("Genel", systemImage: "gauge.with.dots.needle") }.tag(0)
                VStack(spacing: 8) {
                    HStack {
                        TextField("Nereye? ornegin Kadikoy", text: $nav.destination).textFieldStyle(.roundedBorder)
                        Button("Rota") {
                            let from = location.lastCoord ?? location.region.center
                            nav.searchAndRoute(from: from, query: nav.destination) { r in
                                if r == nil { assistant.speak("Rota bulunamadi Sinan.") } else { assistant.speak("Rota acildi Sinan.") }
                            }
                        }.buttonStyle(.borderedProminent)
                    }.padding(.horizontal)
                    HStack {
                        Button("Merkeze Al") { assistant.handleSingleCommand("beni merkeze al") }
                        Button("Genel Gorunum") { assistant.handleSingleCommand("genel gorunum rota") }
                        Button("+ Yakin") { nav.mapControl("yakin", map: nil, userCoord: nil); assistant.speak("Bir kademe yakinlastirdim.") }
                        Button("- Uzak") { nav.mapControl("uzak", map: nil, userCoord: nil); assistant.speak("Bir kademe uzaklastirdim.") }
                    }.font(.caption)
                    NavMapView(location: location, nav: nav)
                    if let rt = nav.route {
                        Text("Rota: \(Int(rt.distance / 1000)) km - \(Int(rt.expectedTravelTime / 60)) dk - Menzil \(ble.vehicle.rangeKm) km").font(.caption)
                    }
                }.tabItem { Label("Harita", systemImage: "map") }.tag(1)
                VStack(spacing: 12) {
                    Text("Fren Analizi").font(.title2).bold()
                    Text("Fren: \(ble.vehicle.fren) (raw: \(ble.vehicle.frenRaw))")
                    Text("Klima: \(ble.vehicle.klima) (ham: \(ble.vehicle.klimaRaw))")
                    Text("Vites: \(ble.vehicle.gear) (ham: \(ble.vehicle.gearRaw))")
                    Text("Kompresor: \(ble.vehicle.kompresor) (ham: \(ble.vehicle.kompresorRaw))")
                    Text("Fren Ham: \(ble.vehicle.frenRaw) Klima Ham: \(ble.vehicle.klimaRaw) Vites Ham: \(ble.vehicle.gearRaw)").font(.caption).foregroundColor(.yellow)
                    Button("Fren Analizi Yap") { showFrenAnaliz = true }
                    Divider()
                    Text("ARIZA KODLARI").font(.caption).bold()
                    Text(ble.vehicle.mil ? "MIL YANIYOR" : "MIL SONUK").foregroundColor(ble.vehicle.mil ? .red : .green)
                    Text(ble.dtcStatus).font(.caption)
                    HStack {
                        Button("Kodlari Oku (03)") { ble.readDTCs() }.buttonStyle(.bordered)
                        Button("Kodlari Sil (04)") { ble.clearDTCs() }.buttonStyle(.bordered)
                    }
                    ForEach(ble.vehicle.dtcs, id: \.self) { k in Text(k).font(.caption).foregroundColor(.red) }
                    Divider()
                    Text("VALET MODU").font(.caption).bold()
                    Toggle("Valet Acik", isOn: $valet.enabled).onChange(of: valet.enabled) { _ in valet.save() }
                    Text("Limit: Devir \(valet.maxRpm) - Hiz \(valet.maxSpeed)").font(.caption)
                    ForEach(valet.events) { e in Text("\(e.date) - \(e.text)").font(.caption2).foregroundColor(.orange) }
                }.tabItem { Label("Motor", systemImage: "engine.combustion") }.tag(2)
                AssistantPanel(assistant: assistant).tabItem { Label("Asistan", systemImage: "mic") }.tag(3)
                ScrollView {
                    VStack(spacing: 16) {
                        Text("E-MAIL AYARI").font(.caption).bold()
                        TextField("Gmail adresin", text: $userGmail).textFieldStyle(.roundedBorder).autocapitalization(.none)
                        SecureField("Gmail Uygulama Şifresi (16 harf)", text: $gmailAppPass).textFieldStyle(.roundedBorder)
                        Text("Google > Güvenlik > Uygulama Şifreleri'nden al, normal şifreni yazma.").font(.caption2).foregroundColor(.gray)
                        Button("Sürüşü Kaydet + E-mail Gönder") {
                            logger.saveDrive(ble.vehicle)
                            mailStatus = "Gönderiliyor..."
                            let fullSummary = logger.summaryEmail() + "\n\nANALIZ:\n" + logger.localAnalysis(days: 10) + "\n\nSON SEFER:\n" + trips.ozet()
                            EmailSender.send(to: userGmail, appPassword: gmailAppPass, csv: logger.csvText(), summary: fullSummary) { ok, msg in
                                mailStatus = msg
                                assistant.speak(msg)
                            }
                        }.buttonStyle(.borderedProminent)
                        Text(mailStatus).font(.caption)
                        Text("Kayıtlı Sürüş: \(logger.drives.count) - Sefer: \(trips.trips.count)").font(.caption)
                        Button("Kamerayı Aç") { showCamera = true }
                        Button("Kamerayı Kapat") { showCamera = false }
                        Text("Cihaz: JFIND JF327").font(.caption)
                        Text(ble.status).font(.caption)
                    }.padding()
                }.tabItem { Label("Ayarlar", systemImage: "gear") }.tag(4)
            }
            VStack {
                Text("ODESPORT ASISTAN").font(.caption).foregroundColor(.white)
                Text(assistant.lastAnswer).font(.caption).foregroundColor(.white)
                Text("Duydum: \(assistant.lastHeard)").font(.caption2).foregroundColor(.gray)
                Button(action: { assistant.toggleMic() }) {
                    Image(systemName: assistant.isListening ? "mic.fill" : "mic").font(.title).foregroundColor(.white).padding(16).background(assistant.isListening ? Color.red : Color.blue).clipShape(Circle())
                }
            }.padding().background(Color(red: 0.05, green: 0.1, blue: 0.2))
        }
        .sheet(isPresented: $showCamera) { CameraView() }
        .sheet(isPresented: $showMusic) {
            VStack {
                HStack {
                    Text(musicTitle).bold()
                    Spacer()
                    Button("Kapat") { showMusic = false; assistant.speak("Müzik durduruldu.") }
                }.padding()
                MusicWebView(url: musicURL)
            }
        }
        .onAppear {
            assistant.onTool = { tool, params in
                if tool == "playMusic" {
                    let q = (params["query"] as? String ?? "müzik").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    musicTitle = params["query"] as? String ?? "Müzik"
                    musicURL = URL(string: "https://www.youtube.com/results?search_query=\(q)") ?? URL(string: "https://www.youtube.com")!
                    showMusic = true
                }
                if tool == "stopMusic" { showMusic = false }
                if tool == "openRoute" {
                    let q = params["query"] as? String ?? ""
                    let from = location.lastCoord ?? location.region.center
                    nav.destination = q
                    nav.searchAndRoute(from: from, query: q) { _ in }
                    selectedTab = 1
                }
                if tool == "mapControl" {
                    let a = params["action"] as? String ?? "merkez"
                    selectedTab = 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        nav.mapControl(a, map: nil, userCoord: location.lastCoord ?? location.region.center)
                    }
                }
                if tool == "openCamera" { showCamera = true }
                if tool == "closeCamera" { showCamera = false }
                if tool == "showTab" {
                    if let idx = params["index"] as? Int { selectedTab = idx }
                }
                if tool == "showMap" { selectedTab = 1 }
                if tool == "saveDrive" { logger.saveDrive(ble.vehicle) }
                if tool == "sendMailDirect" {
                    logger.saveDrive(ble.vehicle)
                    let withAnalysis = (params["withAnalysis"] as? Bool) ?? false
                    let fullSummary = logger.summaryEmail() + (withAnalysis ? "\n\nANALIZ:\n" + logger.localAnalysis(days: 10) + "\n\nSON SEFER:\n" + trips.ozet() : "")
                    EmailSender.send(to: userGmail, appPassword: gmailAppPass, csv: logger.csvText(), summary: fullSummary) { ok, msg in
                        mailStatus = msg
                        assistant.speak(msg)
                    }
                }
                if tool == "frenAnalizi" { showFrenAnaliz = true }
                if tool == "valetOn" { valet.enabled = true; valet.save() }
                if tool == "valetOff" { valet.enabled = false; valet.save() }
                if tool == "readDTC" { ble.readDTCs() }
                if tool == "clearDTC" { ble.clearDTCs() }
            }
            assistant.getVehicle = { ble.vehicle }
            assistant.getHistory = { logger.summaryForAI() }
            assistant.getEmailCSV = { logger.csvText() }
            assistant.getEmailSummary = { logger.summaryEmail() }
            assistant.getAnalysis = { days in logger.localAnalysis(days: days) }
            assistant.getLocation = { (location.lastCoord?.latitude ?? location.region.center.latitude, location.lastCoord?.longitude ?? location.region.center.longitude) }
            assistant.getTripSummary = { trips.ozet() }
            assistant.getValet = { valet.enabled ? "Valet acik, limit devir \(valet.maxRpm), hiz \(valet.maxSpeed), olay \(valet.events.count)" : "Valet kapali." }
            assistant.getDTC = { ble.dtcStatus }
            ble.onVehicleUpdate = { v in
                trips.activeDriverName = drivers.activeName()
                trips.isle(v)
                if let m = valet.kontrol(v) { assistant.speak(m) }
            }
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
                if ble.vehicle.connected && ble.vehicle.rpm > 0 { logger.saveDrive(ble.vehicle) }
            }
        }
    }
}

struct TopStat: View {
    var title: String
    var value: String
    var body: some View {
        VStack {
            Text(title).font(.caption2).foregroundColor(.gray)
            Text(value).bold().foregroundColor(.white)
        }
    }
}

struct Card: View {
    var title: String
    var value: String
    var unit: String
    var isAlert = false
    var body: some View {
        VStack {
            Text(title).font(.caption2).foregroundColor(.gray)
            Text(value).font(.title2).bold().foregroundColor(isAlert ? .red : .white)
            Text(unit).font(.caption).foregroundColor(.gray)
        }.frame(maxWidth: .infinity).padding().background(Color(red: 0.1, green: 0.16, blue: 0.3)).cornerRadius(12)
    }
}

struct AssistantPanel: View {
    @ObservedObject var assistant: AIAssistant
    var body: some View {
        VStack {
            Text("Asistan").font(.title2).bold()
            Text(assistant.lastHeard).padding()
            Text(assistant.lastAnswer).padding()
            Button("Konus") { assistant.toggleMic() }.buttonStyle(.borderedProminent)
        }
    }
}

@main struct ODESportApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

