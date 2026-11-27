import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins
import CryptoKit

@main
struct ADBOLTRoot: App {
    var body: some Scene {
        WindowGroup {
            MainView()
                .frame(minWidth: 1080, minHeight: 720)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
    }
}

struct Device: Identifiable, Hashable, Sendable {
    let id: String
    let model: String
    let transport: String
    let state: String
    var isOnline: Bool { state == "device" }
    var stateLabel: String {
        switch state.lowercased() {
        case "device": "Подключено"
        case "unauthorized": "Разрешите отладку на телефоне"
        case "offline": "Нет ответа"
        case "authorizing", "connecting": "Подключение…"
        case "no permissions": "Нет разрешения USB"
        default: "Состояние: \(state)"
        }
    }
    var wifiAddress: String? { transport == "Wi‑Fi" ? id : nil }
}

struct AndroidUser: Identifiable, Hashable {
    let id: String
    let name: String
}

struct FastbootDevice: Identifiable, Hashable {
    let id: String
}

struct DiscoveredADBService: Identifiable, Hashable {
    let name: String
    let kind: Kind
    let endpoint: String
    var id: String { "\(kind.rawValue)|\(endpoint)|\(name)" }

    enum Kind: String, Hashable {
        case connection = "_adb-tls-connect._tcp"
        case pairing = "_adb-tls-pairing._tcp"
        case legacy = "_adb._tcp"
    }

    var title: String { name.hasPrefix("adb-") ? "ADB-устройство · \(name)" : name }
}

struct CleanYourTVAPKInfo: Identifiable, Sendable {
    let url: URL
    let version: String
    let versionCode: String
    let minSDK: Int?
    let certificateSHA256: String
    let fileSHA256: String
    let sourceTag: String
    let sourceCommit: String
    let sourceURL: String
    let author: String
    let verifiedAt: String
    let signing: String
    var id: String { url.path }
}

struct APKFileSelection: Identifiable, Sendable {
    let url: URL
    let byteCount: Int64
    let sha256: String
    var id: String { url.path }
    var sizeDescription: String { ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file) }
}

private struct CleanYourTVBuildManifest: Decodable {
    let filename: String
    let packageID: String
    let version: String
    let versionCode: String
    let minSDK: Int
    let author: String
    let verifiedAt: String
    let sourceTag: String
    let sourceCommit: String
    let sourceURL: String
    let signing: String
    let sha256: String
    let certificateSHA256: String
}

struct CacheTarget: Identifiable, Hashable {
    let id: String
}

struct AppPresentation {
    let russianName: String
    let description: String
    let symbol: String
    let verified: Bool
}

struct BackupPartition: Identifiable, Hashable {
    let id: String
    let title: String
    let important: Bool
    static let available = [
        BackupPartition(id: "boot", title: "Загрузка Android", important: true),
        BackupPartition(id: "vendor_boot", title: "Загрузка производителя", important: true),
        BackupPartition(id: "init_boot", title: "Начальная загрузка", important: true),
        BackupPartition(id: "vbmeta", title: "Проверка загрузки", important: true),
        BackupPartition(id: "dtbo", title: "Таблица устройств", important: true),
        BackupPartition(id: "recovery", title: "Восстановление", important: false),
        BackupPartition(id: "super", title: "Системные разделы (крупный образ)", important: false)
    ]
}

struct FirmwareOption: Identifiable {
    let id: String
    let status: String
    let description: String
    let official: URL
    let guide: URL
    let tool: URL
    let requirements: String
    let source: String
    let checkedAt: Date
}

struct LineageCatalogDevice: Decodable {
    let model: String
    let oem: String
    let name: String
}

@MainActor
final class ADBModel: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selectedID: String?
    @Published var output = "Готово к работе. Подключите Android по USB или выполните сопряжение ADB по Wi‑Fi."
    @Published var isBusy = false
    @Published var adbPath = "/opt/homebrew/bin/adb"
    @Published var fastbootPath = "/opt/homebrew/bin/fastboot"
    @Published var fastbootDevices: [FastbootDevice] = []
    @Published var progress = ""
    @Published var deviceProperties: [String: String] = [:]
    @Published var packages: [String] = []
    @Published var installedPackages = Set<String>()
    @Published var disabledPackages = Set<String>()
    @Published var systemPackages = Set<String>()
    @Published var packageLoadError = ""
    @Published var firmwareMatches: [FirmwareOption] = []
    @Published var firmwareCheckStatus = ""
    @Published var currentUser = "0"
    @Published var users: [AndroidUser] = [AndroidUser(id: "0", name: "Owner")]
    @Published var packageFilter = ""
    @Published var cacheTargets: [CacheTarget] = []
    @Published var selectedCachePackages = Set<String>()
    @Published var selectedBackupPartitions = Set(BackupPartition.available.filter(\.important).map(\.id))
    @Published var cacheActionPackage = ""
    @Published var adbServerState = "Проверка…"
    @Published var mdnsState = "Ожидание проверки"
    @Published var pairingServices: [String] = []
    @Published var connectionServices: [String] = []
    @Published var discoveredADBServices: [DiscoveredADBService] = []
    @Published var lastDeviceRefresh: Date?
    @Published var tvInspectionDeviceID: String?
    @Published var tvInspectionLoading = false
    @Published var tvInspectionStatus = ""
    @Published var tvInspectionSignals: [String] = []
    @Published var tvInspectionProperties: [String: String] = [:]
    @Published var tvDisplaySize = "—"
    @Published var tvMemorySummary = "—"
    @Published var tvStorageSummary = "—"
    @Published var cleanYourTVInstalled = false
    @Published var cleanYourTVVersion = ""
    @Published var cleanYourTVAPKReady: CleanYourTVAPKInfo?
    @Published var animationSettingsStatus = "Настройки анимации ещё не считаны."
    @Published var animationSettingsSnapshot: [String: String] = [:]
    @Published var animationSettingsDeviceID: String?

    var selected: Device? { devices.first { $0.id == selectedID } }

    func run(_ args: [String], device: String? = nil, status: String = "Выполняется команда…", completion: @escaping @MainActor @Sendable (Result<String, Error>) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        progress = status
        let path = adbPath
        let fullArgs = (device.map { ["-s", $0] } ?? []) + args
        Task.detached { [weak self] in
            let result = await Self.execute(path: path, args: fullArgs)
            await MainActor.run {
                self?.isBusy = false
                self?.progress = ""
                if result.status == 0 { completion(.success(result.text)) }
                else { completion(.failure(NSError(domain: "ADBOLT", code: Int(result.status), userInfo: [NSLocalizedDescriptionKey: result.text.isEmpty ? "adb завершился с кодом \(result.status)" : result.text]))) }
            }
        }
    }

    nonisolated private static func execute(path: String, args: [String]) async -> (text: String, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
            let outTask = Task.detached { stdout.fileHandleForReading.readDataToEndOfFile() }
            let errTask = Task.detached { stderr.fileHandleForReading.readDataToEndOfFile() }
            process.waitUntilExit()
            let (out, err) = await (outTask.value, errTask.value)
            let text = [String(data: out, encoding: .utf8) ?? "", String(data: err, encoding: .utf8) ?? ""].filter { !$0.isEmpty }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return (text, process.terminationStatus)
        } catch { return (error.localizedDescription, -1) }
    }

    func perform(_ args: [String], device: String? = nil, label: String) {
        output = "$ adb " + (device.map { "-s \($0) " } ?? "") + args.joined(separator: " ") + "\nВыполняется…"
        run(args, device: device, status: label) { result in
            switch result {
            case .success(let text): self.output = "$ adb " + (device.map { "-s \($0) " } ?? "") + args.joined(separator: " ") + "\n" + (text.isEmpty ? "Успешно: \(label)" : text)
            case .failure(let error): self.output = "Ошибка: \(error.localizedDescription)"
            }
            if !args.contains("reboot") && !args.contains("pair") { self.refresh() }
        }
    }

    func runDiagnostic(_ title: String, args: [String]) {
        guard let device = selected, device.isOnline else { output = "Выберите подключённое устройство перед диагностикой."; return }
        output = "\(title) • \(device.model) • выполняется…"
        run(["shell"] + args, device: device.id, status: title) { result in
            switch result {
            case .success(let text): self.output = "\(title) • \(device.model)\n\(Self.summarizeDiagnostic(title: title, text: text))"
            case .failure(let error): self.output = "\(title) • ошибка\n\(error.localizedDescription)"
            }
        }
    }

    nonisolated private static func summarizeDiagnostic(title: String, text: String) -> String {
        guard !text.isEmpty else { return "Команда завершилась без вывода." }
        switch title {
        case "Состояние батареи":
            let summary = text.split(separator: "\n").compactMap { raw in
                let line = String(raw).trimmingCharacters(in: .whitespaces)
                let lower = line.lowercased()
                if lower.hasPrefix("level:") { return "Заряд: \(line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "—")%" }
                if lower.hasPrefix("temperature:"), let value = Double(line.split(separator: ":").last ?? "") { return String(format: "Температура батареи: %.1f °C", value / 10) }
                if lower.hasPrefix("voltage:"), let value = Int(line.split(separator: ":").last ?? "") { return "Напряжение батареи: \(value) мВ" }
                if lower.hasPrefix("status:") { let raw = Int(line.split(separator: ":").last ?? "") ?? -1; let state = [2: "заряжается", 3: "разряжается", 4: "не заряжается", 5: "полностью заряжена"][raw] ?? "код \(raw)"; return "Состояние: \(state)" }
                if lower.hasPrefix("health:") { let raw = Int(line.split(separator: ":").last ?? "") ?? -1; return "Здоровье батареи: \([2: "норма", 3: "перегрев", 4: "неисправна", 5: "перенапряжение", 6: "не указано", 7: "холодная"][raw] ?? "код \(raw)")" }
                if lower.hasPrefix("current now:") { return line }
                if lower.hasPrefix("mplugtype:") { return line }
                return nil
            }.joined(separator: "\n")
            return summary.isEmpty ? "Android не вернул стандартные поля состояния батареи." : summary
        case "Активность экрана":
            let keys = ["mwakefulness=", "minteractive=", "display power:", "mscreenon", "mholdingdisplaysuspendblocker"]
            let matches = text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { line in keys.contains(where: { line.lowercased().hasPrefix($0) }) }
            return matches.isEmpty ? text.split(separator: "\n").prefix(20).joined(separator: "\n") : matches.prefix(18).joined(separator: "\n")
        default: return text
        }
    }

    func loadCacheTargets(device: String) {
        cacheTargets = []
        selectedCachePackages = []
        output = "Читаю список установленных приложений…"
        run(["shell", "pm", "list", "packages", "--user", currentUser], device: device, status: "Загрузка приложений для очистки кеша…") { result in
            switch result {
            case .success(let text):
                let apps = Self.parsePackages(text).filter { $0.range(of: #"^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$"#, options: .regularExpression) != nil }.sorted()
                self.cacheTargets = apps.map { CacheTarget(id: $0) }
                self.output = "Найдено приложений: \(apps.count). Выберите приложения для просмотра доступности кеша."
            case .failure(let error): self.output = "Не удалось загрузить список приложений: \(error.localizedDescription)"
            }
        }
    }

    func inspectSelectedCache(device: String) {
        let selected = selectedCachePackages.sorted()
        guard !selected.isEmpty else { output = "Выберите приложения для проверки."; return }
        Task { @MainActor in
            var available: [String] = []
            var unavailable: [String] = []
            for package in selected {
                guard !isBusy else { unavailable.append(package); continue }
                await withCheckedContinuation { continuation in
                    run(["shell", "run-as", package, "sh", "-c", "test -d cache && du -sk cache || exit 1"], device: device, status: "Проверка кеша: \(package)") { result in
                        if case .success(let text) = result, !text.isEmpty { available.append("\(package) • \(text) KB") }
                        else { unavailable.append(package) }
                        continuation.resume()
                    }
                }
            }
            output = "Кеш приложений • проверка завершена\n" + (available.isEmpty ? "Нет приложений с доступным для чтения кешем." : available.joined(separator: "\n")) + (unavailable.isEmpty ? "" : "\n\nНедоступно через ADB (приложение не разрешает run-as):\n" + unavailable.joined(separator: "\n"))
        }
    }

    func clearSelectedCaches(device: String) {
        let selected = selectedCachePackages.sorted()
        guard !selected.isEmpty else { output = "Выберите приложения для очистки кеша."; return }
        Task { @MainActor in
            var cleared: [String] = []
            var failed: [String] = []
            for package in selected {
                await withCheckedContinuation { continuation in
                    run(["shell", "run-as", package, "sh", "-c", "test -d cache && rm -rf cache/* cache/.[!.]* cache/..?*"], device: device, status: "Очистка кеша: \(package)") { result in
                        switch result { case .success: cleared.append(package); case .failure: failed.append(package) }
                        continuation.resume()
                    }
                }
            }
            self.output = "Очистка кеша • \(cleared.count) успешно, \(failed.count) недоступно\n" + (cleared.isEmpty ? "" : "Очищено:\n" + cleared.joined(separator: "\n")) + (failed.isEmpty ? "" : "\n\nНе очищено (ADB run-as недоступен):\n" + failed.joined(separator: "\n"))
            self.selectedCachePackages = []
        }
    }

    private static let animationSettingKeys = [
        "window_animation_scale",
        "transition_animation_scale",
        "animator_duration_scale"
    ]

    func inspectAnimationSettings(deviceID: String) {
        guard selectedID == deviceID, devices.contains(where: { $0.id == deviceID && $0.isOnline }) else {
            animationSettingsStatus = "Выберите подключённое устройство для чтения настроек."
            return
        }
        let preserveRestorePoint = animationSettingsDeviceID == deviceID && animationSettingsSnapshot.count == Self.animationSettingKeys.count
        animationSettingsStatus = "Считываю три параметра анимации…"
        Task { @MainActor in
            var snapshot: [String: String] = [:]
            var errors: [String] = []
            for key in Self.animationSettingKeys {
                await withCheckedContinuation { continuation in
                    run(["shell", "settings", "get", "global", key], device: deviceID, status: "Чтение (key)…") { result in
                        switch result {
                        case .success(let value): snapshot[key] = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        case .failure(let error): errors.append("\(key): \(error.localizedDescription)")
                        }
                        continuation.resume()
                    }
                }
            }
            if !preserveRestorePoint { animationSettingsSnapshot = snapshot }
            animationSettingsDeviceID = errors.isEmpty || preserveRestorePoint ? deviceID : nil
            if errors.isEmpty {
                animationSettingsStatus = preserveRestorePoint
                    ? "Текущие значения перечитаны; сохранён исходный снимок для возврата."
                    : "Текущие значения прочитаны и сохранены для возврата."
            } else {
                animationSettingsStatus = "Не удалось прочитать все значения; изменение заблокировано. " + errors.joined(separator: "; ")
            }
        }
    }

    func setReducedAnimations(deviceID: String) {
        updateAnimationSettings(deviceID: deviceID, values: Dictionary(uniqueKeysWithValues: Self.animationSettingKeys.map { ($0, "0.5") }), action: "Установлено 0,5×")
    }

    func restoreAnimationSettings(deviceID: String) {
        guard animationSettingsDeviceID == deviceID, animationSettingsSnapshot.count == Self.animationSettingKeys.count else {
            animationSettingsStatus = "Для этого устройства нет полного снимка исходных значений. Считайте параметры заново."
            return
        }
        updateAnimationSettings(deviceID: deviceID, values: animationSettingsSnapshot, action: "Восстановление исходных значений")
    }

    private func updateAnimationSettings(deviceID: String, values: [String: String], action: String) {
        guard selectedID == deviceID, devices.contains(where: { $0.id == deviceID && $0.isOnline }),
              animationSettingsDeviceID == deviceID else {
            animationSettingsStatus = "Настройка отменена: устройство изменилось или не подключено. Считайте параметры заново."
            return
        }
        Task { @MainActor in
            var changed: [String] = []
            var failed: [String] = []
            for key in Self.animationSettingKeys {
                guard let value = values[key], value == "null" || value.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil else {
                    failed.append("\(key): исходное значение не распознано")
                    continue
                }
                await withCheckedContinuation { continuation in
                    let args = value == "null"
                        ? ["shell", "settings", "delete", "global", key]
                        : ["shell", "settings", "put", "global", key, value]
                    run(args, device: deviceID, status: "Изменение (key)…") { result in
                        switch result {
                        case .success: changed.append(key)
                        case .failure(let error): failed.append("\(key): \(error.localizedDescription)")
                        }
                        continuation.resume()
                    }
                }
            }
            let lead = failed.isEmpty ? "\(action)." : "Изменено параметров: \(changed.count) из 3; часть не применена."
            animationSettingsStatus = lead + (failed.isEmpty ? "" : " " + failed.joined(separator: "; "))
            if failed.isEmpty && action.hasPrefix("Восстановление") {
                animationSettingsStatus += " Исходные значения восстановлены."
            }
        }
    }

    func backupPartitions(serial: String, directory: URL) {
        guard serial.range(of: #"^[A-Za-z0-9._:-]+$"#, options: .regularExpression) != nil,
              fastbootDevices.contains(where: { $0.id == serial }) else {
            output = "Резервная копия не начата: fastboot-устройство не обнаружено. Повторите поиск."
            return
        }
        let chosen = BackupPartition.available.filter { selectedBackupPartitions.contains($0.id) }
        guard !chosen.isEmpty else { output = "Выберите хотя бы один раздел."; return }
        let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = directory.appendingPathComponent("ADBOLT-\(serial)-\(timestamp)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { output = "Не удалось создать папку резервной копии: \(error.localizedDescription)"; return }
        output = "Резервная копия fastboot • \(serial)\nСохранение в \(folder.path)…"
        Task { @MainActor in
            var saved: [String] = []
            var failed: [String] = []
            for partition in chosen {
                let file = folder.appendingPathComponent("\(partition.id).img")
                await withCheckedContinuation { continuation in
                    runFastboot(["-s", serial, "fetch", partition.id, file.path], status: "Копирование \(partition.id)…") { result in
                        switch result {
                        case .success:
                            if ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 0 { saved.append(partition.id) }
                            else { failed.append("\(partition.id) • пустой файл") }
                        case .failure(let error): failed.append("\(partition.id) • \(error.localizedDescription)")
                        }
                        continuation.resume()
                    }
                }
            }
            self.output = "Резервная копия завершена • \(saved.count)/\(chosen.count)\nПапка: \(folder.path)\n" + (saved.isEmpty ? "" : "Сохранено: \(saved.joined(separator: ", "))\n") + (failed.isEmpty ? "" : "Не поддерживается/не прочитано: \(failed.joined(separator: "; "))")
        }
    }

    func pairManually(endpoint: String, code: String) {
        output = "$ adb pair \(endpoint) [код скрыт]\nВыполняется сопряжение…"
        run(["pair", endpoint, code], status: "Сопряжение ADB по коду…") { result in
            switch result {
            case .success(let text): self.output = text.isEmpty ? "Сопряжение успешно для \(endpoint). Код очищен." : "Сопряжение успешно для \(endpoint).\n\(text)"
            case .failure(let error): self.output = "Сопряжение не выполнено для \(endpoint): \(error.localizedDescription)"
            }
            self.refresh()
        }
    }

    func runFastboot(_ args: [String], status: String = "Выполняется fastboot…", completion: @escaping @MainActor @Sendable (Result<String, Error>) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        progress = status
        let path = fastbootPath
        Task.detached { [weak self] in
            let result = await Self.execute(path: path, args: args)
            await MainActor.run {
                self?.isBusy = false
                self?.progress = ""
                if result.status == 0 { completion(.success(result.text)) }
                else { completion(.failure(NSError(domain: "ADBOLT fastboot", code: Int(result.status), userInfo: [NSLocalizedDescriptionKey: result.text.isEmpty ? "fastboot завершился с кодом \(result.status)" : result.text]))) }
            }
        }
    }

    func scanFastbootDevices(showResult: Bool = true) {
        runFastboot(["devices", "-l"], status: "Поиск устройств в fastboot…") { result in
            switch result {
            case .success(let text):
                self.fastbootDevices = text.split(separator: "\n").compactMap { line in
                    let cols = line.split(whereSeparator: \.isWhitespace)
                    guard let serial = cols.first, cols.count > 1, cols[1] == "fastboot" else { return nil }
                    return FastbootDevice(id: String(serial))
                }
                if showResult { self.output = self.fastbootDevices.isEmpty ? "Fastboot не обнаружил устройства. Переведите телефон в bootloader и проверьте USB/кабель." : "Fastboot обнаружил: " + self.fastbootDevices.map(\.id).joined(separator: ", ") }
            case .failure(let error): self.fastbootDevices = []; if showResult { self.output = "Ошибка fastboot: \(error.localizedDescription)" }
            }
        }
    }

    func changeBootloader(serial: String, unlock: Bool) {
        guard serial.range(of: #"^[A-Za-z0-9._:-]+$"#, options: .regularExpression) != nil,
              fastbootDevices.contains(where: { $0.id == serial }) else {
            output = "Команда не отправлена: устройство \(serial) больше не обнаружено в fastboot. Выполните повторный поиск."
            return
        }
        let action = unlock ? "Разблокировка" : "Блокировка"
        let args = ["-s", serial, "flashing", unlock ? "unlock" : "lock"]
        output = "$ fastboot -s \(serial) flashing \(unlock ? "unlock" : "lock")\nОжидается подтверждение на экране телефона…"
        runFastboot(args, status: "\(action) загрузчика…") { result in
            switch result {
            case .success(let text): self.output = text.isEmpty ? "fastboot завершился без ошибки для serial \(serial). Проверьте статус загрузчика и успешный запуск Android." : "\(action) загрузчика для \(serial): \(text)"
            case .failure(let error): self.output = "\(action) не выполнена: \(error.localizedDescription)"
            }
            self.scanFastbootDevices(showResult: false)
        }
    }

    func checkFirmware(codename: String, deviceModel: String, manufacturer: String) {
        guard codename.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            firmwareMatches = []; firmwareCheckStatus = "Codename не распознан. Считайте данные устройства заново."; return
        }
        firmwareMatches = []
        firmwareCheckStatus = "Проверка официальных каталогов…"
        Task {
            var matches: [FirmwareOption] = []
            var notes: [String] = []
            let checkedAt = Date()

            // LineageOS current updater list and device definition are official project data.
            do {
                let listURL = URL(string: "https://raw.githubusercontent.com/LineageOS/hudson/master/updater/devices.json")!
                let (data, response) = try await URLSession.shared.data(from: listURL)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let devices = try JSONDecoder().decode([LineageCatalogDevice].self, from: data)
                if let entry = devices.first(where: { $0.model.caseInsensitiveCompare(codename) == .orderedSame }) {
                    if entry.oem.caseInsensitiveCompare(manufacturer) != .orderedSame {
                        notes.append("LineageOS: codename найден, но производитель не совпадает с устройством.")
                    } else {
                        let yamlURL = URL(string: "https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_data/devices/\(codename).yml")!
                        let (yamlData, yamlResponse) = try await URLSession.shared.data(from: yamlURL)
                        guard (yamlResponse as? HTTPURLResponse)?.statusCode == 200,
                              let yaml = String(data: yamlData, encoding: .utf8) else { throw URLError(.badServerResponse) }
                        let exactModels = yaml.split(separator: "\n").first(where: { $0.hasPrefix("models:") }).map { line -> [String] in
                            let value = line.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
                            return value.trimmingCharacters(in: CharacterSet(charactersIn: " []")).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'\"")) }
                        } ?? []
                        let modelVerified = exactModels.contains(where: { $0.caseInsensitiveCompare(deviceModel) == .orderedSame })
                        if modelVerified {
                            let page = URL(string: "https://wiki.lineageos.org/devices/\(codename)/")!
                            matches.append(FirmwareOption(id: "LineageOS", status: "поддерживается", description: "Точное codename и номер модели совпали с текущим официальным каталогом.", official: URL(string: "https://lineageos.org/")!, guide: page, tool: URL(string: "https://developer.android.com/tools/releases/platform-tools")!, requirements: "\(entry.name) (\(codename)); модели из каталога: \(exactModels.joined(separator: ", ")). Перед установкой сверьте bootloader и текущую stock firmware в device-specific инструкции.", source: "LineageOS hudson devices.json + официальный device YAML", checkedAt: checkedAt))
                        } else {
                            notes.append("LineageOS: codename найден, но точная модель \(deviceModel) отсутствует в списке моделей \(exactModels.joined(separator: ", ")). Совместимость не подтверждена.")
                        }
                    }
                } else {
                    notes.append("LineageOS: codename \(codename) отсутствует в актуальном каталоге устройств с официальными сборками.")
                }
            } catch { notes.append("LineageOS: каталог сейчас недоступен — \(error.localizedDescription)") }

            // CalyxOS publishes its currently supported devices and codenames in its official installer catalog.
            do {
                let catalogURL = URL(string: "https://calyxos.org/install/")!
                let (data, response) = try await URLSession.shared.data(from: catalogURL)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let html = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
                if let row = html.split(separator: "<tr").first(where: { $0.range(of: #">\s*\#(codename)\s*</td>"#, options: .regularExpression) != nil }),
                   let nameRange = row.range(of: #"<a href="[^"]+">([^<]+)</a>"#, options: .regularExpression) {
                    let link = String(row[nameRange])
                    let name = link.replacingOccurrences(of: #"^<a href="[^"]+">|</a>$"#, with: "", options: .regularExpression)
                    let devicePage = URL(string: "https://calyxos.org/install/devices/\(codename)/")!
                    matches.append(FirmwareOption(id: "CalyxOS", status: "поддерживается", description: "Codename присутствует в текущем официальном каталоге CalyxOS.", official: URL(string: "https://calyxos.org/")!, guide: devicePage, tool: devicePage, requirements: "Запись каталога: \(name). Сверьте точный вариант модели и требования к разблокировке в инструкции для устройства.", source: "Официальный CalyxOS installer device table", checkedAt: checkedAt))
                } else {
                    notes.append("CalyxOS: codename \(codename) отсутствует в текущем официальном каталоге поддерживаемых устройств.")
                }
            } catch { notes.append("CalyxOS: каталог сейчас недоступен — \(error.localizedDescription)") }

            self.finishFirmware(matches: matches, notes: notes)
        }
    }

    private func finishFirmware(matches: [FirmwareOption], notes: [String]) {
        firmwareMatches = matches
        if !matches.isEmpty { firmwareCheckStatus = "Проверено \(Date.now.formatted(date: .abbreviated, time: .shortened)); найдено подтверждений: \(matches.count)." }
        else if notes.contains(where: { $0.contains("недоступен") }) { firmwareCheckStatus = "Совместимость не подтверждена: один или несколько официальных каталогов недоступны. " + notes.joined(separator: " ") }
        else { firmwareCheckStatus = "Не найдено подтверждение в текущих официальных каталогах. " + notes.joined(separator: " ") }
    }

    func inspectDevice() {
        guard let id = selectedID else { return }
        run(["shell", "getprop"], device: id, status: "Чтение параметров устройства…") { result in
            guard case .success(let text) = result else { return }
            var props: [String: String] = [:]
            for line in text.split(separator: "\n") {
                let s = String(line)
                guard s.first == "[", let split = s.range(of: "]: [") else { continue }
                let key = String(s[s.index(after: s.startIndex)..<split.lowerBound])
                let valueStart = split.upperBound
                let value = String(s[valueStart...].dropLast())
                props[key] = value
            }
            self.deviceProperties = props
            self.loadUsersAndPackages(device: id)
            self.checkFirmware(codename: props["ro.product.device"] ?? "", deviceModel: props["ro.product.model"] ?? self.selected?.model ?? "", manufacturer: props["ro.product.manufacturer"] ?? "")
        }
    }

    func loadUsersAndPackages(device: String) {
        packageLoadError = ""
        packages = []
        installedPackages = []
        disabledPackages = []
            run(["shell", "pm", "list", "users"], device: device) { result in
            if case .success(let text) = result {
                let found = text.split(separator: "\n").compactMap { line -> AndroidUser? in
                    guard let range = line.range(of: "UserInfo{") else { return nil }
                    let parts = line[range.upperBound...].split(separator: ":")
                    guard let id = parts.first.map(String.init) else { return nil }
                    return AndroidUser(id: id, name: parts.count > 1 ? String(parts[1]) : "User \(id)")
                }
                if !found.isEmpty { self.users = found }
                if !self.users.contains(where: { $0.id == self.currentUser }) { self.currentUser = self.users.first?.id ?? "0" }
            }
            self.run(["shell", "pm", "list", "packages", "-u", "--user", self.currentUser], device: device) { result in
                if case .success(let text) = result {
                    if text.contains("SecurityException") || text.contains("Error:") {
                        self.packageLoadError = text
                        self.output = "Профиль \(self.currentUser) недоступен через ADB shell на этом устройстве. Изменения не выполнялись."
                        return
                    }
                    self.packages = text.split(separator: "\n").compactMap { line in
                        let row = String(line)
                        guard row.hasPrefix("package:") else { return nil }
                        let value = String(row.dropFirst("package:".count))
                        return value.isEmpty ? nil : value
                    }.sorted()
                    self.run(["shell", "pm", "list", "packages", "--user", self.currentUser], device: device) { installedResult in
                        if case .success(let installedText) = installedResult {
                            if installedText.contains("SecurityException") || installedText.contains("Error:") { self.packageLoadError = installedText }
                            self.installedPackages = Self.parsePackages(installedText)
                        }
                        self.run(["shell", "pm", "list", "packages", "-d", "--user", self.currentUser], device: device) { disabledResult in
                            if case .success(let disabledText) = disabledResult {
                                if disabledText.contains("SecurityException") || disabledText.contains("Error:") { self.packageLoadError = disabledText }
                                self.disabledPackages = Self.parsePackages(disabledText)
                            }
                            self.run(["shell", "pm", "list", "packages", "-s", "--user", self.currentUser], device: device) { systemResult in
                                if case .success(let systemText) = systemResult { self.systemPackages = Self.parsePackages(systemText) }
                                if case .success = installedResult, case .success = disabledResult { self.output = "Загружено \(self.packages.count) пакетов профиля \(self.currentUser) • системных \(self.systemPackages.count) • отключённых \(self.disabledPackages.count)." }
                            }
                        }
                    }
                } else if case .failure(let error) = result { self.output = "Не удалось прочитать пакеты профиля \(self.currentUser): \(error.localizedDescription)" }
            }
        }
    }

    nonisolated private static func parsePackages(_ text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line in
            let row = String(line)
            guard row.hasPrefix("package:") else { return nil }
            let value = String(row.dropFirst("package:".count))
            return value.isEmpty ? nil : value
        })
    }

    func refresh() {
        run(["devices", "-l"], status: "Поиск устройств…") { result in
            switch result {
            case .success(let text):
                let previouslyOnline = Set(self.devices.filter(\.isOnline).map(\.id))
                self.adbServerState = "Работает"
                self.lastDeviceRefresh = Date()
                let rows = text.split(separator: "\n").dropFirst()
                self.devices = rows.compactMap { row in
                    let parts = row.split(whereSeparator: \.isWhitespace).map(String.init)
                    guard parts.count >= 2 else { return nil }
                    let id = parts[0], state = parts[1]
                    let model = parts.first(where: { $0.hasPrefix("model:") })?.dropFirst(6).replacingOccurrences(of: "_", with: " ") ?? "Android"
                    let networkAddress = id.range(of: #"^(\[[0-9A-Fa-f:]+\]|[0-9A-Za-z.-]+):[0-9]{1,5}$"#, options: .regularExpression) != nil
                    let transport = parts.contains(where: { $0.hasPrefix("usb:") }) ? "USB" : (networkAddress ? "Wi‑Fi" : "ADB")
                    return Device(id: id, model: model, transport: transport, state: state)
                }
                if self.selectedID == nil || !self.devices.contains(where: { $0.id == self.selectedID }) { self.selectedID = self.devices.first?.id }
                if let selected = self.selected, selected.isOnline, !previouslyOnline.contains(selected.id) {
                    self.inspectAndroidTV(deviceID: selected.id)
                }
                self.refreshMDNSServices()
            case .failure(let error): self.output = error.localizedDescription
                self.adbServerState = "Ошибка: \(error.localizedDescription)"
            }
        }
    }

    func inspectAndroidTV(deviceID: String? = nil) {
        guard let id = deviceID ?? selectedID,
              let device = devices.first(where: { $0.id == id }), device.isOnline else {
            tvInspectionStatus = "Выберите подключённое ADB-устройство для чтения характеристик."
            return
        }
        tvInspectionDeviceID = id
        tvInspectionLoading = true
        tvInspectionStatus = "Считываю характеристики Android TV…"
        tvInspectionSignals = []
        tvInspectionProperties = [:]
        cleanYourTVAPKReady = nil
        let path = adbPath
        Task.detached { [weak self] in
            let propsResult = await Self.execute(path: path, args: ["-s", id, "shell", "getprop"])
            let features = await Self.execute(path: path, args: ["-s", id, "shell", "pm", "list", "features"])
            let display = await Self.execute(path: path, args: ["-s", id, "shell", "wm", "size"])
            let memory = await Self.execute(path: path, args: ["-s", id, "shell", "cat", "/proc/meminfo"])
            let storage = await Self.execute(path: path, args: ["-s", id, "shell", "df", "-h", "/data"])
            let installed = await Self.execute(path: path, args: ["-s", id, "shell", "pm", "list", "packages", "com.gathin.tvhome"])
            let version = installed.text.contains("package:com.gathin.tvhome")
                ? await Self.execute(path: path, args: ["-s", id, "shell", "dumpsys", "package", "com.gathin.tvhome"])
                : (text: "", status: Int32(1))
            let hostVersion = await Self.execute(path: path, args: ["version"])

            var props: [String: String] = [:]
            for line in propsResult.text.split(separator: "\n") {
                let row = String(line)
                guard row.first == "[", let split = row.range(of: "]: [") else { continue }
                let key = String(row[row.index(after: row.startIndex)..<split.lowerBound])
                props[key] = String(row[split.upperBound...].dropLast())
            }
            let featureRows = features.text.split(separator: "\n").map(String.init)
            var signals: [String] = []
            if featureRows.contains(where: { $0.contains("android.software.leanback") }) { signals.append("Системная функция Android TV (Leanback)") }
            if featureRows.contains(where: { $0.contains("android.hardware.type.television") }) { signals.append("Системный тип hardware: television") }
            let characteristics = props["ro.build.characteristics"] ?? ""
            if characteristics.split(separator: ",").contains(where: { $0.lowercased().contains("tv") }) { signals.append("ro.build.characteristics указывает TV") }
            let product = [props["ro.product.device"], props["ro.product.name"], props["ro.build.product"]].compactMap { $0 }.joined(separator: " ").lowercased()
            if product.range(of: #"(^|[._-])tv([._-]|$)"#, options: .regularExpression) != nil { signals.append("TV-маркер в системном codename/product") }

            let isTV = !signals.isEmpty
            let strongEvidence = signals.contains { $0.contains("Leanback") || $0.contains("television") || $0.contains("characteristics") }
            let classification = isTV ? (signals.count >= 2 && strongEvidence ? "Android TV / TV-устройство обнаружено" : "Возможно, Android TV") : "TV-признаки не найдены"
            let release = props["ro.build.version.release"] ?? "—"
            let api = props["ro.build.version.sdk"] ?? "—"
            let abi = props["ro.product.cpu.abilist"] ?? props["ro.product.cpu.abi"] ?? "—"
            let manufacturer = props["ro.product.manufacturer"] ?? "—"
            let model = props["ro.product.model"] ?? "—"
            let codename = props["ro.product.device"] ?? "—"
            let boot = props["ro.boot.flash.locked"] == "1" ? "заблокирован" : (props["ro.boot.flash.locked"] == "0" ? "разблокирован" : "неизвестно")
            let totalRAM = memory.text.split(separator: "\n").first(where: { $0.hasPrefix("MemTotal:") }).map(String.init) ?? "RAM: нет данных"
            let freeRAM = memory.text.split(separator: "\n").first(where: { $0.hasPrefix("MemAvailable:") }).map(String.init) ?? ""
            let memorySummary = [totalRAM, freeRAM].filter { !$0.isEmpty }.joined(separator: " · ")
            let versionName = version.text.range(of: #"versionName=([^\s]+)"#, options: .regularExpression).map { String(version.text[$0]).replacingOccurrences(of: "versionName=", with: "") } ?? ""
            let appInstalled = installed.text.contains("package:com.gathin.tvhome")
            let finalStatus: String
            if propsResult.status != 0 { finalStatus = "Не удалось прочитать свойства устройства: \(propsResult.text)" }
            else { finalStatus = classification }

            await MainActor.run {
                guard let self else { return }
                self.tvInspectionLoading = false
                self.tvInspectionStatus = finalStatus
                self.tvInspectionSignals = signals
                self.tvInspectionProperties = props
                self.tvDisplaySize = display.status == 0 ? display.text : "Не удалось прочитать"
                self.tvMemorySummary = memory.status == 0 ? memorySummary : "Не удалось прочитать"
                self.tvStorageSummary = storage.status == 0 ? storage.text : "Не удалось прочитать"
                self.cleanYourTVInstalled = appInstalled
                self.cleanYourTVVersion = versionName
                self.cleanYourTVAPKReady = Self.bundledCleanYourTVAPK()
                self.deviceProperties = props
                let tools = hostVersion.status == 0 ? hostVersion.text.split(separator: "\n").first.map(String.init) ?? "adb" : "adb"
                self.output = "Диагностика устройства • \(manufacturer) \(model)\nCodename: \(codename) • \(classification)\nAndroid \(release) / API \(api) • ABI \(abi)\nЗагрузчик: \(boot) • Экран: \(display.text)\n\(memorySummary)\nХранилище: \(storage.text)\nPlatform Tools: \(tools)\nADB serial: \(id)"
            }
        }
    }

    private static func bundledCleanYourTVAPK() -> CleanYourTVAPKInfo? {
        guard let manifestURL = Bundle.module.url(forResource: "CleanYourTV-manifest", withExtension: "json"),
              let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(CleanYourTVBuildManifest.self, from: manifestData),
              manifest.packageID == "com.gathin.tvhome",
              let apkURL = Bundle.module.url(forResource: URL(fileURLWithPath: manifest.filename).deletingPathExtension().lastPathComponent,
                                               withExtension: URL(fileURLWithPath: manifest.filename).pathExtension),
              let apkData = try? Data(contentsOf: apkURL, options: .mappedIfSafe) else { return nil }
        let hash = SHA256.hash(data: apkData).map { String(format: "%02x", $0) }.joined()
        guard hash == manifest.sha256 else { return nil }
        return CleanYourTVAPKInfo(url: apkURL, version: manifest.version, versionCode: manifest.versionCode,
                                  minSDK: manifest.minSDK, certificateSHA256: manifest.certificateSHA256,
                                  fileSHA256: hash, sourceTag: manifest.sourceTag,
                                  sourceCommit: manifest.sourceCommit, sourceURL: manifest.sourceURL,
                                  author: manifest.author, verifiedAt: manifest.verifiedAt, signing: manifest.signing)
    }

    func installCleanYourTV(_ apk: CleanYourTVAPKInfo, deviceID: String) {
        guard selectedID == deviceID, let device = devices.first(where: { $0.id == deviceID }), device.isOnline,
              let verifiedAPK = Self.bundledCleanYourTVAPK(), verifiedAPK.fileSHA256 == apk.fileSHA256 else {
            output = "Установка отменена: устройство изменилось или встроенный APK не прошёл проверку целостности."
            return
        }
        output = "CleanYourTV \(verifiedAPK.version) • \(device.model) (\(deviceID))\nПроверяю установку…"
        run(["install", "-r", verifiedAPK.url.path], device: deviceID, status: "Установка CleanYourTV…") { result in
            switch result {
            case .success(let text):
                self.run(["shell", "dumpsys", "package", "com.gathin.tvhome"], device: deviceID, status: "Проверка установленной версии…") { verify in
                    switch verify {
                    case .success(let details) where details.contains("versionName=\(verifiedAPK.version)"):
                        self.output = "CleanYourTV установлен и проверен • версия \(verifiedAPK.version) • \(device.model) (\(deviceID))\n\(text)"
                        self.inspectAndroidTV(deviceID: deviceID)
                    case .success(let details): self.output = "ADB завершил установку, но проверка установленной версии не совпала. Не считаю установку подтверждённой.\n\(details)"
                    case .failure(let error): self.output = "ADB ответил после установки, но не удалось проверить результат: \(error.localizedDescription)"
                    }
                }
            case .failure(let error): self.output = "Установка/переустановка не выполнена. Существующий пакет не удалялся.\n\(error.localizedDescription)"
            }
        }
    }

    func installAPKFile(_ file: APKFileSelection, deviceID: String, replaceExisting: Bool) {
        guard selectedID == deviceID, devices.contains(where: { $0.id == deviceID && $0.isOnline }),
              file.url.pathExtension.lowercased() == "apk" else {
            output = "Установка отменена: выберите APK и подключённое устройство."
            return
        }
        guard !isBusy else { output = "Дождитесь завершения текущей операции."; return }
        let hasScopedAccess = file.url.startAccessingSecurityScopedResource()
        isBusy = true
        progress = "Проверяю APK перед отправкой…"
        let path = adbPath
        let serial = deviceID
        let fullArgs = ["-s", serial, "install"] + (replaceExisting ? ["-r"] : []) + [file.url.path]
        Task.detached { [weak self] in
            let result: (text: String, status: Int32)
            do {
                let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard hash == file.sha256 else {
                    result = ("Выбранный APK изменился после проверки. Выберите файл заново.", -2)
                    await MainActor.run {
                        if hasScopedAccess { file.url.stopAccessingSecurityScopedResource() }
                        self?.isBusy = false
                        self?.progress = ""
                        self?.output = result.text
                    }
                    return
                }
                result = await Self.execute(path: path, args: fullArgs)
            } catch {
                result = ("Не удалось прочитать APK: \(error.localizedDescription)", -1)
            }
            await MainActor.run {
                if hasScopedAccess { file.url.stopAccessingSecurityScopedResource() }
                self?.isBusy = false
                self?.progress = ""
                guard let self else { return }
                if result.status == 0 && result.text.localizedCaseInsensitiveContains("success") {
                    self.output = "APK установлен: \(file.url.lastPathComponent) • \(deviceID)\n\(result.text)"
                } else {
                    self.output = "ADB не подтвердил установку APK на \(deviceID).\n\(result.text.isEmpty ? "Код завершения: \(result.status)" : result.text)"
                }
            }
        }
    }

    func openTVSystemUpdates(deviceID: String) {
        guard selectedID == deviceID, devices.contains(where: { $0.id == deviceID && $0.isOnline }) else {
            output = "Сначала выберите подключённое устройство."
            return
        }
        run(["shell", "am", "start", "-a", "android.settings.SYSTEM_UPDATE_SETTINGS"], device: deviceID, status: "Открываю штатную проверку обновлений…") { result in
            switch result {
            case .success(let text): self.output = "Запрос на открытие штатной страницы обновлений отправлен на \(deviceID). Доступность страницы зависит от производителя.\n\(text)"
            case .failure(let error): self.output = "Не удалось открыть штатную страницу обновлений на \(deviceID). Проверьте обновления в настройках телевизора.\n\(error.localizedDescription)"
            }
        }
    }

    private func refreshMDNSServices() {
        run(["mdns", "services"], status: "Проверка Wi‑Fi ADB/mDNS…") { result in
            switch result {
            case .success(let text):
                let rows = text.split(separator: "\n").map(String.init).filter { $0.contains("_adb-tls-") || $0.contains("_adb._tcp") }
                self.pairingServices = rows.filter { $0.contains("_adb-tls-pairing._tcp") }
                self.connectionServices = rows.filter { $0.contains("_adb-tls-connect._tcp") }
                self.discoveredADBServices = Self.parseDiscoveredADBServices(rows)
                self.mdnsState = rows.isEmpty ? "Сервисы сопряжения не обнаружены" : "Обнаружено сервисов: \(rows.count)"
            case .failure(let error):
                self.discoveredADBServices = []
                self.pairingServices = []
                self.connectionServices = []
                self.mdnsState = "mDNS недоступен: \(error.localizedDescription)"
            }
        }
    }

    nonisolated private static func parseDiscoveredADBServices(_ rows: [String]) -> [DiscoveredADBService] {
        var seen = Set<String>()
        return rows.compactMap { row in
            let fields = row.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 3,
                  let kind = [DiscoveredADBService.Kind.connection, .pairing, .legacy].first(where: { row.contains($0.rawValue) }),
                  validNetworkEndpoint(fields.last!) else { return nil }
            let service = DiscoveredADBService(name: fields[0], kind: kind, endpoint: fields.last!)
            return seen.insert(service.id).inserted ? service : nil
        }
    }

    nonisolated private static func validNetworkEndpoint(_ endpoint: String) -> Bool {
        let parts = endpoint.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let port = Int(parts[1]), (1...65535).contains(port) else { return false }
        let host = String(parts[0])
        guard host.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
              !host.hasPrefix("."), !host.hasSuffix("."), !host.contains("..") else { return false }
        if host.range(of: #"^[0-9.]+$"#, options: .regularExpression) != nil {
            let octets = host.split(separator: ".")
            guard octets.count == 4, octets.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) else { return false }
        }
        return true
    }

    func connectDiscoveredADB(_ service: DiscoveredADBService) {
        guard service.kind != .pairing else {
            output = "Для \(service.name) сначала требуется pairing: откройте Wireless debugging на устройстве и сопрягите его с этим Mac."
            return
        }
        guard Self.validNetworkEndpoint(service.endpoint) else { output = "ADB обнаружил некорректный сетевой адрес; подключение отменено."; return }
        guard !devices.contains(where: { $0.id == service.endpoint && $0.isOnline }) else {
            output = "\(service.endpoint) уже подключено через ADB."
            return
        }
        let endpoint = service.endpoint
        output = "ADB Wi‑Fi • \(service.title) • \(endpoint)\nПодключение выполняется…"
        run(["connect", endpoint], status: "Подключение к найденному ADB-устройству…") { result in
            switch result {
            case .success(let text):
                let response = text.isEmpty ? "adb connect завершилась без ответа" : text
                self.output = "ADB Wi‑Fi • \(service.title) • \(endpoint)\n\(response)"
                self.refresh()
            case .failure(let error):
                self.output = "Не удалось подключиться к \(endpoint). Проверьте Wireless debugging, pairing и доступность сети.\n\(error.localizedDescription)"
                self.refresh()
            }
        }
    }

    func monitorDevices() async {
        while !Task.isCancelled {
            if !isBusy { refresh() }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    func checkDevice(_ device: Device) {
        guard device.isOnline else { output = "Устройство \(device.id): \(device.stateLabel). Выполнение команд недоступно."; return }
        run(["get-state"], device: device.id, status: "Проверка связи: \(device.model)…") { result in
            switch result {
            case .success(let text): self.output = "Связь проверена • \(device.model) (\(device.id))\nСостояние ADB: \(text)"
            case .failure(let error): self.output = "Нет связи • \(device.model) (\(device.id))\n\(error.localizedDescription)"
            }
        }
    }

    func runConnectionDiagnostics() {
        guard !isBusy else { output = "Дождитесь завершения текущей операции."; return }
        isBusy = true
        progress = "Проверка ADB, USB и Wi‑Fi…"
        output = "Диагностика подключения выполняется…"
        let path = adbPath
        let target = selected
        Task.detached { [weak self] in
            let version = await Self.execute(path: path, args: ["version"])
            let devices = await Self.execute(path: path, args: ["devices", "-l"])
            let features = await Self.execute(path: path, args: ["host-features"])
            let mdns = await Self.execute(path: path, args: ["mdns", "services"])
            var targetState: (text: String, status: Int32)?
            var targetModel: (text: String, status: Int32)?
            if let target, target.isOnline {
                targetState = await Self.execute(path: path, args: ["-s", target.id, "get-state"])
                targetModel = await Self.execute(path: path, args: ["-s", target.id, "shell", "getprop", "ro.product.model"])
            }
            await MainActor.run {
                guard let self else { return }
                self.isBusy = false
                self.progress = ""
                var report = ["Диагностика ADB • \(Date.now.formatted(date: .abbreviated, time: .shortened))"]
                if version.status == 0, let firstLine = version.text.split(separator: "\n").first {
                    report.append("✓ Platform Tools: \(firstLine)")
                } else {
                    report.append("✗ adb не запустился: \(version.text.isEmpty ? "проверьте путь к Android Platform Tools" : version.text)")
                }
                if devices.status == 0 {
                    report.append("✓ ADB server отвечает")
                    let rows = devices.text.split(separator: "\n").dropFirst().map(String.init)
                    let parsed = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    if parsed.isEmpty { report.append("Устройства ADB не обнаружены") }
                    else { report.append("Устройства:\n" + parsed.map { "• \($0)" }.joined(separator: "\n")) }
                    if parsed.contains(where: { $0.contains("unauthorized") }) {
                        report.append("Действие: разблокируйте телефон и подтвердите RSA-запрос «Разрешить отладку по USB».")
                    }
                    if parsed.contains(where: { $0.contains("offline") }) {
                        report.append("Действие: переподключите кабель или Wi‑Fi, оставьте экран разблокированным и повторите поиск.")
                    }
                    if parsed.isEmpty {
                        report.append("USB: используйте кабель с передачей данных, включите USB debugging и подтвердите запрос на телефоне.")
                        report.append("Wi‑Fi: подключите оба устройства к одной сети и выполните pairing по QR или коду в мастере.")
                    }
                } else {
                    report.append("✗ Ошибка ADB server: \(devices.text)")
                }
                if features.status == 0 {
                    let hostFeatures = features.text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    report.append(hostFeatures.contains(where: { $0.localizedCaseInsensitiveContains("mdns") }) ? "✓ mDNS поддерживается этой версией adb" : "! В host-features нет mDNS; Wi‑Fi discovery может быть недоступен")
                } else { report.append("! Не удалось прочитать host-features: \(features.text)") }
                if mdns.status == 0 {
                    let serviceRows = mdns.text.split(separator: "\n").map(String.init).filter { $0.contains("_adb-tls-") }
                    report.append(serviceRows.isEmpty ? "mDNS: сервисы pairing/connect не найдены в локальной сети" : "mDNS-сервисы:\n" + serviceRows.map { "• \($0)" }.joined(separator: "\n"))
                } else { report.append("! mDNS-поиск завершился ошибкой: \(mdns.text)") }
                if let target {
                    if target.isOnline, let targetState, let targetModel {
                        if targetState.status == 0 {
                            let modelName = targetModel.status == 0 ? targetModel.text : target.model
                            report.append("✓ Выбранный serial \(target.id): \(targetState.text), модель \(modelName)")
                        } else { report.append("✗ Выбранное устройство \(target.id) не отвечает: \(targetState.text)") }
                    } else { report.append("Выбранное устройство \(target.id): \(target.stateLabel). Shell-проверка пропущена.") }
                } else { report.append("Устройство не выбрано; проверка команд на устройстве пропущена.") }
                self.output = report.joined(separator: "\n")
            }
        }
    }

    func restartADBServer() {
        output = "Перезапускаю локальный ADB…"
        run(["kill-server"], status: "Остановка ADB server…") { result in
            if case .failure(let error) = result { self.output = "Не удалось остановить ADB: \(error.localizedDescription)"; return }
            self.run(["start-server"], status: "Запуск ADB server…") { startResult in
                switch startResult {
                case .success(let text): self.output = "ADB server запущен. \(text)"; self.refresh()
                case .failure(let error): self.output = "Не удалось запустить ADB: \(error.localizedDescription)"
                }
            }
        }
    }
}

struct MainView: View {
    @StateObject private var model = ADBModel()
    @State private var section = "Обзор"
    @State private var showPair = false
    @State private var showConnect = false
    @State private var showCommand = false
    @State private var showConnectionWizard = false
    @State private var connectionWizardMode = "USB"
    @State private var pairAddress = ""
    @State private var pairCode = ""
    @State private var pairingQRPayload = ""
    @State private var showPairQR = false
    @State private var pairingQRSecret = ""
    @State private var pairingQRService = ""
    @State private var qrScanStatus = ""
    @State private var connectAddress = ""
    @State private var command = ""
    @State private var confirmAction: PendingAction?
    @State private var loaderConfirm: LoaderConfirmation?
    @State private var loaderTypedConfirmation = ""
    @State private var transferProgress = 0.0
    @State private var selectedAPKFile: APKFileSelection?
    @State private var replaceExistingAPK = false
    @State private var cleanYourTVManualOverrideDeviceID: String?

    private let mint = Color(red: 0.38, green: 0.96, blue: 0.77)
    private let bg = Color(red: 0.035, green: 0.055, blue: 0.075)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topbar
                ScrollView { content.padding(28) }
            }
            .background(bg)
        }
        .background(bg)
        .foregroundStyle(.white)
        .task { await model.monitorDevices() }
        .sheet(isPresented: $showConnectionWizard) { connectionWizardSheet }
        .sheet(isPresented: $showPair) { pairSheet }
        .sheet(isPresented: $showConnect) { connectSheet }
        .sheet(isPresented: $showCommand) { commandSheet }
        .alert(item: $confirmAction) { action in
            Alert(title: Text(action.title), message: Text(action.message), primaryButton: .destructive(Text("Выполнить")) { action.run() }, secondaryButton: .cancel())
        }
        .sheet(item: $loaderConfirm) { request in loaderConfirmationSheet(request) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [mint, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                    if let logoURL = Bundle.module.url(forResource: "ADBOLT-logo", withExtension: "png"),
                       let logo = NSImage(contentsOf: logoURL) {
                        Image(nsImage: logo).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        Image(systemName: "bolt.horizontal.circle.fill").font(.system(size: 25, weight: .bold)).foregroundStyle(bg)
                    }
                }.frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ADBOLT").font(.system(size: 16, weight: .black, design: .rounded)).tracking(1.5)
                    Text("DEVICE CONTROL").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.7).foregroundStyle(.white.opacity(0.4))
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("РАБОЧЕЕ МЕСТО").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.4).foregroundStyle(.white.opacity(0.36)).padding(.leading, 12).padding(.bottom, 5)
                nav("Обзор", icon: "square.grid.2x2.fill")
                nav("Устройства", icon: "antenna.radiowaves.left.and.right")
                nav("Передача", icon: "arrow.left.arrow.right")
                nav("Команды", icon: "chevron.left.forwardslash.chevron.right")
                nav("Совместимость на кастомы", icon: "square.stack.3d.up")
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("ИНСТРУМЕНТЫ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.4).foregroundStyle(.white.opacity(0.36)).padding(.leading, 12).padding(.bottom, 5)
                nav("Обслуживание", icon: "sparkles")
                nav("Приложения", icon: "app.badge")
                nav("Загрузчик", icon: "lock.open.display")
            }
            Spacer()
            HStack(spacing: 10) {
                Circle().fill(model.isBusy ? .orange : mint).frame(width: 7, height: 7)
                Text(model.isBusy ? "ВЫПОЛНЕНИЕ" : "ADB ГОТОВ").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.56))
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.55)) }.buttonStyle(.plain)
            }.padding(13).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(20).frame(width: 236).background(Color(red: 0.055, green: 0.075, blue: 0.095))
    }

    private func nav(_ title: String, icon: String) -> some View {
        Button { section = title } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 18)
                Text(title).font(.system(size: 13, weight: section == title ? .semibold : .medium))
                Spacer()
                if title == "Устройства", !model.devices.isEmpty { Text("\(model.devices.count)").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(mint) }
            }.foregroundStyle(section == title ? .white : .white.opacity(0.55)).padding(.horizontal, 12).padding(.vertical, 11)
                .background(section == title ? mint.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .leading) { if section == title { RoundedRectangle(cornerRadius: 3).fill(mint).frame(width: 3, height: 20).offset(x: -1) } }
        }.buttonStyle(.plain)
    }

    private var topbar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(section).font(.system(size: 22, weight: .bold, design: .rounded))
                Text("УПРАВЛЕНИЕ ANDROID УСТРОЙСТВАМИ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.38))
            }
            Spacer()
            if section != "Устройства" {
                Menu {
                    Button("Мастер подключения USB / Wi‑Fi…") { connectionWizardMode = "USB"; showConnectionWizard = true }
                    Button("Подключить по Wi‑Fi…") { showConnect = true }
                    Button("Сопрячь ADB по Wi‑Fi…") { showPair = true }
                    Button("Открыть монитор устройств") { section = "Устройства" }
                } label: {
                    Label("Подключить устройство", systemImage: "plus").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 15).padding(.vertical, 10).background(mint, in: RoundedRectangle(cornerRadius: 10)).foregroundStyle(bg)
                }.menuStyle(.borderlessButton)
            }
        }.padding(.horizontal, 30).padding(.vertical, 19).background(.white.opacity(0.025)).overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
    }

    @ViewBuilder private var content: some View {
        if section == "Устройства" { devicesView }
        else if section == "Совместимость на кастомы" { firmwareView }
        else if section == "Приложения" { packagesView }
        else if section == "Загрузчик" { bootloaderView }
        else if section == "Обслуживание" { maintenanceView }
        else if section == "Команды" { commandsView }
        else if section == "Передача" { transferView }
        else { overviewView }
    }

    private var overviewView: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                statCard("ADB SERVER", value: model.adbServerState == "Работает" ? "OK" : "…", note: model.adbServerState, icon: "bolt.horizontal.circle", color: mint)
                statCard("УСТРОЙСТВА", value: "\(model.devices.filter(\.isOnline).count)", note: "из \(model.devices.count) обнаруженных", icon: "iphone.gen3", color: mint)
                statCard("USB", value: "\(model.devices.filter{$0.transport == "USB"}.count)", note: "кабельное подключение", icon: "cable.connector", color: .cyan)
                statCard("WI‑FI", value: "\(model.devices.filter{$0.transport == "Wi‑Fi"}.count)", note: "беспроводное подключение", icon: "wifi", color: .purple)
            }
            if let selected = model.selected {
                VStack(alignment: .leading, spacing: 10) {
                    Text("ВЫБРАННОЕ УСТРОЙСТВО").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
                    HStack(spacing: 12) {
                        Image(systemName: selected.transport == "USB" ? "cable.connector" : "wifi").font(.system(size: 20)).foregroundStyle(mint).frame(width: 42, height: 42).background(mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) { Text(selected.model).font(.system(size: 14, weight: .semibold)); Text(selected.id).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.43)) }
                        Spacer()
                        Label(selected.stateLabel, systemImage: selected.isOnline ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(selected.isOnline ? mint : .orange)
                        Button("Монитор устройств") { section = "Устройства" }.buttonStyle(.bordered)
                    }
                }.padding(16).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 13))
            } else {
                HStack { Image(systemName: "iphone.slash").foregroundStyle(.white.opacity(0.38)); Text("Устройство не выбрано. Откройте монитор устройств для подключения.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.48)); Spacer(); Button("Монитор устройств") { section = "Устройства" }.buttonStyle(.bordered) }.padding(15).background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(alignment: .top, spacing: 16) {
                activityCard
                VStack(alignment: .leading, spacing: 8) {
                    Label("Wi‑Fi / mDNS", systemImage: "wifi").font(.system(size: 11, weight: .semibold)).foregroundStyle(mint)
                    Text(model.mdnsState).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                    Text("Обновление автоматически каждые 10 секунд").font(.system(size: 9)).foregroundStyle(.white.opacity(0.35))
                }.padding(15).frame(maxWidth: .infinity, minHeight: 100, alignment: .leading).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 13))
            }
            infoBanner(icon: "info.circle", title: "Windows пока не поддерживается", text: "ADBOLT — нативное приложение macOS. Windows-версия и установка драйверов в этом приложении не реализованы. См. план в README.", tint: .cyan)
            Text("ADBOLT работает локально через Android Platform Tools. Выберите «Устройства», чтобы управлять подключениями, Wi‑Fi pairing и диагностикой.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.34)).padding(.top, 4)
        }
    }

    private var devicesView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) { Text("ADB MONITOR").font(.system(size: 16, weight: .bold)); Text("USB, Wi‑Fi и сервисы сопряжения").font(.system(size: 10)).foregroundStyle(.white.opacity(0.42)) }
                Spacer()
                Button { model.refresh() } label: { Label("Найти устройства", systemImage: "dot.radiowaves.left.and.right") }.buttonStyle(.bordered).disabled(model.isBusy)
                Button { showConnectionWizard = true } label: { Label("Мастер подключения", systemImage: "point.3.connected.trianglepath.dotted") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg)
                Button { model.runConnectionDiagnostics() } label: { Label("Диагностика ADB", systemImage: "stethoscope") }.buttonStyle(.bordered).disabled(model.isBusy)
            }
            HStack(spacing: 8) {
                statusPill("ADB: \(model.adbServerState)", ok: model.adbServerState == "Работает")
                statusPill("mDNS: \(model.mdnsState)", ok: model.mdnsState.hasPrefix("Обнаружено"))
                Spacer()
                Text(model.lastDeviceRefresh?.formatted(date: .omitted, time: .shortened) ?? "Сканирование ещё не завершено").font(.system(size: 9, design: .monospaced)).foregroundStyle(.white.opacity(0.38))
            }
            if model.devices.isEmpty { emptyDevices } else { deviceList }
            if !model.discoveredADBServices.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 9) {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(mint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("ADB-УСТРОЙСТВА В ЛОКАЛЬНОЙ СЕТИ").font(.system(size: 10, weight: .bold, design: .monospaced))
                            Text("Найдены через mDNS • подключайте только знакомые устройства в доверенной сети").font(.system(size: 9)).foregroundStyle(.white.opacity(0.48))
                        }
                    }
                    ForEach(model.discoveredADBServices) { service in
                        HStack(spacing: 11) {
                            Image(systemName: service.kind == .pairing ? "qrcode" : "dot.radiowaves.left.and.right").font(.system(size: 17)).foregroundStyle(service.kind == .pairing ? .orange : mint).frame(width: 34, height: 34).background((service.kind == .pairing ? Color.orange : mint).opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.title).font(.system(size: 11, weight: .semibold))
                                Text("\(service.kind == .pairing ? "Порт сопряжения" : (service.kind == .legacy ? "ADB TCP" : "Порт подключения")) · \(service.endpoint)").font(.system(size: 9, design: .monospaced)).foregroundStyle(.white.opacity(0.48))
                            }
                            Spacer()
                            if service.kind != .pairing {
                                Button { model.connectDiscoveredADB(service) } label: { Label("Подключить", systemImage: "link") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.isBusy)
                            } else {
                                Button { openPairingForDiscoveredService(service) } label: { Label("Сопрячь", systemImage: "qrcode") }.buttonStyle(.bordered).disabled(model.isBusy)
                            }
                        }.padding(10).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(13).frame(maxWidth: .infinity, alignment: .leading).background(Color(red: 0.035, green: 0.08, blue: 0.09), in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(mint.opacity(0.2), lineWidth: 1))
            }
            if let selected = model.selected {
                VStack(alignment: .leading, spacing: 12) {
                    Text("ВЫБРАНО").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1).foregroundStyle(.white.opacity(0.4))
                    HStack { Text(selected.model).font(.system(size: 14, weight: .bold)); Spacer(); Label(selected.stateLabel, systemImage: selected.isOnline ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(selected.isOnline ? mint : .orange).font(.system(size: 10, weight: .semibold)) }
                    deviceFact("Подключение", selected.transport)
                    deviceFact("Серийный номер", selected.id)
                    if let address = selected.wifiAddress { deviceFact("Адрес Wi‑Fi", address) }
                    HStack {
                        Button("Проверить связь") { model.checkDevice(selected) }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(!selected.isOnline || model.isBusy)
                        devicePowerMenu(for: selected)
                        Text("Действия выполняются только на этом устройстве.").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                    }
                }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                if model.tvInspectionDeviceID == selected.id {
                    androidTVCard(for: selected)
                }
            }
            terminalOutput
        }
    }

    private func statusPill(_ title: String, ok: Bool) -> some View {
        Label(title, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.system(size: 9, weight: .medium)).foregroundStyle(ok ? mint : .orange).padding(.horizontal, 9).padding(.vertical, 7).background(.white.opacity(0.04), in: Capsule())
    }

    private func devicePowerMenu(for device: Device) -> some View {
        Menu {
            Button("Обычная перезагрузка", systemImage: "arrow.clockwise") {
                requestDevicePowerAction(device, title: "Обычная перезагрузка", args: ["reboot"], detail: "Android перезапустится и отключится от ADB на время загрузки.")
            }
            Menu("Перезагрузить в режим") {
                Button("Recovery") { requestDevicePowerAction(device, title: "Перезагрузка в Recovery", args: ["reboot", "recovery"], detail: "Устройство перейдёт в recovery, если этот режим поддерживается.") }
                Button("Bootloader / Fastboot") { requestDevicePowerAction(device, title: "Перезагрузка в Bootloader", args: ["reboot", "bootloader"], detail: "Устройство перейдёт в загрузчик, если этот режим поддерживается. Для возврата обычно выберите Start или выполните fastboot reboot.") }
                Button("ADB Sideload") { requestDevicePowerAction(device, title: "Перезагрузка в ADB Sideload", args: ["reboot", "sideload"], detail: "Устройство перейдёт в sideload через recovery, если производитель это поддерживает. Для обычной загрузки выберите Reboot system в recovery.") }
            }
            Divider()
            Button("Выключить устройство…", systemImage: "power", role: .destructive) {
                requestDevicePowerAction(device, title: "Выключение устройства", args: ["shell", "reboot", "-p"], detail: "ADB отправит Android запрос на выключение. Поддержка зависит от производителя; после команды устройство отключится от ADB.")
            }
        } label: {
            Label("Питание и режимы", systemImage: "power").font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .disabled(!device.isOnline || model.isBusy)
    }

    private func requestDevicePowerAction(_ device: Device, title: String, args: [String], detail: String) {
        guard device.isOnline, model.devices.contains(where: { $0.id == device.id && $0.isOnline }) else {
            model.output = "Устройство \(device.id) сейчас не подключено. Обновите список устройств."
            return
        }
        let command = "adb -s \(device.id) " + args.joined(separator: " ")
        confirmAction = PendingAction(title: "\(title)?", message: "Устройство: \(device.model) (\(device.id)).\nКоманда: \(command).\n\(detail)\n\nДействие может прервать текущие операции на телефоне. Оно не разблокирует загрузчик, не прошивает устройство и не выполняет сброс данных.", run: {
            model.run(args, device: device.id, status: "\(title)…") { result in
                switch result {
                case .success(let text):
                    model.output = "Запрос «\(title.lowercased())» успешно передан устройству \(device.id). Фактическая доступность режима зависит от Android и производителя.\n\(text)"
                case .failure(let error):
                    model.output = "Не удалось выполнить «\(title.lowercased())» на \(device.id): \(error.localizedDescription)"
                }
            }
        })
    }

    private func androidTVCard(for device: Device) -> some View {
        let props = model.tvInspectionProperties
        let api = Int(props["ro.build.version.sdk"] ?? "")
        let confirmedTV = model.tvInspectionStatus.hasPrefix("Android TV / TV-устройство обнаружено")
        let tvCandidate = confirmedTV || model.tvInspectionStatus.hasPrefix("Возможно, Android TV")
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 11) {
                Image(systemName: "tv.and.mediabox").font(.system(size: 20)).foregroundStyle(mint).frame(width: 42, height: 42).background(mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("ПРОВЕРКА ANDROID TV").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(0.8)
                    Text(model.tvInspectionStatus.isEmpty ? "Ожидание чтения данных" : model.tvInspectionStatus).font(.system(size: 10, weight: .semibold)).foregroundStyle(confirmedTV ? mint : .orange)
                }
                Spacer()
                Button { model.inspectAndroidTV(deviceID: device.id) } label: { Label("Проверить", systemImage: "arrow.clockwise") }.buttonStyle(.bordered).disabled(model.isBusy || model.tvInspectionLoading)
            }
            if model.tvInspectionLoading { ProgressView("Безопасное чтение характеристик…").tint(mint).font(.system(size: 10)) }
            if !props.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    deviceFact("Производитель / модель", "\(props["ro.product.manufacturer"] ?? "—") / \(props["ro.product.model"] ?? device.model)")
                    deviceFact("Codename", props["ro.product.device"] ?? "—")
                    deviceFact("Android / API", "\(props["ro.build.version.release"] ?? "—") / \(api.map(String.init) ?? "—")")
                    deviceFact("Архитектура", props["ro.product.cpu.abilist"] ?? props["ro.product.cpu.abi"] ?? "—")
                    deviceFact("Экран", model.tvDisplaySize)
                    deviceFact("Загрузчик", props["ro.boot.flash.locked"] == "1" ? "заблокирован" : (props["ro.boot.flash.locked"] == "0" ? "разблокирован" : "неизвестно"))
                }
                deviceFact("Память · текущий снимок, не оптимизатор", model.tvMemorySummary)
                deviceFact("Хранилище /data", model.tvStorageSummary)
                if !model.tvInspectionSignals.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ПРИЗНАКИ КЛАССИФИКАЦИИ").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
                        ForEach(model.tvInspectionSignals, id: \.self) { Text("• \($0)").font(.system(size: 9)).foregroundStyle(.white.opacity(0.6)) }
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            if !tvCandidate && cleanYourTVManualOverrideDeviceID != device.id {
                Button { cleanYourTVManualOverrideDeviceID = device.id } label: {
                    Label("Показать CleanYourTV без проверки модели", systemImage: "sparkles.tv")
                }
                .buttonStyle(.bordered)
                .help("Используйте, если это Android TV, но система не сообщила TV-признаки.")
            }

            if tvCandidate || cleanYourTVManualOverrideDeviceID == device.id {
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                HStack(alignment: .top, spacing: 10) {
                    if let iconURL = Bundle.module.url(forResource: "CleanYourTV-icon", withExtension: "jpg"),
                       let appIcon = NSImage(contentsOf: iconURL) {
                        Image(nsImage: appIcon).resizable().interpolation(.high).scaledToFit().frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        Image(systemName: "sparkles.tv").font(.system(size: 17)).foregroundStyle(mint).frame(width: 32, height: 32).background(mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("CleanYourTV").font(.system(size: 12, weight: .bold))
                        Text(model.cleanYourTVInstalled ? "Установлено · \(model.cleanYourTVVersion.isEmpty ? "версия не определена" : model.cleanYourTVVersion)" : "Не установлено · пакет com.gathin.tvhome")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(model.cleanYourTVInstalled ? mint : .white.opacity(0.55))
                    }
                    Spacer()
                    externalLink("Официальный проект", url: "https://github.com/Gathin23/cleanyourtv")
                }
                if let apk = model.cleanYourTVAPKReady {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(mint)
                        Text("Встроено в ADBOLT · версия \(apk.version) · APK проверен по SHA‑256")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                    }
                    HStack(spacing: 7) {
                        Label("Дизайн и иконки CleanYourTV входят в APK", systemImage: "paintpalette.fill")
                        Spacer(minLength: 4)
                        Text("min Android 8").font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
                    }.font(.system(size: 8)).foregroundStyle(.white.opacity(0.55))
                    HStack(spacing: 8) {
                        Button { requestCleanYourTVInstall(apk, device: device) } label: {
                            Label(model.cleanYourTVInstalled ? "Переустановить в один шаг" : "Установить из ADBOLT", systemImage: "square.and.arrow.down")
                        }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg)
                            .disabled(model.isBusy || (apk.minSDK != nil && api != nil && apk.minSDK! > api!))
                        externalLink("Исходники", url: "https://github.com/Gathin23/cleanyourtv/tree/v3.6.0")
                    }
                    Text("Проверка совместимости модели не требуется. ADBOLT сверяет минимальную версию Android и SHA‑256; окончательное решение об установке принимает Android.")
                        .font(.system(size: 8)).foregroundStyle(.white.opacity(0.43)).fixedSize(horizontal: false, vertical: true)
                    Text("Сборка из исходников v3.6.0 · подпись локальная Android Debug, не подпись издателя. Обновить поверх приложения с другой подписью Android не позволит; текущая версия не удаляется.")
                        .font(.system(size: 8)).foregroundStyle(.white.opacity(0.43)).fixedSize(horizontal: false, vertical: true)
                    Text("Автор проекта: \(apk.author) · источник и пакет проверены \(apk.verifiedAt)")
                        .font(.system(size: 8)).foregroundStyle(.white.opacity(0.4))
                    Text("SHA‑256: \(apk.fileSHA256)").font(.system(size: 7, design: .monospaced)).foregroundStyle(.white.opacity(0.3)).textSelection(.enabled)
                    if let minSDK = apk.minSDK, let api, minSDK > api { Text("Устройство API \(api), требуется API \(minSDK). Установка заблокирована.").font(.system(size: 9)).foregroundStyle(.orange) }
                } else {
                    Label("Встроенный APK отсутствует или не прошёл проверку целостности. Установка недоступна.", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 9)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    externalLink("Официальный проект", url: "https://github.com/Gathin23/cleanyourtv")
                }
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                VStack(alignment: .leading, spacing: 7) {
                    Text("ОБНОВЛЕНИЯ УСТРОЙСТВА").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.55))
                    Text("ADB не подтверждает наличие доступных OTA или обновлений системных компонентов. Откройте штатную страницу обновлений; установка остаётся под вашим контролем.")
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                    Button { model.openTVSystemUpdates(deviceID: device.id) } label: { Label("Проверить в настройках ТВ", systemImage: "arrow.down.circle") }.buttonStyle(.bordered).disabled(model.isBusy)
                }
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.035, green: 0.08, blue: 0.09), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(mint.opacity(0.22), lineWidth: 1))
    }

    private func statCard(_ title: String, value: String, note: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack { Label(title, systemImage: icon).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(0.8).foregroundStyle(.white.opacity(0.44)); Spacer(); Circle().fill(color.opacity(0.14)).frame(width: 28, height: 28).overlay(Image(systemName: icon).font(.system(size: 12)).foregroundStyle(color)) }
            HStack(alignment: .firstTextBaseline, spacing: 9) { Text(value).font(.system(size: 31, weight: .bold, design: .rounded)); Text(note).font(.system(size: 10)).foregroundStyle(.white.opacity(0.36)) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.055), lineWidth: 1))
    }

    private var emptyDevices: some View {
        VStack(spacing: 14) {
            ZStack { Circle().fill(mint.opacity(0.08)).frame(width: 74, height: 74); Image(systemName: "cable.connector.horizontal").font(.system(size: 27, weight: .light)).foregroundStyle(mint) }
            Text("Пока нет подключённых устройств").font(.system(size: 15, weight: .semibold))
            Text("Подключите телефон кабелем или выполните сопряжение по Wi‑Fi.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.42))
            Button { showConnectionWizard = true } label: { Label("Открыть мастер подключения", systemImage: "point.3.connected.trianglepath.dotted").foregroundStyle(bg).font(.system(size: 11, weight: .bold)).padding(.horizontal, 14).padding(.vertical, 10).background(mint, in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain).padding(.top, 2)
        }.frame(maxWidth: .infinity).padding(.vertical, 32).background(Color.white.opacity(0.028), in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(style: StrokeStyle(lineWidth: 1, dash: [5,5])).foregroundStyle(.white.opacity(0.11)))
    }

    private var deviceList: some View {
        VStack(spacing: 0) {
            ForEach(model.devices) { device in
                Button { selectDevice(device) } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 11).fill(mint.opacity(0.1)).frame(width: 42, height: 42).overlay(Image(systemName: "iphone.gen3").font(.system(size: 19)).foregroundStyle(mint))
                        VStack(alignment: .leading, spacing: 4) { Text(device.model).font(.system(size: 13, weight: .semibold)); Text(device.id).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.38)); if let address = device.wifiAddress { Text("Wi‑Fi: \(address)").font(.system(size: 9, design: .monospaced)).foregroundStyle(mint.opacity(0.72)) } }
                        Spacer()
                        Label(device.transport, systemImage: device.transport == "USB" ? "cable.connector" : "wifi").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 9).padding(.vertical, 6).background(.white.opacity(0.055), in: Capsule())
                        Label(device.stateLabel, systemImage: device.state == "device" ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(device.state == "device" ? mint : .orange)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.28)).padding(.leading, 7)
                    }.padding(13).contentShape(Rectangle()).background(model.selectedID == device.id ? mint.opacity(0.055) : .clear)
                }.buttonStyle(.plain)
                if device.id != model.devices.last?.id { Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.leading, 68) }
            }
        }.background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private func selectDevice(_ device: Device) {
        model.selectedID = device.id
        if device.isOnline && model.tvInspectionDeviceID != device.id {
            model.inspectAndroidTV(deviceID: device.id)
        }
    }

    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ТЕКУЩИЙ СТАТУС").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
            HStack(spacing: 8) { Circle().fill(model.isBusy ? .orange : mint).frame(width: 7, height: 7); Text(model.isBusy ? "Идёт задача" : "Готов к подключению").font(.system(size: 11, weight: .medium)); Spacer(); Text(model.selected?.transport ?? "—").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.45)) }
            Text(model.selected?.model ?? "Устройство не выбрано").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
        }.padding(16).frame(maxWidth: 260, alignment: .leading).background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
    }

    private var transferView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Передача файлов и установка приложений на явно выбранное ADB-устройство.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            HStack(spacing: 16) {
                transferTile(title: "НА УСТРОЙСТВО", icon: "arrow.up.doc", subtitle: "Выберите файл на Mac", action: { pickFile() })
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(mint).font(.system(size: 20, weight: .bold))
                transferTile(title: "С УСТРОЙСТВА", icon: "arrow.down.doc", subtitle: "Скопировать из /sdcard/Download", action: { pullFile() })
            }
            apkInstallCard
            VStack(alignment: .leading, spacing: 10) { Text("ЖУРНАЛ ПЕРЕДАЧИ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4)); terminalOutput }
        }
    }

    private var apkInstallCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "shippingbox.fill").foregroundStyle(mint)
                Text("УСТАНОВКА APK").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.1).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Label(model.selected?.isOnline == true ? "\(model.selected?.model ?? "Android") · подключено" : "Нет подключённого устройства", systemImage: model.selected?.isOnline == true ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.system(size: 9, weight: .medium)).foregroundStyle(model.selected?.isOnline == true ? mint : .orange)
            }
            Text("Выберите APK на Mac. Перед установкой ADBOLT покажет устройство, файл и контрольную сумму; Android сам проверит совместимость и подпись.")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.48)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { chooseAPKForInstallation() } label: { Label(selectedAPKFile == nil ? "Выбрать APK…" : "Выбрать другой…", systemImage: "doc.badge.plus") }
                    .buttonStyle(.bordered).disabled(model.isBusy || model.selected?.isOnline != true)
                if let file = selectedAPKFile {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.url.lastPathComponent).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                        Text("\(file.sizeDescription) · SHA-256 \(file.sha256.prefix(16))…")
                            .font(.system(size: 8, design: .monospaced)).foregroundStyle(.white.opacity(0.4)).textSelection(.enabled)
                    }
                    Spacer(minLength: 4)
                    Button { requestAPKInstall(file) } label: { Label("Установить…", systemImage: "square.and.arrow.down") }
                        .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.isBusy || model.selected?.isOnline != true)
                }
            }
            Toggle("Обновить, если такое приложение уже установлено", isOn: $replaceExistingAPK)
                .font(.system(size: 10)).toggleStyle(.checkbox).disabled(model.isBusy)
            Text(replaceExistingAPK
                 ? "При совпадении package ID ADB заменит приложение без предварительного удаления. Обновление возможно только при совместимой подписи и версии; данные обычно сохраняются."
                 : "Обычная установка не заменяет уже установленное приложение. При конфликте ADB откажет, сохранив текущую версию.")
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.42)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(mint.opacity(0.15), lineWidth: 1))
    }
    private func transferTile(title: String, icon: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(alignment: .leading, spacing: 15) { Image(systemName: icon).font(.system(size: 23)).foregroundStyle(mint); Text(title).font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1); Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)); Spacer(); Text("Выбрать файл  ↗").font(.system(size: 11, weight: .bold)).foregroundStyle(mint) }.padding(18).frame(maxWidth: .infinity, minHeight: 190, alignment: .leading).background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1)) }.buttonStyle(.plain)
    }

    private var commandsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Команды выполняются только на выбранном устройстве. Изменяющие команды требуют подтверждения.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.52))
            HStack(spacing: 9) {
                commandPreset("Сведения", command: "getprop ro.product.model", icon: "info.circle")
                commandPreset("Логи", command: "logcat -d -t 120", icon: "doc.text")
            }
            HStack(spacing: 0) {
                Text("adb shell").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(mint).padding(.horizontal, 14)
                TextField("Введите команду…", text: $command).textFieldStyle(.plain).font(.system(size: 12, design: .monospaced)).onSubmit { submitCommand() }
                Button { submitCommand() } label: { Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(bg).padding(9).background(mint, in: RoundedRectangle(cornerRadius: 7)) }.buttonStyle(.plain).padding(7)
            }.background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.08), lineWidth: 1))
            terminalOutput
        }
    }

    private func commandPreset(_ title: String, command: String, icon: String) -> some View {
        Button { requestCommand(command, title: title) } label: {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .semibold)).padding(11)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9)).foregroundStyle(.white.opacity(0.8))
        }.buttonStyle(.plain)
    }

    private var maintenanceView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Обслуживание без «магических» RAM-очистителей и рискованных твик-паков.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.52))
            HStack(spacing: 14) {
                maintenanceCard("Перезапустить ADB", detail: "Перезапуск локального ADB сервера", icon: "arrow.clockwise", action: { model.restartADBServer() })
                maintenanceCard("Хранилище Android", detail: "Открыть штатные средства проверки и очистки", icon: "internaldrive", action: { openAndroidStorageSettings() })
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("КЕШ ПРИЛОЖЕНИЙ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4)); Spacer(); Button("Загрузить список") { if let id = model.selectedID { model.loadCacheTargets(device: id) } }.buttonStyle(.bordered).disabled(model.selectedID == nil || model.isBusy) }
                Text("Выберите приложение и откройте его системную страницу, чтобы очистить только кеш. Прямая очистка доступна лишь приложениям, разрешающим ADB run-as; данные приложения не затрагиваются.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                if !model.cacheTargets.isEmpty { TextField("Поиск по названию или package ID", text: $model.packageFilter).textFieldStyle(.roundedBorder).frame(maxWidth: 420) }
                if model.cacheTargets.isEmpty { emptyState("Список ещё не загружен.") }
                else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: 4) { ForEach(model.cacheTargets) { target in
                        let info = appPresentation(target.id)
                        if model.packageFilter.isEmpty || target.id.localizedCaseInsensitiveContains(model.packageFilter) || info.russianName.localizedCaseInsensitiveContains(model.packageFilter) || info.description.localizedCaseInsensitiveContains(model.packageFilter) {
                        HStack(spacing: 9) {
                            Toggle("", isOn: Binding(get: { model.selectedCachePackages.contains(target.id) }, set: { value in if value { model.selectedCachePackages.insert(target.id) } else { model.selectedCachePackages.remove(target.id) } })).labelsHidden().toggleStyle(.checkbox)
                            appSymbol(target.id)
                            appSummary(target.id, status: packageStatus(target.id), compact: true)
                            Spacer(minLength: 0)
                        }.padding(6)
                        }
                    } }.padding(8) }.frame(maxHeight: 245).background(.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 9))
                    HStack {
                        Button("Открыть настройки выбранного") { openSelectedAppSettings() }.buttonStyle(.bordered).disabled(model.selectedCachePackages.count != 1 || model.isBusy)
                        Button("Проверить доступный кеш") { if let id = model.selectedID { model.inspectSelectedCache(device: id) } }.buttonStyle(.bordered).disabled(model.selectedCachePackages.isEmpty || model.isBusy)
                        Button("Очистить доступный кеш…") { requestClearCache() }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.selectedCachePackages.isEmpty || model.isBusy)
                    }
                }
            }.padding(15).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            animationSettingsCard
            Text("ДИАГНОСТИЧЕСКИЕ ЛАЙФХАКИ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                diagnosticAction("Состояние батареи", command: "dumpsys battery", detail: "Уровень, температура и состояние зарядки", icon: "battery.100")
                diagnosticAction("Свободное место", command: "df -h /data", detail: "Свободное и занятое место в /data", icon: "internaldrive")
                diagnosticAction("Текущий профиль", command: "am get-current-user", detail: "ID Android-пользователя, активного сейчас", icon: "person.crop.circle")
                diagnosticAction("Активность экрана", command: "dumpsys power", detail: "Состояние питания и дисплея", icon: "display")
            }
            infoBanner(icon: "memorychip", title: "RAM не нужно чистить вручную", text: "Android сам управляет памятью. Принудительное завершение процессов не ускоряет устройство и может замедлить повторный запуск приложений.", tint: .cyan)
            infoBanner(icon: "sparkles", title: "Без обещаний ускорения", text: "Доступное действие меняет только длительность анимаций интерфейса. Оно может сделать переходы короче, но не ускоряет процессор, запуск приложений или передачу файлов.", tint: .cyan)
            infoBanner(icon: "trash.slash", title: "Пакеты управляются отдельно для профиля", text: "Команда ADB обычно скрывает пакет только для пользователя и не удаляет системный образ. В разделе «Приложения» можно отдельно просмотреть пакеты и восстановить их.", tint: .orange)
            terminalOutput
        }
    }

    private var animationSettingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("АНИМАЦИИ ИНТЕРФЕЙСА").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.1).foregroundStyle(.white.opacity(0.48))
                Spacer()
                Text(model.selected?.isOnline == true ? (model.selected?.model ?? "Android") : "Нет выбранного устройства")
                    .font(.system(size: 9)).foregroundStyle(model.selected?.isOnline == true ? mint : .orange)
            }
            Text("Сократить три системные анимации до 0,5×. Изменение затрагивает только визуальные переходы; исходные значения сохраняются в памяти приложения для возврата.")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.48)).fixedSize(horizontal: false, vertical: true)
            if !model.animationSettingsSnapshot.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(["window_animation_scale", "transition_animation_scale", "animator_duration_scale"], id: \.self) { key in
                        Text("\(key): \(model.animationSettingsSnapshot[key] ?? "не прочитано")")
                            .font(.system(size: 8, design: .monospaced)).foregroundStyle(.white.opacity(0.38))
                    }
                }
            }
            Text(model.animationSettingsStatus).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Считать исходные настройки") {
                    if let device = model.selected, device.isOnline { model.inspectAnimationSettings(deviceID: device.id) }
                }.buttonStyle(.bordered).disabled(model.selected?.isOnline != true || model.isBusy)
                Button("Установить 0,5×…") { requestAnimationChange(restore: false) }
                    .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg)
                    .disabled(model.animationSettingsDeviceID != model.selectedID || model.animationSettingsSnapshot.count != 3 || model.isBusy)
                Button("Вернуть исходные…") { requestAnimationChange(restore: true) }
                    .buttonStyle(.bordered)
                    .disabled(model.animationSettingsDeviceID != model.selectedID || model.animationSettingsSnapshot.count != 3 || model.isBusy)
            }
        }
        .padding(15).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private var firmwareView: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 15) { ZStack { RoundedRectangle(cornerRadius: 13).fill(mint.opacity(0.13)); Image(systemName: "square.stack.3d.up").font(.system(size: 24)).foregroundStyle(mint) }.frame(width: 54, height: 54); VStack(alignment: .leading, spacing: 4) { Text("Совместимость на кастомы").font(.system(size: 18, weight: .bold)); Text("Сверка codename с каталогами разработчиков").font(.system(size: 11)).foregroundStyle(.white.opacity(0.48)) }; Spacer(); Text("ТОЧНАЯ МОДЕЛЬ").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(mint).padding(8).background(mint.opacity(0.1), in: Capsule()) }
            if model.selectedID == nil { emptyState("Подключите устройство для проверки совместимости.") }
            else {
                let props = model.deviceProperties
                HStack(spacing: 10) {
                    Button { model.inspectDevice() } label: { Label("Считать параметры устройства", systemImage: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).padding(11).background(mint, in: RoundedRectangle(cornerRadius: 9)).foregroundStyle(bg) }.buttonStyle(.plain)
                    Button { model.checkFirmware(codename: props["ro.product.device"] ?? "", deviceModel: props["ro.product.model"] ?? "", manufacturer: props["ro.product.manufacturer"] ?? "") } label: { Label("Проверить онлайн", systemImage: "network").font(.system(size: 11, weight: .semibold)).padding(11).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9)).foregroundStyle(mint) }.buttonStyle(.plain).disabled(props["ro.product.device"] == nil)
                    Text("\(props["ro.product.manufacturer"] ?? "производитель —") • \(props["ro.product.model"] ?? model.selected?.model ?? "модель —") • codename \(props["ro.product.device"] ?? "—")").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
                }
                HStack(spacing: 8) {
                    deviceFact("Android/API", "\(props["ro.build.version.release"] ?? "—") / \(props["ro.build.version.sdk"] ?? "—")")
                    deviceFact("ABI", props["ro.product.cpu.abi"] ?? props["ro.product.cpu.abilist"] ?? "—")
                    deviceFact("Bootloader", props["ro.boot.flash.locked"] == "1" ? "заблокирован" : (props["ro.boot.flash.locked"] == "0" ? "разблокирован" : "неизвестно"))
                }
                let device = model.deviceProperties["ro.product.device"] ?? ""
                if !model.firmwareCheckStatus.isEmpty { Text(model.firmwareCheckStatus).font(.system(size: 10)).foregroundStyle(.white.opacity(0.48)).fixedSize(horizontal: false, vertical: true) }
                if model.firmwareMatches.isEmpty { infoBanner(icon: "questionmark.shield", title: "Совместимость не подтверждена", text: device.isEmpty ? "Считайте сведения с подключённого устройства. Совместимость сверяется с текущими официальными каталогами по codename и точному номеру модели." : "Для codename «\(device)» нет подтверждённой device-specific записи. Не прошивайте по похожей модели; проверьте точный вариант устройства.", tint: .orange) }
                ForEach(model.firmwareMatches) { option in firmwareCard(option) }
                HStack(spacing: 10) { externalLink("LineageOS устройства", url: "https://wiki.lineageos.org/devices/"); externalLink("CalyxOS устройства", url: "https://calyxos.org/install/devices/"); externalLink("Platform Tools", url: "https://developer.android.com/tools/releases/platform-tools") }
                infoBanner(icon: "exclamationmark.triangle", title: "Прошивка не запускается из приложения", text: "Сверьте точный codename, вариант модели, версию загрузчика и инструкцию разработчика. Разблокировка загрузчика обычно стирает данные. Скачивание и прошивка выполняются только вами через официальные инструкции.", tint: .orange)
            }
        }
    }

    private func firmwareCard(_ item: FirmwareOption) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(item.id).font(.system(size: 15, weight: .bold)); Spacer(); Text(item.status.uppercased()).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(mint).padding(7).background(mint.opacity(0.1), in: Capsule()) }
            Text(item.description).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
            Text("Требования: \(item.requirements)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.48))
            HStack(spacing: 9) { externalLink("Проект", url: item.official.absoluteString); externalLink("Инструкция для codename", url: item.guide.absoluteString); externalLink("Platform Tools", url: item.tool.absoluteString) }
            Text("Источник: \(item.source). Сверено \(item.checkedAt.formatted(date: .abbreviated, time: .shortened)).").font(.system(size: 9)).foregroundStyle(.white.opacity(0.34))
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private func emptyState(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10)) }
    private func deviceFact(_ title: String, _ value: String) -> some View { VStack(alignment: .leading, spacing: 4) { Text(title.uppercased()).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.36)); Text(value).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.72)) }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8)) }

    private var packagesView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Скрытие пакета действует только для выбранного профиля и не удаляет APK из системного раздела. Освобождение места не гарантируется. Критичные пакеты будут заблокированы.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.56))
            HStack(spacing: 10) {
                Picker("Профиль", selection: $model.currentUser) { ForEach(model.users) { user in Text("\(user.name) (\(user.id))").tag(user.id) } }.frame(width: 240)
                TextField("Фильтр package ID", text: $model.packageFilter).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                Button { if let id = model.selectedID { model.output = "Сканирование пакетов профиля \(model.currentUser)…"; model.loadUsersAndPackages(device: id) } } label: { Label("Сканировать", systemImage: "arrow.clockwise") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.selectedID == nil || model.isBusy)
                Button { exportPackages() } label: { Label("Сохранить список", systemImage: "square.and.arrow.down") }.buttonStyle(.bordered).disabled(model.packages.isEmpty)
            }
            if !model.packageLoadError.isEmpty { infoBanner(icon: "lock.fill", title: "Профиль недоступен через ADB", text: "Производитель запретил shell-доступ к пакетам этого пользователя. Переключитесь на профиль владельца или используйте настройки самого телефона. ADBOLT не пытался обходить ограничение.", tint: .orange) }
            else if model.packages.isEmpty { emptyState("Список пакетов не загружен. Выберите устройство и нажмите «Сканировать».") }
            else {
                Text("\(model.packages.count) пакетов • системных \(model.systemPackages.count) • приложений пользователя \(model.packages.count - model.systemPackages.intersection(model.packages).count) • отключённых \(model.disabledPackages.count) • профиль \(model.currentUser)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.4))
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.packages.filter { package in
                            let info = appPresentation(package)
                            return model.packageFilter.isEmpty || package.localizedCaseInsensitiveContains(model.packageFilter) || info.russianName.localizedCaseInsensitiveContains(model.packageFilter) || info.description.localizedCaseInsensitiveContains(model.packageFilter)
                        }, id: \.self) { package in
                            packageRow(package)
                        }
                    }
                }.frame(minHeight: 280, maxHeight: 500).padding(10).background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 8) { Circle().fill(model.isBusy ? .orange : mint).frame(width: 6, height: 6); Text(model.isBusy ? model.progress : model.output).font(.system(size: 9, design: .monospaced)).foregroundStyle(.white.opacity(0.43)).lineLimit(2) }
        }
        .onChange(of: model.currentUser) { _ in if let id = model.selectedID { model.loadUsersAndPackages(device: id) } }
    }

    private var bootloaderView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Управление использует Android Platform Tools fastboot. Телефон должен находиться в bootloader/fastboot и быть подключён по USB.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            infoBanner(icon: "exclamationmark.triangle.fill", title: "Обе операции стирают данные", text: "Переходы LOCKED ↔ UNLOCKED штатно сопровождаются wipe пользовательских разделов. Сначала сделайте резервную копию. Разблокировка ослабляет Verified Boot; блокировка неподходящей прошивки может привести к невозможности загрузки.", tint: .orange)
            HStack(spacing: 10) {
                Button { requestRebootToBootloader() } label: { Label("Перейти в bootloader", systemImage: "arrow.down.to.line") }.buttonStyle(.bordered)
                Button { model.scanFastbootDevices() } label: { Label("Найти fastboot устройства", systemImage: "arrow.clockwise") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.isBusy)
            }
            if model.fastbootDevices.isEmpty { emptyState("Fastboot-устройство пока не обнаружено. Переведите телефон в bootloader и нажмите «Найти fastboot устройства».") }
            else {
                ForEach(model.fastbootDevices) { device in
                    HStack(spacing: 12) {
                        Image(systemName: "cable.connector").foregroundStyle(mint)
                        VStack(alignment: .leading, spacing: 3) { Text("Fastboot подключён").font(.system(size: 12, weight: .semibold)); Text("serial: \(device.id)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.5)) }
                        Spacer()
                        Button("Разблокировать…") { loaderConfirm = LoaderConfirmation(serial: device.id, unlock: true) }.buttonStyle(.bordered).tint(.orange)
                        Button("Заблокировать…") { loaderConfirm = LoaderConfirmation(serial: device.id, unlock: false) }.buttonStyle(.bordered).tint(.red)
                    }.padding(13).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("РЕЗЕРВНАЯ КОПИЯ РАЗДЕЛОВ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
                Text("Создайте снимок поддерживаемых разделов перед разблокировкой и, если телефон остаётся доступен для чтения, повторите после неё. Считывание зависит от fastboot/OEM; заблокированный загрузчик обычно ограничивает чтение. Шифрованные данные userdata здесь не сохраняются, а разблокировка их стирает.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.48))
                VStack(alignment: .leading, spacing: 7) {
                    Text("ВАЖНЫЕ РАЗДЕЛЫ").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(mint.opacity(0.75))
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                    ForEach(BackupPartition.available.filter(\.important)) { partition in
                        Toggle("\(partition.title) (\(partition.id))", isOn: Binding(get: { model.selectedBackupPartitions.contains(partition.id) }, set: { value in if value { model.selectedBackupPartitions.insert(partition.id) } else { model.selectedBackupPartitions.remove(partition.id) } })).font(.system(size: 9)).toggleStyle(.checkbox)
                    }
                    }
                    Text("ДОПОЛНИТЕЛЬНЫЕ РАЗДЕЛЫ").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.4)).padding(.top, 3)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                    ForEach(BackupPartition.available.filter { !$0.important }) { partition in
                        Toggle("\(partition.title) (\(partition.id))", isOn: Binding(get: { model.selectedBackupPartitions.contains(partition.id) }, set: { value in if value { model.selectedBackupPartitions.insert(partition.id) } else { model.selectedBackupPartitions.remove(partition.id) } })).font(.system(size: 9)).toggleStyle(.checkbox)
                    }
                    }
                }
                Button { chooseBackupDirectory() } label: { Label("Сохранить выбранные разделы на Mac…", systemImage: "externaldrive.badge.plus") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.fastbootDevices.isEmpty || model.selectedBackupPartitions.isEmpty || model.isBusy)
                Text("Инструмент использует только fastboot fetch (чтение). Неподдерживаемые разделы будут пропущены с причиной. Системные «неважные» разделы выбирайте отдельно; ADBOLT не делает полный дамп и не прошивает устройство.").font(.system(size: 9)).foregroundStyle(.white.opacity(0.38))
            }.padding(14).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 8) {
                Text("КОМАНДЫ И ПОСЛЕДСТВИЯ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
                Label("fastboot -s SERIAL flashing unlock — открывает разрешение на прошивку; данные стираются.", systemImage: "lock.open").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.65))
                Label("fastboot -s SERIAL flashing lock — возвращает проверку подписей; данные стираются.", systemImage: "lock.fill").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.65))
                Text("Команда и точный serial требуют ввода подтверждающей фразы в ADBOLT, затем подтверждения на экране телефона. OEM может не поддерживать разблокировку или использовать собственные ограничения.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.42))
            }.padding(14).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            terminalOutput
        }
    }

    private func loaderConfirmationSheet(_ request: LoaderConfirmation) -> some View {
        let verb = request.unlock ? "разблокировать" : "заблокировать"
        let phrase = "\(request.unlock ? "UNLOCK" : "LOCK") \(request.serial)"
        return VStack(alignment: .leading, spacing: 13) {
            Text("Подтвердите: \(verb) загрузчик").font(.system(size: 17, weight: .bold))
            Text("Устройство fastboot: \(request.serial)").font(.system(size: 11, design: .monospaced))
            Text("\(request.unlock ? "Разблокировка стирает пользовательские данные и ослабляет проверку загрузки." : "Блокировка стирает пользовательские данные. Если установленная система/ключи не подходят, телефон может отказаться загружаться.") \(request.unlock ? "Продолжайте только после резервного копирования и проверки поддержки OEM unlock." : "Продолжайте только после проверки device-specific инструкции, что текущую установленную ОС можно безопасно relock.")").font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Text("Чтобы продолжить, введите точно: \(phrase)").font(.system(size: 10, weight: .semibold, design: .monospaced))
            TextField("Фраза подтверждения", text: $loaderTypedConfirmation).textFieldStyle(.roundedBorder)
            HStack { Spacer(); Button("Отмена") { loaderTypedConfirmation = ""; loaderConfirm = nil }; Button("Запустить fastboot…") { loaderTypedConfirmation = ""; loaderConfirm = nil; model.changeBootloader(serial: request.serial, unlock: request.unlock) }.keyboardShortcut(.defaultAction).disabled(loaderTypedConfirmation != phrase || model.isBusy) }
        }.padding(22).frame(width: 520).background(bg)
    }

    private func requestRebootToBootloader() {
        guard let device = model.selected, device.isOnline else { model.output = "Для этого действия выберите подключённое ADB устройство."; return }
        confirmAction = PendingAction(title: "Перезагрузить в bootloader?", message: "Устройство: \(device.model), serial \(device.id). Это только вход в режим загрузчика; команда не разблокирует его и не стирает данные.", run: { model.perform(["reboot", "bootloader"], device: device.id, label: "Переход в bootloader") })
    }

    private func packageRow(_ package: String) -> some View {
        let blocked = isCriticalPackage(package)
        return HStack(spacing: 10) {
            appSymbol(package)
            appSummary(package, status: blocked ? "Системно важный пакет — действие заблокировано" : "\(appKind(package)) • \(packageStatus(package)) • APK остаётся в системном разделе", compact: false)
            Spacer()
            Button("Скрыть для профиля…") { requestPackageAction(package, action: .hide) }.buttonStyle(.bordered).disabled(blocked)
            Button("Восстановить…") { requestPackageAction(package, action: .restore) }.buttonStyle(.bordered).disabled(blocked)
        }.padding(8).background(.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
    }
    private func packageStatus(_ package: String) -> String {
        if model.disabledPackages.contains(package) { return "Отключён для профиля \(model.currentUser)" }
        if model.installedPackages.contains(package) { return "Доступен в профиле \(model.currentUser)" }
        return "Не установлен для профиля \(model.currentUser) (system image может сохранять APK)"
    }

    private func appSymbol(_ package: String) -> some View {
        let info = appPresentation(package)
        return Image(systemName: info.symbol).font(.system(size: 18)).foregroundStyle(info.verified ? mint : .white.opacity(0.34)).frame(width: 36, height: 36).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }

    private func appSummary(_ package: String, status: String, compact: Bool) -> some View {
        let info = appPresentation(package)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(info.russianName).font(.system(size: compact ? 10 : 11, weight: .semibold))
                if !info.verified { Text("нет в каталоге").font(.system(size: 8)).foregroundStyle(.orange.opacity(0.8)) }
            }
            Text(info.description).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            Text("\(package) • \(status)").font(.system(size: 8, design: .monospaced)).foregroundStyle(.white.opacity(0.34)).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func appPresentation(_ package: String) -> AppPresentation {
        Self.knownApplications[package] ?? AppPresentation(russianName: "Название не определено", description: "Для этого package ID пока нет проверенной подписи в локальном каталоге.", symbol: "app.dashed", verified: false)
    }

    private func appKind(_ package: String) -> String {
        let type = model.systemPackages.contains(package) ? "системное" : "пользовательское"
        if model.disabledPackages.contains(package) { return "Отключено • \(type)" }
        if !model.installedPackages.contains(package) { return "Не установлено в профиле" }
        return type == "системное" ? "Системное приложение" : "Приложение пользователя"
    }

    private static let knownApplications: [String: AppPresentation] = [
        "android": .init(russianName: "Система Android", description: "Базовый пакет операционной системы Android.", symbol: "cpu", verified: true),
        "android.auto_generated_rro_product__": .init(russianName: "Ресурсы продукта Android", description: "Системное наложение ресурсов конфигурации устройства.", symbol: "square.stack.3d.up", verified: true),
        "android.auto_generated_rro_vendor__": .init(russianName: "Ресурсы производителя Android", description: "Системное наложение ресурсов производителя устройства.", symbol: "square.stack.3d.up", verified: true),
        "android.autoinstalls.config.samsung": .init(russianName: "Конфигурация приложений Samsung", description: "Конфигурация предустановки приложений Samsung.", symbol: "slider.horizontal.3", verified: true),
        "com.android.apps.tag": .init(russianName: "Теги NFC", description: "Системный компонент чтения и записи NFC-тегов.", symbol: "wave.3.right", verified: true),
        "com.android.appsearch.aiseal.config": .init(russianName: "Конфигурация поиска Android", description: "Системные ресурсы поиска приложений Android.", symbol: "magnifyingglass", verified: true),
        "com.android.avatarpicker": .init(russianName: "Выбор изображения профиля", description: "Системный экран выбора аватара пользователя.", symbol: "person.crop.circle", verified: true),
        "com.android.backupconfirm": .init(russianName: "Подтверждение резервного копирования", description: "Системное подтверждение операции резервного копирования.", symbol: "externaldrive", verified: true),
        "com.android.bips": .init(russianName: "Служба печати Android", description: "Системная служба печати и поиска принтеров.", symbol: "printer", verified: true),
        "com.android.bookmarkprovider": .init(russianName: "Закладки Android", description: "Системный поставщик закладок браузера.", symbol: "bookmark", verified: true),
        "com.android.calllogbackup": .init(russianName: "Резервная копия журнала звонков", description: "Системный компонент резервного копирования журнала вызовов.", symbol: "phone.arrow.up.right", verified: true),
        "com.android.camera2": .init(russianName: "Камера Android", description: "Стандартное приложение камеры Android.", symbol: "camera", verified: true),
        "com.android.carrierconfig": .init(russianName: "Настройки оператора связи", description: "Параметры мобильной сети и оператора.", symbol: "antenna.radiowaves.left.and.right", verified: true),
        "com.android.carrierdefaultapp": .init(russianName: "Служба оператора связи", description: "Системный компонент функций оператора мобильной связи.", symbol: "simcard", verified: true),
        "com.android.companiondevicemanager": .init(russianName: "Подключение устройств-компаньонов", description: "Системное сопряжение часов и других устройств-компаньонов.", symbol: "point.3.connected.trianglepath.dotted", verified: true),
        "com.android.credentialmanager": .init(russianName: "Менеджер учётных данных", description: "Системный выбор паролей и ключей доступа.", symbol: "key.horizontal", verified: true),
        "com.android.dreams.basic": .init(russianName: "Заставка Android", description: "Системная заставка для режима ожидания.", symbol: "sparkles", verified: true),
        "com.android.externalstorage": .init(russianName: "Внешнее хранилище Android", description: "Системный доступ приложений к общим файлам устройства.", symbol: "externaldrive", verified: true),
        "com.android.hotspot2.osulogin": .init(russianName: "Вход в сеть Passpoint", description: "Системный вход в совместимые Wi‑Fi-сети Passpoint.", symbol: "wifi", verified: true),
        "com.android.htmlviewer": .init(russianName: "Просмотр HTML", description: "Системный просмотрщик HTML-документов.", symbol: "chevron.left.forwardslash.chevron.right", verified: true),
        "com.android.inputdevices": .init(russianName: "Устройства ввода Android", description: "Системная поддержка клавиатур, мышей и других устройств ввода.", symbol: "keyboard", verified: true),
        "com.android.inputmethod.latin": .init(russianName: "Клавиатура Android", description: "Стандартная экранная клавиатура AOSP.", symbol: "keyboard", verified: true),
        "com.android.keychain": .init(russianName: "Хранилище сертификатов Android", description: "Системное управление сертификатами и ключами.", symbol: "key.horizontal", verified: true),
        "com.android.location.fused": .init(russianName: "Служба геолокации Android", description: "Системный поставщик данных о местоположении.", symbol: "location", verified: true),
        "com.android.managedprovisioning": .init(russianName: "Настройка рабочего профиля", description: "Системная настройка управляемых профилей устройства.", symbol: "person.2.badge.gearshape", verified: true),
        "com.android.mms.service": .init(russianName: "Служба MMS", description: "Системная отправка и получение мультимедийных сообщений.", symbol: "message", verified: true),
        "com.android.nfc": .init(russianName: "Служба NFC", description: "Системное управление бесконтактной связью NFC.", symbol: "wave.3.right", verified: true),
        "com.android.pacprocessor": .init(russianName: "Настройка прокси-сервера", description: "Системная обработка конфигураций сетевого прокси.", symbol: "network", verified: true),
        "com.android.permissioncontroller": .init(russianName: "Разрешения Android", description: "Системное управление разрешениями приложений.", symbol: "hand.raised", verified: true),
        "com.android.printspooler": .init(russianName: "Очередь печати Android", description: "Системная очередь заданий печати.", symbol: "printer", verified: true),
        "com.android.providers.blockednumber": .init(russianName: "Заблокированные номера", description: "Системное хранилище списка заблокированных номеров.", symbol: "phone.down", verified: true),
        "com.android.providers.calendar": .init(russianName: "Хранилище календаря Android", description: "Системные данные календарей и событий.", symbol: "calendar", verified: true),
        "com.android.providers.contacts": .init(russianName: "Хранилище контактов Android", description: "Системные данные контактов и адресных книг.", symbol: "person.crop.rectangle.stack", verified: true),
        "com.android.providers.partnerbookmarks": .init(russianName: "Закладки партнёров Android", description: "Системный источник предустановленных закладок.", symbol: "bookmark", verified: true),
        "com.android.providers.settings": .init(russianName: "Хранилище настроек Android", description: "Системное хранилище параметров устройства.", symbol: "gearshape", verified: true),
        "com.android.providers.telephony": .init(russianName: "Хранилище телефонии Android", description: "Системные данные SMS, MMS и мобильной сети.", symbol: "simcard", verified: true),
        "com.android.providers.userdictionary": .init(russianName: "Пользовательский словарь Android", description: "Системный словарь пользовательских слов для клавиатуры.", symbol: "text.book.closed", verified: true),
        "com.android.server.telecom": .init(russianName: "Служба телефонных вызовов", description: "Системное управление звонками и аудиомаршрутизацией.", symbol: "phone", verified: true),
        "com.android.sharedstoragebackup": .init(russianName: "Резервное копирование файлов", description: "Системный компонент резервного копирования общих файлов.", symbol: "externaldrive", verified: true),
        "com.android.soundrecorder": .init(russianName: "Диктофон Android", description: "Стандартная запись звука Android.", symbol: "waveform", verified: true),
        "com.android.stk": .init(russianName: "Служба SIM Toolkit", description: "Системный интерфейс сервисов SIM-карты.", symbol: "simcard", verified: true),
        "com.android.storagemanager": .init(russianName: "Управление хранилищем Android", description: "Системные сведения о занятом и свободном месте.", symbol: "internaldrive", verified: true),
        "com.android.vpndialogs": .init(russianName: "Диалоги VPN Android", description: "Системные запросы разрешений для VPN-подключений.", symbol: "lock.shield", verified: true),
        "com.google.android.documentsui": .init(russianName: "Файлы Android", description: "Системный выбор файлов и папок.", symbol: "folder", verified: true),
        "com.google.android.feedback": .init(russianName: "Отправка отзывов Google", description: "Системный компонент отправки отзывов и отчётов Google.", symbol: "bubble.left", verified: true),
        "com.google.android.googlequicksearchbox": .init(russianName: "Поиск Google", description: "Поиск Google и голосовой помощник.", symbol: "magnifyingglass", verified: true),
        "com.google.android.inputmethod.latin": .init(russianName: "Gboard", description: "Экранная клавиатура Google.", symbol: "keyboard", verified: true),
        "com.google.android.packageinstaller": .init(russianName: "Установщик приложений Android", description: "Системный интерфейс установки APK и управления пакетами.", symbol: "square.and.arrow.down", verified: true),
        "com.google.android.tts": .init(russianName: "Синтез речи Google", description: "Системный синтез речи для чтения текста вслух.", symbol: "speaker.wave.2", verified: true),
        "com.google.android.webview": .init(russianName: "Android System WebView", description: "Системный компонент показа веб-страниц внутри приложений.", symbol: "globe", verified: true),
        "com.google.android.apps.messaging": .init(russianName: "Сообщения Google", description: "Приложение SMS и RCS-сообщений Google.", symbol: "message", verified: true),
        "com.google.android.apps.photos": .init(russianName: "Google Фото", description: "Просмотр и управление фотографиями и видео.", symbol: "photo", verified: true),
        "com.google.android.apps.tachyon": .init(russianName: "Google Meet", description: "Видеозвонки и встречи Google Meet.", symbol: "video", verified: true),
        "com.google.android.apps.wellbeing": .init(russianName: "Цифровое благополучие", description: "Экранное время, режимы фокусировки и сна.", symbol: "hourglass", verified: true),
        "com.google.android.apps.youtube.music": .init(russianName: "YouTube Music", description: "Музыка и подкасты YouTube.", symbol: "music.note", verified: true),
        "com.google.android.dialer": .init(russianName: "Телефон Google", description: "Телефонные вызовы и журнал звонков Google.", symbol: "phone", verified: true),
        "com.google.android.syncadapters.contacts": .init(russianName: "Синхронизация контактов Google", description: "Синхронизация адресной книги с аккаунтом Google.", symbol: "person.crop.rectangle.stack", verified: true),
        "com.google.android.syncadapters.calendar": .init(russianName: "Синхронизация календаря Google", description: "Синхронизация календарей с аккаунтом Google.", symbol: "calendar", verified: true),
        "com.samsung.android.app.reminder": .init(russianName: "Напоминания Samsung", description: "Создание списков дел и напоминаний.", symbol: "checklist", verified: true),
        "com.samsung.android.app.routines": .init(russianName: "Сценарии Bixby", description: "Автоматизация действий по времени и условиям.", symbol: "arrow.trianglehead.2.clockwise.rotate.90", verified: true),
        "com.samsung.android.app.sharelive": .init(russianName: "Quick Share", description: "Передача файлов поблизости на совместимые устройства.", symbol: "square.and.arrow.up", verified: true),
        "com.samsung.android.app.spage": .init(russianName: "Samsung Free", description: "Панель контента на главном экране Samsung.", symbol: "rectangle.grid.1x2", verified: true),
        "com.samsung.android.app.smartcapture": .init(russianName: "Снимок экрана Samsung", description: "Системные инструменты снимков и записи экрана.", symbol: "viewfinder", verified: true),
        "com.samsung.android.app.watchmanager": .init(russianName: "Galaxy Wearable", description: "Подключение и настройка носимых устройств Samsung.", symbol: "applewatch", verified: true),
        "com.samsung.android.dialer": .init(russianName: "Телефон Samsung", description: "Звонки, контакты вызовов и журнал телефона.", symbol: "phone", verified: true),
        "com.samsung.android.game.gamehome": .init(russianName: "Gaming Hub Samsung", description: "Игровая библиотека и игровые функции Samsung.", symbol: "gamecontroller", verified: true),
        "com.samsung.android.game.gametools": .init(russianName: "Игровые инструменты Samsung", description: "Панель инструментов во время игры.", symbol: "gamecontroller", verified: true),
        "com.samsung.android.honeyboard": .init(russianName: "Клавиатура Samsung", description: "Экранная клавиатура Samsung.", symbol: "keyboard", verified: true),
        "com.samsung.android.kidsinstaller": .init(russianName: "Samsung Kids", description: "Детский режим и родительские ограничения Samsung.", symbol: "figure.and.child.holdinghands", verified: true),
        "com.samsung.android.lool": .init(russianName: "Обслуживание устройства Samsung", description: "Сведения о батарее, хранилище и защите устройства.", symbol: "wrench.and.screwdriver", verified: true),
        "com.samsung.android.mobileservice": .init(russianName: "Аккаунт Samsung", description: "Системные службы аккаунта Samsung.", symbol: "person.crop.circle", verified: true),
        "com.samsung.android.oneconnect": .init(russianName: "SmartThings", description: "Подключение и управление устройствами умного дома.", symbol: "homekit", verified: true),
        "com.samsung.android.samsungpass": .init(russianName: "Samsung Pass", description: "Сохранение и использование учётных данных Samsung.", symbol: "key.horizontal", verified: true),
        "com.samsung.android.samsungpay": .init(russianName: "Samsung Wallet", description: "Платёжные и цифровые карты Samsung Wallet.", symbol: "wallet.pass", verified: true),
        "com.samsung.android.samsungapps": .init(russianName: "Galaxy Store", description: "Магазин приложений и тем Samsung.", symbol: "bag", verified: true),
        "com.samsung.android.shealth": .init(russianName: "Samsung Health", description: "Фитнес, активность и здоровье.", symbol: "heart", verified: true),
        "com.samsung.android.sm.devicesecurity": .init(russianName: "Защита устройства Samsung", description: "Проверка безопасности устройства Samsung.", symbol: "shield.lefthalf.filled", verified: true),
        "com.samsung.android.themestore": .init(russianName: "Galaxy Themes", description: "Темы, обои и оформление устройства Samsung.", symbol: "paintpalette", verified: true),
        "com.samsung.android.voc": .init(russianName: "Samsung Members", description: "Поддержка, диагностика и сообщество Samsung Members.", symbol: "person.3", verified: true),
        "com.sec.android.app.camera": .init(russianName: "Камера Samsung", description: "Фото- и видеосъёмка на устройстве Samsung.", symbol: "camera", verified: true),
        "com.sec.android.app.popupcalculator": .init(russianName: "Калькулятор Samsung", description: "Калькулятор и конвертер единиц Samsung.", symbol: "plus.forwardslash.minus", verified: true),
        "com.sec.android.app.samsungapps": .init(russianName: "Galaxy Store", description: "Магазин приложений и тем Samsung.", symbol: "bag", verified: true),
        "com.sec.android.app.launcher": .init(russianName: "Главный экран Samsung", description: "Главный экран, папки и список приложений One UI.", symbol: "square.grid.3x3", verified: true),
        "com.sec.android.gallery3d": .init(russianName: "Галерея Samsung", description: "Просмотр фотографий и видео.", symbol: "photo.on.rectangle", verified: true),
        "com.sec.android.easyMover": .init(russianName: "Samsung Smart Switch", description: "Перенос данных на устройство Samsung.", symbol: "arrow.left.arrow.right", verified: true),
        "org.telegram.messenger": .init(russianName: "Telegram", description: "Мессенджер Telegram.", symbol: "paperplane", verified: true),
        "com.whatsapp": .init(russianName: "WhatsApp", description: "Мессенджер и звонки WhatsApp.", symbol: "message", verified: true),
        "com.vkontakte.android": .init(russianName: "ВКонтакте", description: "Социальная сеть и сообщения ВКонтакте.", symbol: "person.2", verified: true),
        "ru.yandex.music": .init(russianName: "Яндекс Музыка", description: "Музыка, подкасты и аудиокниги.", symbol: "music.note", verified: true),
        "ru.yandex.yandexnavi": .init(russianName: "Яндекс Навигатор", description: "Автомобильная навигация и маршруты.", symbol: "location.north.line", verified: true),
        "ru.dublgis.dgismobile": .init(russianName: "2ГИС", description: "Карта города, справочник организаций и навигация.", symbol: "map", verified: true),
        "ru.nspk.mirpay": .init(russianName: "Mir Pay", description: "Бесконтактная оплата картами «Мир».", symbol: "creditcard", verified: true),
        "com.android.settings": .init(russianName: "Настройки Android", description: "Настройки устройства и установленных приложений.", symbol: "gearshape", verified: true),
        "com.android.systemui": .init(russianName: "Системный интерфейс Android", description: "Панель уведомлений, быстрые переключатели и системная навигация.", symbol: "rectangle.3.group", verified: true),
        "com.android.phone": .init(russianName: "Телефон Android", description: "Системные функции звонков и мобильной связи.", symbol: "phone", verified: true),
        "com.android.providers.media": .init(russianName: "Хранилище медиафайлов", description: "Индекс фотографий, видео и аудиофайлов устройства.", symbol: "photo.on.rectangle", verified: true),
        "com.android.providers.downloads": .init(russianName: "Диспетчер загрузок", description: "Системная служба загрузки файлов.", symbol: "arrow.down.circle", verified: true),
        "com.android.bluetooth": .init(russianName: "Bluetooth", description: "Системная служба беспроводных Bluetooth-подключений.", symbol: "bluetooth", verified: true),
        "com.android.documentsui": .init(russianName: "Файлы Android", description: "Системный выбор файлов и папок.", symbol: "folder", verified: true),
        "com.android.shell": .init(russianName: "Оболочка Android", description: "Системный компонент командного интерфейса и отладки.", symbol: "chevron.left.forwardslash.chevron.right", verified: true),
        "com.android.vending": .init(russianName: "Google Play Маркет", description: "Магазин приложений и обновлений Google Play.", symbol: "bag", verified: true),
        "com.google.android.gms": .init(russianName: "Сервисы Google Play", description: "Системные компоненты и службы Google для Android.", symbol: "g.circle", verified: true),
        "com.google.android.gm": .init(russianName: "Gmail", description: "Почтовое приложение Google.", symbol: "envelope", verified: true),
        "com.google.android.apps.maps": .init(russianName: "Google Карты", description: "Карты, маршруты и навигация.", symbol: "map", verified: true),
        "com.google.android.youtube": .init(russianName: "YouTube", description: "Просмотр видео и подписок YouTube.", symbol: "play.rectangle", verified: true),
        "com.android.chrome": .init(russianName: "Google Chrome", description: "Веб-браузер Google Chrome.", symbol: "globe", verified: true),
        "com.sec.android.app.myfiles": .init(russianName: "Мои файлы Samsung", description: "Файловый менеджер Samsung.", symbol: "folder", verified: true),
        "com.samsung.android.app.notes": .init(russianName: "Samsung Notes", description: "Создание и просмотр заметок.", symbol: "note.text", verified: true),
        "com.sec.android.app.sbrowser": .init(russianName: "Samsung Internet", description: "Веб-браузер Samsung.", symbol: "globe", verified: true),
        "com.samsung.android.app.contacts": .init(russianName: "Контакты Samsung", description: "Адресная книга устройства.", symbol: "person.crop.rectangle.stack", verified: true),
        "com.sec.android.app.clockpackage": .init(russianName: "Часы Samsung", description: "Будильник, таймер и мировое время.", symbol: "clock", verified: true),
        "com.samsung.android.calendar": .init(russianName: "Календарь Samsung", description: "Календарь и напоминания.", symbol: "calendar", verified: true),
        "ch.protonmail.android": .init(russianName: "Proton Mail", description: "Зашифрованная электронная почта.", symbol: "envelope.badge", verified: true),
        "ch.protonvpn.android": .init(russianName: "Proton VPN", description: "VPN-приложение Proton.", symbol: "lock.shield", verified: true),
        "com.spotify.music": .init(russianName: "Spotify", description: "Музыкальный и подкаст-сервис.", symbol: "music.note", verified: true),
        "com.openai.chatgpt": .init(russianName: "ChatGPT", description: "Приложение OpenAI ChatGPT.", symbol: "sparkles", verified: true),
        "com.microsoft.emmx": .init(russianName: "Microsoft Edge", description: "Веб-браузер Microsoft Edge.", symbol: "globe", verified: true),
        "com.microsoft.office.word": .init(russianName: "Microsoft Word", description: "Создание и редактирование документов.", symbol: "doc.text", verified: true),
        "com.facebook.katana": .init(russianName: "Facebook", description: "Социальная сеть Facebook.", symbol: "person.2", verified: true),
        "com.pinterest": .init(russianName: "Pinterest", description: "Поиск и сохранение идей и изображений.", symbol: "pin", verified: true),
        "ai.perplexity.app.android": .init(russianName: "Perplexity", description: "Поиск и ответы с помощью Perplexity.", symbol: "sparkle.magnifyingglass", verified: true),
        "com.sec.android.app.voicenote": .init(russianName: "Диктофон Samsung", description: "Запись и прослушивание звука.", symbol: "waveform", verified: true)
    ]

    private enum PackageAction { case hide, restore }
    private func isCriticalPackage(_ package: String) -> Bool {
        let protected = ["android", "com.android.systemui", "com.android.settings", "com.android.phone", "com.android.providers.", "com.android.permissioncontroller", "com.google.android.permissioncontroller", "com.android.server.", "com.android.inputmethod."]
        return protected.contains { package == $0 || package.hasPrefix($0) }
    }
    private func requestPackageAction(_ package: String, action: PackageAction) {
        guard let device = model.selected, device.isOnline else { model.output = "Выберите устройство со статусом device."; return }
        guard !isCriticalPackage(package) else { model.output = "Операция заблокирована для критичного системного компонента."; return }
        let verb = action == .hide ? "Скрыть" : "Восстановить"
        let command = action == .hide ? ["shell", "pm", "uninstall", "--user", model.currentUser, package] : ["shell", "cmd", "package", "install-existing", "--user", model.currentUser, package]
        confirmAction = PendingAction(title: "\(verb) пакет для профиля?", message: "Устройство: \(device.model) (\(device.id)); профиль \(model.currentUser); пакет \(package). Это не физическое удаление из системного раздела и не гарантирует освобождение места. Восстановление: cmd package install-existing --user \(model.currentUser) \(package).", run: {
            model.perform(command, device: device.id, label: "\(verb) \(package) для профиля \(model.currentUser)")
        })
    }
    private func exportPackages() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "adbolt-packages-\(model.currentUser).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let report = model.packages.map { "\($0)\t\(packageStatus($0))" }.joined(separator: "\n")
        do { try report.write(to: url, atomically: true, encoding: .utf8); model.output = "Снимок состояния пакетов для профиля \(model.currentUser) сохранён: \(url.lastPathComponent)" }
        catch { model.output = "Не удалось сохранить список: \(error.localizedDescription)" }
    }

    private func infoBanner(icon: String, title: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 13) { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 20); VStack(alignment: .leading, spacing: 5) { Text(title).font(.system(size: 12, weight: .semibold)); Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.53)).fixedSize(horizontal: false, vertical: true) } }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(tint.opacity(0.065), in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.13), lineWidth: 1))
    }
    private func externalLink(_ title: String, url: String) -> some View { Link(destination: URL(string: url)!) { Label(title, systemImage: "arrow.up.right.square").font(.system(size: 10, weight: .semibold)).foregroundStyle(mint).padding(11).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)) } }
    private func maintenanceCard(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(alignment: .leading, spacing: 10) { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(mint); Text(title).font(.system(size: 12, weight: .semibold)); Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.42)).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading).padding(14).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12)) }.buttonStyle(.plain)
    }
    private func diagnosticAction(_ title: String, command: String, detail: String, icon: String) -> some View {
        Button { model.runDiagnostic(title, args: command.split(whereSeparator: \.isWhitespace).map(String.init)) } label: {
            HStack(spacing: 11) { Image(systemName: icon).foregroundStyle(mint).frame(width: 22); VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 11, weight: .semibold)); Text(detail).font(.system(size: 9)).foregroundStyle(.white.opacity(0.43)) }; Spacer(); Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(mint) }.padding(12).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    private var terminalOutput: some View {
        ScrollView { Text(model.output).font(.system(size: 11, design: .monospaced)).foregroundStyle(mint.opacity(0.88)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(15) }.frame(minHeight: 130, maxHeight: 240).background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private var pairSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Сопряжение ADB по Wi‑Fi").font(.system(size: 17, weight: .bold))
            Text("Включите Wireless debugging и выберите на телефоне сопряжение по QR. ADBOLT создаст временный ADB QR локально, дождётся mDNS pairing service и выполнит adb pair. Для обычного шестизначного сценария используйте ручной режим ниже.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { TextField("Pairing IP:порт", text: $pairAddress); TextField("Код", text: $pairCode).frame(width: 120) }
            HStack(spacing: 9) {
                Button("Создать QR pairing") { startQRPairing() }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg)
                Button("Очистить код") { clearPairingSecrets() }.buttonStyle(.bordered)
                Spacer()
                Button("Отмена") { clearPairingSecrets(); showPair = false }
                Button("Сопрячь") {
                    let address = pairAddress, code = pairCode
                    model.pairManually(endpoint: address, code: code)
                    clearPairingSecrets(); showPair = false
                }.keyboardShortcut(.defaultAction).disabled(!validEndpoint(pairAddress) || !pairCode.allSatisfy(\.isNumber) || pairCode.count != 6)
            }
            if showPairQR, let image = qrImage(from: pairingQRPayload) {
                HStack(spacing: 15) { Image(nsImage: image).interpolation(.none).resizable().frame(width: 160, height: 160).padding(8).background(.white, in: RoundedRectangle(cornerRadius: 10)); VStack(alignment: .leading, spacing: 6) { Text("Отсканируйте на Android").font(.system(size: 12, weight: .semibold)); Text("ADBOLT ждёт локальный mDNS pairing service. Секрет временный и не показывается в журнале.").font(.system(size: 10)).foregroundStyle(.secondary); Text(qrScanStatus).font(.system(size: 10, design: .monospaced)).foregroundStyle(mint); Button("Отменить и очистить") { clearPairingSecrets() }.buttonStyle(.bordered) } }
            }
            Text("Сопряжение устанавливает ADB-авторизацию для компьютера. Используйте доверенную Wi‑Fi сеть. Pairing и connection ports различаются.").font(.system(size: 10)).foregroundStyle(.orange)
        }.padding(22).frame(width: 540).background(bg)
    }

    private var connectionWizardSheet: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Мастер подключения Android").font(.system(size: 18, weight: .bold))
                    Text("Выберите способ и пройдите шаги по порядку").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть") { showConnectionWizard = false }.buttonStyle(.bordered)
            }
            Picker("Способ подключения", selection: $connectionWizardMode) {
                Text("USB / провод").tag("USB")
                Text("Wi‑Fi").tag("Wi‑Fi")
            }.pickerStyle(.segmented)

            if connectionWizardMode == "USB" {
                wizardStep("1", title: "Подготовьте телефон", detail: "Включите параметры разработчика и USB debugging. Для передачи данных нужен кабель с линиями данных; разблокируйте экран телефона.", icon: "cable.connector")
                wizardStep("2", title: "Подключите и разрешите отладку", detail: "При первом подключении подтвердите на телефоне запрос RSA «Разрешить отладку по USB». Если USB не появился, выберите режим «Передача файлов» в уведомлении USB.", icon: "checkmark.shield")
                wizardStep("3", title: "Обновите обнаружение", detail: "ADBOLT проверит список устройств и состояние авторизации. Неавторизованное устройство будет показано отдельно с подсказкой.", icon: "arrow.clockwise")
                HStack {
                    Button { model.refresh() } label: { Label("Найти USB-устройства", systemImage: "magnifyingglass") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg).disabled(model.isBusy)
                    Button { model.runConnectionDiagnostics() } label: { Label("Проверить подключение", systemImage: "stethoscope") }.buttonStyle(.bordered).disabled(model.isBusy)
                }
            } else {
                wizardStep("1", title: "Подключите устройства к одной сети", detail: "На телефоне откройте Для разработчиков → Беспроводная отладка. Устройство должно быть доступно в доверенной локальной Wi‑Fi сети.", icon: "wifi")
                wizardStep("2", title: "Сопрягите этот компьютер", detail: "Используйте QR или pairing-порт и код с экрана телефона. Pairing создаёт ADB-авторизацию; это не тот порт, к которому подключаются после сопряжения.", icon: "qrcode")
                HStack {
                    Button { openPairingFromWizard() } label: { Label("Начать pairing / QR", systemImage: "qrcode") }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(bg)
                    Button { openConnectionFromWizard() } label: { Label("Уже сопряжено — ввести IP:порт", systemImage: "wifi") }.buttonStyle(.bordered)
                }
                wizardStep("3", title: "Подключитесь к устройству", detail: "Введите connection IP:порт из экрана Wireless debugging. Это отдельный порт подключения, он может измениться после переподключения к сети.", icon: "link")
                Button { model.runConnectionDiagnostics() } label: { Label("Проверить ADB и mDNS", systemImage: "stethoscope") }.buttonStyle(.bordered).disabled(model.isBusy)
            }

            if model.isBusy { Label(model.progress, systemImage: "hourglass").font(.system(size: 10)).foregroundStyle(.orange) }
            if !model.output.isEmpty {
                ScrollView { Text(model.output).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.74)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                    .frame(maxHeight: 140).background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Диагностика только читает состояние ADB. USB-debugging и pairing подтверждаются на самом телефоне.").font(.system(size: 9)).foregroundStyle(.white.opacity(0.38))
        }.padding(22).frame(width: 590).background(bg)
    }

    private func wizardStep(_ number: String, title: String, detail: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Text(number).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(bg).frame(width: 22, height: 22).background(mint, in: Circle())
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(mint).frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.53)).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
    }

    private func openPairingFromWizard() {
        connectionWizardMode = "Wi‑Fi"
        showConnectionWizard = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            showPair = true
        }
    }

    private func openPairingForDiscoveredService(_ service: DiscoveredADBService) {
        pairAddress = service.endpoint
        pairCode = ""
        showPair = true
    }

    private func openConnectionFromWizard() {
        showConnectionWizard = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            showConnect = true
        }
    }

    private var connectSheet: some View {
        VStack(alignment: .leading, spacing: 14) { Text("Подключить ADB Wi‑Fi").font(.system(size: 17, weight: .bold)); Text("После pairing возьмите IP-адрес и порт подключения в Wireless debugging (это другой порт, не pairing port). Подключайте только доверенную сеть.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); TextField("IP:порт подключения", text: $connectAddress); HStack { Spacer(); Button("Отмена") { showConnect = false }; Button("Подключить") { let endpoint = connectAddress; showConnect = false; model.perform(["connect", endpoint], label: "Подключение по Wi‑Fi") }.keyboardShortcut(.defaultAction).disabled(!validEndpoint(connectAddress)) } }.padding(22).frame(width: 440).background(bg)
    }
    private var commandSheet: some View {
        VStack(alignment: .leading, spacing: 12) { Text("ADB shell").font(.system(size: 17, weight: .bold)); Text("Команда отправится на выбранное устройство после подтверждения.").font(.system(size: 11)).foregroundStyle(.secondary); TextField("Например: getprop ro.product.model", text: $command); HStack { Spacer(); Button("Отмена") { showCommand = false }; Button("Выполнить…") { showCommand = false; submitCommand() }.keyboardShortcut(.defaultAction) } }.padding(22).frame(width: 440).background(bg)
    }

    private func pickFile() {
        guard let device = model.selected, device.isOnline else { model.output = "Сначала подключите и выберите устройство."; return }
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.prompt = "Передать"
        if panel.runModal() == .OK, let url = panel.url { model.perform(["push", url.path, "/sdcard/Download/" + url.lastPathComponent], device: device.id, label: "Файл передан") }
    }

    private func chooseAPKForInstallation() {
        guard let device = model.selected, device.isOnline else {
            model.output = "Подключите устройство и выберите его в мониторе перед выбором APK."
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Выберите Android APK"
        panel.prompt = "Проверить файл"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .item]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        defer { if hasScopedAccess { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "apk",
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0 else {
            selectedAPKFile = nil
            model.output = "Выберите существующий файл APK. Каталоги, пустые файлы и другие форматы не принимаются."
            return
        }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            selectedAPKFile = APKFileSelection(url: url, byteCount: Int64(size), sha256: hash)
            model.output = "APK проверен локально: \(url.lastPathComponent) • \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) • \(device.model) (\(device.id)). Установка начнётся только после отдельного подтверждения."
        } catch {
            selectedAPKFile = nil
            model.output = "Не удалось прочитать APK: \(error.localizedDescription)"
        }
    }

    private func requestAPKInstall(_ file: APKFileSelection) {
        guard let device = model.selected, device.isOnline else {
            model.output = "Установка отменена: выберите подключённое устройство."
            return
        }
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            selectedAPKFile = nil
            model.output = "Файл больше недоступен. Выберите APK заново."
            return
        }
        let mode = replaceExistingAPK ? "установить или заменить существующую версию с тем же package ID" : "установить без замены уже установленного приложения"
        let conflict = replaceExistingAPK
            ? "При несовпадающей подписи или неподдерживаемом откате Android отклонит замену. ADBOLT не удаляет существующее приложение заранее."
            : "Если приложение с таким package ID уже установлено, ADB сообщит о конфликте; установленная версия останется на месте."
        let message = "Устройство: \(device.model) (\(device.id)).\nДействие: \(mode).\nФайл: \(file.url.lastPathComponent).\nПуть: \(file.url.path).\nРазмер: \(file.sizeDescription).\nSHA-256: \(file.sha256).\n\nADBOLT не требует дополнительных Android SDK Build Tools. Идентификатор пакета заранее не считывался; Android проверит APK, подпись и совместимость при установке. \(conflict)"
        confirmAction = PendingAction(title: "Подтвердите установку APK", message: message, run: {
            model.installAPKFile(file, deviceID: device.id, replaceExisting: replaceExistingAPK)
        })
    }

    private func requestCleanYourTVInstall(_ apk: CleanYourTVAPKInfo, device: Device) {
        guard model.selectedID == device.id,
              model.tvInspectionDeviceID == device.id,
              (!model.tvInspectionSignals.isEmpty || cleanYourTVManualOverrideDeviceID == device.id),
              device.isOnline else {
            model.output = "Установка отменена: устройство уже не выбрано или отключено."
            return
        }
        let action = model.cleanYourTVInstalled ? "переустановить" : "установить"
        let tvEvidence = model.tvInspectionSignals.isEmpty ? "не определены; пользователь выбрал показ APK вручную" : model.tvInspectionSignals.joined(separator: "; ")
        let message = "Устройство: \(device.model) (\(device.id)).\nTV-признаки: \(tvEvidence).\nДействие: \(action) CleanYourTV без предварительного удаления текущей версии.\nPackage ID: com.gathin.tvhome.\nВерсия: \(apk.version) (\(apk.versionCode)); минимальная версия Android: API \(apk.minSDK ?? 26).\nСовместимость по модели/codename не проверяется и не требуется; проверены целостность APK и минимальный API. Android проверит подпись и возможность установки.\nАвтор проекта: \(apk.author). Источник: \(apk.sourceURL), тег \(apk.sourceTag), commit \(apk.sourceCommit), проверено \(apk.verifiedAt).\nAPK: \(apk.url.lastPathComponent) · SHA-256 \(apk.fileSHA256).\nПодпись: \(apk.signing), отпечаток сертификата \(apk.certificateSHA256).\n\nБудет выполнен adb install -r только для выбранного устройства. Издатель не подписывал эту сборку. Если установленная версия подписана другим ключом, Android откажет; ADBOLT не удаляет её заранее."
        confirmAction = PendingAction(title: "Подтвердите: \(action) CleanYourTV?", message: message, run: { model.installCleanYourTV(apk, deviceID: device.id) })
    }
    private func pullFile() {
        guard let device = model.selectedID else { model.output = "Сначала подключите и выберите устройство."; return }
        let alert = NSAlert(); alert.messageText = "Скопировать файл с Android"; alert.informativeText = "Укажите полный путь к доступному файлу, например /sdcard/Download/report.pdf."; alert.addButton(withTitle: "Продолжить"); alert.addButton(withTitle: "Отмена")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24)); field.stringValue = "/sdcard/Download/"; alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn, field.stringValue.hasPrefix("/sdcard/") else { return }
        let save = NSSavePanel(); save.nameFieldStringValue = URL(fileURLWithPath: field.stringValue).lastPathComponent
        if save.runModal() == .OK, let target = save.url { model.perform(["pull", field.stringValue, target.path], device: device, label: "Файл скопирован") }
    }
    private func requestCommand(_ raw: String, title: String) {
        guard let device = model.selected, device.isOnline else { model.output = "Выберите устройство со статусом device перед запуском команды."; return }
        confirmAction = PendingAction(title: "Выполнить: \(title)?", message: "Команда adb shell \(raw) будет отправлена на \(device.model), serial \(device.id).", run: { model.perform(["shell"] + raw.split(whereSeparator: \.isWhitespace).map(String.init), device: device.id, label: title) })
    }
    private func submitCommand() {
        let raw = command.trimmingCharacters(in: .whitespacesAndNewlines); guard !raw.isEmpty else { return }; command = ""
        requestCommand(raw, title: "Пользовательская команда")
    }
    private func requestClearCache() {
        guard let device = model.selected, device.isOnline else { model.output = "Выберите подключённое устройство."; return }
        let packages = model.selectedCachePackages.sorted()
        guard !packages.isEmpty else { model.output = "Сначала выберите приложения из загруженного списка."; return }
        confirmAction = PendingAction(title: "Очистить только выбранный кеш?", message: "Устройство: \(device.model) (\(device.id)). Выбрано приложений: \(packages.joined(separator: ", ")). Будут удалены только временные файлы cache/ у этих приложений, где Android разрешает ADB run-as. Данные, настройки и личные файлы не очищаются; пакетные или недоступные каталоги пропускаются.", run: { model.clearSelectedCaches(device: device.id) })
    }
    private func requestAnimationChange(restore: Bool) {
        guard let device = model.selected, device.isOnline,
              model.animationSettingsDeviceID == device.id,
              model.animationSettingsSnapshot.count == 3 else {
            model.animationSettingsStatus = "Сначала считайте все три исходных значения на выбранном устройстве."
            return
        }
        let keys = ["window_animation_scale", "transition_animation_scale", "animator_duration_scale"]
        let values = keys.map { "\($0) = \(model.animationSettingsSnapshot[$0] ?? "неизвестно")" }.joined(separator: "\n")
        let action = restore ? "вернуть три сохранённых исходных значения" : "установить 0,5× для трёх системных анимаций"
        let result = restore
            ? "Это вернёт прочитанные значения. Приложения и данные не меняются."
            : "Станут короче только визуальные переходы. Скорость процессора, работы приложений и загрузки не меняется. Исходные значения можно вернуть кнопкой «Вернуть исходные»."
        confirmAction = PendingAction(title: restore ? "Восстановить исходные анимации?" : "Сократить анимации?", message: "Устройство: \(device.model) (\(device.id)).\nДействие: \(action).\nСохранённые значения:\n\(values)\n\n\(result)", run: {
            if restore { model.restoreAnimationSettings(deviceID: device.id) }
            else { model.setReducedAnimations(deviceID: device.id) }
        })
    }
    private func openAndroidStorageSettings() {
        guard let device = model.selected, device.isOnline else { model.output = "Выберите подключённое устройство."; return }
        model.run(["shell", "am", "start", "-a", "android.settings.INTERNAL_STORAGE_SETTINGS"], device: device.id, status: "Открываю штатные настройки хранилища…") { result in
            switch result {
            case .success(let text) where text.localizedCaseInsensitiveContains("Error:"):
                model.output = "Android не предоставил страницу хранилища на \(device.id). Проверьте хранилище через настройки устройства.\n\(text)"
            case .success(let text): model.output = "Открыта штатная страница хранилища для \(device.model) (\(device.id)). Очистку выберите на Android.\n\(text)"
            case .failure(let error): model.output = "Не удалось открыть штатное хранилище: \(error.localizedDescription)"
            }
        }
    }
    private func openSelectedAppSettings() {
        guard let device = model.selected, device.isOnline, let package = model.selectedCachePackages.first,
              package.range(of: #"^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$"#, options: .regularExpression) != nil else { model.output = "Выберите одно корректно загруженное приложение."; return }
        model.perform(["shell", "am", "start", "-a", "android.settings.APPLICATION_DETAILS_SETTINGS", "-d", "package:\(package)"], device: device.id, label: "Открытие настроек приложения")
    }
    private func chooseBackupDirectory() {
        guard let fastboot = model.fastbootDevices.first else { model.output = "Сначала обнаружьте устройство в fastboot."; return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false; panel.prompt = "Сохранить"
        if panel.runModal() == .OK, let directory = panel.url { model.backupPartitions(serial: fastboot.id, directory: directory) }
    }

    private func validEndpoint(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, let port = Int(parts[1]), (1...65535).contains(port) else { return false }
        let host = String(parts[0])
        return host.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil
    }
    private func startQRPairing() {
        guard model.adbPath.hasSuffix("adb") else { model.output = "Не найден adb Platform Tools."; return }
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        let token = String((0..<10).map { _ in alphabet.randomElement(using: &rng)! })
        pairingQRSecret = String((0..<10).map { _ in String(Int.random(in: 0...9, using: &rng)) }.joined())
        pairingQRService = "studio-\(token)"
        // Official ADB Wi-Fi QR convention: the device camera starts the named pairing service.
        pairingQRPayload = "WIFI:T:ADB;S:\(pairingQRService);P:\(pairingQRSecret);;"
        showPairQR = true
        qrScanStatus = "Ожидание сканирования…"
        pollForQRPairingService(attempt: 0)
    }
    private func pollForQRPairingService(attempt: Int) {
        guard showPairQR, !pairingQRSecret.isEmpty else { return }
        guard attempt < 60 else { qrScanStatus = "Сервис не найден. Проверьте Wi‑Fi/mDNS или используйте код."; clearQRSecretsOnly(); return }
        model.run(["mdns", "services"], status: "Поиск QR pairing service…") { result in
            if case .success(let text) = result, let line = text.split(separator: "\n").first(where: { $0.contains(pairingQRService) && $0.contains("_adb-tls-pairing._tcp") }),
               let endpoint = String(line).matches(pattern: #"(?:\d{1,3}\.){3}\d{1,3}:\d{1,5}"#).first, validEndpoint(endpoint) {
                let secret = pairingQRSecret
                qrScanStatus = "Сервис обнаружен; выполняется сопряжение…"
                model.run(["pair", endpoint, secret], status: "QR pairing") { pairResult in
                    switch pairResult {
                    case .success:
                        qrScanStatus = "Сопряжено. Ожидается автоматическое Wi‑Fi подключение…"
                        model.output = "QR-сопряжение завершено для сервиса \(pairingQRService). Секрет очищен."
                        clearQRSecretsOnly(); model.refresh()
                    case .failure(let error):
                        qrScanStatus = "Ошибка сопряжения: \(error.localizedDescription)"
                        clearQRSecretsOnly()
                    }
                }
            } else {
                qrScanStatus = "Ожидание сканирования… (\(attempt + 1)/60)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { pollForQRPairingService(attempt: attempt + 1) }
            }
        }
    }
    private func qrImage(from value: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(value.utf8); filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output); let image = NSImage(size: rep.size); image.addRepresentation(rep); return image
    }
    private func clearQRSecretsOnly() { pairCode = ""; pairingQRSecret = ""; pairingQRPayload = ""; pairingQRService = ""; showPairQR = false }
    private func clearPairingSecrets() { pairCode = ""; clearQRSecretsOnly(); qrScanStatus = "" }
}

struct PendingAction: Identifiable { let id = UUID(); let title: String; let message: String; let run: () -> Void }
struct LoaderConfirmation: Identifiable { let id = UUID(); let serial: String; let unlock: Bool }

private extension String {
    func matches(pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(startIndex..<endIndex, in: self)
        return regex.matches(in: self, range: range).compactMap { Range($0.range, in: self).map { String(self[$0]) } }
    }
}
