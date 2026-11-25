import SwiftUI
import AppKit
import UniformTypeIdentifiers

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

struct Device: Identifiable, Hashable {
    let id: String
    let model: String
    let transport: String
    let state: String
}

@MainActor
final class ADBModel: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selectedID: String?
    @Published var output = "Готово к работе. Подключите Android по USB или выполните сопряжение ADB по Wi‑Fi."
    @Published var isBusy = false
    @Published var adbPath = "/opt/homebrew/bin/adb"

    var selected: Device? { devices.first { $0.id == selectedID } }

    func run(_ args: [String], device: String? = nil, completion: @escaping (Result<String, Error>) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        let path = adbPath
        Task {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            var fullArgs: [String] = []
            if let device { fullArgs += ["-s", device] }
            fullArgs += args
            process.arguments = fullArgs
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(data: data, encoding: .utf8) ?? ""
                if process.terminationStatus == 0 {
                    completion(.success(text))
                } else {
                    completion(.failure(NSError(domain: "ADBOLT", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "adb завершился с кодом \(process.terminationStatus)" : text])))
                }
            } catch { completion(.failure(error)) }
            self.isBusy = false
        }
    }

    func refresh() {
        run(["devices", "-l"]) { result in
            switch result {
            case .success(let text):
                let rows = text.split(separator: "\n").dropFirst()
                self.devices = rows.compactMap { row in
                    let parts = row.split(whereSeparator: \.isWhitespace).map(String.init)
                    guard parts.count >= 2 else { return nil }
                    let id = parts[0], state = parts[1]
                    let model = parts.first(where: { $0.hasPrefix("model:") })?.dropFirst(6).replacingOccurrences(of: "_", with: " ") ?? "Android"
                    let transport = parts.contains(where: { $0.hasPrefix("usb:") }) ? "USB" : (id.contains(":") ? "Wi‑Fi" : "ADB")
                    return Device(id: id, model: model, transport: transport, state: state)
                }
                if self.selectedID == nil || !self.devices.contains(where: { $0.id == self.selectedID }) { self.selectedID = self.devices.first?.id }
                self.output = text
            case .failure(let error): self.output = error.localizedDescription
            }
        }
    }

    func perform(_ args: [String], device: String? = nil, label: String) {
        output = "$ adb " + (device.map { "-s \($0) " } ?? "") + args.joined(separator: " ") + "\nВыполняется…"
        run(args, device: device) { result in
            switch result {
            case .success(let text): self.output = "$ adb " + args.joined(separator: " ") + "\n" + (text.isEmpty ? "Готово: \(label)" : text)
            case .failure(let error): self.output = "Ошибка: \(error.localizedDescription)"
            }
            self.refresh()
        }
    }
}

struct MainView: View {
    @StateObject private var model = ADBModel()
    @State private var section = "Обзор"
    @State private var showPair = false
    @State private var showConnect = false
    @State private var showCommand = false
    @State private var pairAddress = ""
    @State private var pairCode = ""
    @State private var connectAddress = ""
    @State private var command = ""
    @State private var confirmAction: PendingAction?
    @State private var transferProgress = 0.0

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
        .task { model.refresh() }
        .sheet(isPresented: $showPair) { pairSheet }
        .sheet(isPresented: $showConnect) { connectSheet }
        .sheet(isPresented: $showCommand) { commandSheet }
        .alert(item: $confirmAction) { action in
            Alert(title: Text(action.title), message: Text(action.message), primaryButton: .destructive(Text("Выполнить")) { action.run() }, secondaryButton: .cancel())
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [mint, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "bolt.horizontal.circle.fill").font(.system(size: 25, weight: .bold)).foregroundStyle(bg)
                }.frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ADBOLT").font(.system(size: 16, weight: .black, design: .rounded)).tracking(1.5)
                    Text("DEVICE CONTROL").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.7).foregroundStyle(.white.opacity(0.4))
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("РАБОЧЕЕ МЕСТО").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.4).foregroundStyle(.white.opacity(0.36)).padding(.leading, 12).padding(.bottom, 5)
                nav("Обзор", icon: "square.grid.2x2.fill")
                nav("Устройства", icon: "iphone.gen3")
                nav("Передача", icon: "arrow.left.arrow.right")
                nav("Команды", icon: "chevron.left.forwardslash.chevron.right")
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("ИНСТРУМЕНТЫ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.4).foregroundStyle(.white.opacity(0.36)).padding(.leading, 12).padding(.bottom, 5)
                nav("Обслуживание", icon: "sparkles")
                nav("GrapheneOS", icon: "shield.lefthalf.filled")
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
            Menu {
                Button("Подключить по Wi‑Fi…") { showConnect = true }
                Button("Сопрячь ADB по Wi‑Fi…") { showPair = true }
                Button("Обновить список") { model.refresh() }
            } label: {
                Label("Добавить устройство", systemImage: "plus").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 15).padding(.vertical, 10).background(mint, in: RoundedRectangle(cornerRadius: 10)).foregroundStyle(bg)
            }.menuStyle(.borderlessButton)
        }.padding(.horizontal, 30).padding(.vertical, 19).background(.white.opacity(0.025)).overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
    }

    @ViewBuilder private var content: some View {
        if section == "GrapheneOS" { grapheneView }
        else if section == "Обслуживание" { maintenanceView }
        else if section == "Команды" { commandsView }
        else if section == "Передача" { transferView }
        else { overviewView }
    }

    private var overviewView: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                statCard("УСТРОЙСТВА", value: "\(model.devices.count)", note: "обнаружено через ADB", icon: "iphone.gen3", color: mint)
                statCard("USB", value: "\(model.devices.filter{$0.transport == "USB"}.count)", note: "кабельное подключение", icon: "cable.connector", color: .cyan)
                statCard("WI‑FI", value: "\(model.devices.filter{$0.transport == "Wi‑Fi"}.count)", note: "беспроводное подключение", icon: "wifi", color: .purple)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) { Text("Подключённые устройства").font(.system(size: 17, weight: .bold)); Text("USB и ADB Wi‑Fi обнаружение").font(.system(size: 11)).foregroundStyle(.white.opacity(0.42)) }
                Spacer()
                Button { model.refresh() } label: { Label("Обновить", systemImage: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 12).padding(.vertical, 8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8)) }.buttonStyle(.plain)
            }
            if model.devices.isEmpty { emptyDevices } else { deviceList }
            HStack(alignment: .top, spacing: 16) { quickCard; activityCard }
            Text("ADBOLT работает локально через Android Platform Tools. Передача файлов и команды идут напрямую между Mac и выбранным устройством.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.34)).padding(.top, 4)
        }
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
            HStack(spacing: 9) {
                Button { showPair = true } label: { Label("Сопрячь по Wi‑Fi", systemImage: "wifi").foregroundStyle(bg).font(.system(size: 11, weight: .bold)).padding(.horizontal, 14).padding(.vertical, 10).background(mint, in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain)
                Button { model.refresh() } label: { Label("Повторить поиск", systemImage: "arrow.clockwise").foregroundStyle(.white.opacity(0.8)).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain)
            }.padding(.top, 2)
        }.frame(maxWidth: .infinity).padding(.vertical, 32).background(Color.white.opacity(0.028), in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(style: StrokeStyle(lineWidth: 1, dash: [5,5])).foregroundStyle(.white.opacity(0.11)))
    }

    private var deviceList: some View {
        VStack(spacing: 0) {
            ForEach(model.devices) { device in
                Button { model.selectedID = device.id } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 11).fill(mint.opacity(0.1)).frame(width: 42, height: 42).overlay(Image(systemName: "iphone.gen3").font(.system(size: 19)).foregroundStyle(mint))
                        VStack(alignment: .leading, spacing: 4) { Text(device.model).font(.system(size: 13, weight: .semibold)); Text(device.id).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.38)) }
                        Spacer()
                        Label(device.transport, systemImage: device.transport == "USB" ? "cable.connector" : "wifi").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 9).padding(.vertical, 6).background(.white.opacity(0.055), in: Capsule())
                        Label(device.state == "device" ? "На связи" : device.state, systemImage: device.state == "device" ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(device.state == "device" ? mint : .orange)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.28)).padding(.leading, 7)
                    }.padding(13).contentShape(Rectangle()).background(model.selectedID == device.id ? mint.opacity(0.055) : .clear)
                }.buttonStyle(.plain)
                if device.id != model.devices.last?.id { Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.leading, 68) }
            }
        }.background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private var quickCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("БЫСТРЫЕ ДЕЙСТВИЯ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
            HStack(spacing: 9) {
                quickButton("Передать файл", icon: "arrow.up.doc") { pickFile() }
                quickButton("Открыть shell", icon: "terminal") { showCommand = true }
                quickButton("Сведения", icon: "info.circle") { runDeviceInfo() }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
    }
    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ADB МОНИТОР").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4))
            HStack(spacing: 8) { Circle().fill(model.isBusy ? .orange : mint).frame(width: 7, height: 7); Text(model.isBusy ? "Идёт задача" : "Готов к подключению").font(.system(size: 11, weight: .medium)); Spacer(); Text(model.selected?.transport ?? "—").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.45)) }
            Text(model.selected?.model ?? "Устройство не выбрано").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
        }.padding(16).frame(maxWidth: 260, alignment: .leading).background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
    }

    private func quickButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(alignment: .leading, spacing: 12) { Image(systemName: icon).font(.system(size: 16)).foregroundStyle(mint); Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.78)) }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10)) }.buttonStyle(.plain)
    }

    private var transferView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Локальная передача между Mac и Android через ADB push/pull.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            HStack(spacing: 16) {
                transferTile(title: "НА УСТРОЙСТВО", icon: "arrow.up.doc", subtitle: "Выберите файл на Mac", action: { pickFile() })
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(mint).font(.system(size: 20, weight: .bold))
                transferTile(title: "С УСТРОЙСТВА", icon: "arrow.down.doc", subtitle: "Скопировать из /sdcard/Download", action: { pullFile() })
            }
            VStack(alignment: .leading, spacing: 10) { Text("ЖУРНАЛ ПЕРЕДАЧИ").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2).foregroundStyle(.white.opacity(0.4)); terminalOutput }
        }
    }
    private func transferTile(title: String, icon: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(alignment: .leading, spacing: 15) { Image(systemName: icon).font(.system(size: 23)).foregroundStyle(mint); Text(title).font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1); Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)); Spacer(); Text("Выбрать файл  ↗").font(.system(size: 11, weight: .bold)).foregroundStyle(mint) }.padding(18).frame(maxWidth: .infinity, minHeight: 190, alignment: .leading).background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1)) }.buttonStyle(.plain)
    }

    private var commandsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Команды выполняются только на выбранном устройстве. Изменяющие команды требуют подтверждения.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.52))
            HStack(spacing: 9) {
                commandPreset("Сведения", command: "getprop ro.product.model", icon: "info.circle")
                commandPreset("Перезапуск", command: "reboot", icon: "power")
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
                maintenanceCard("Проверить связь", detail: "ADB server и доступность устройства", icon: "waveform.path.ecg", action: { model.perform(["get-state"], device: model.selectedID, label: "Проверка связи") })
                maintenanceCard("Перезапустить ADB", detail: "Перезапуск локального ADB сервера", icon: "arrow.clockwise", action: { model.perform(["kill-server"], label: "ADB остановлен"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.perform(["start-server"], label: "ADB запущен") } })
                maintenanceCard("Очистить кеш приложения", detail: "Не очищает системный мусор; выберите пакет явно", icon: "trash", action: { requestClearCache() })
            }
            infoBanner(icon: "memorychip", title: "Чистка оперативной памяти не нужна", text: "Android автоматически управляет RAM. Принудительное завершение процессов обычно ухудшает скорость и расход батареи.", tint: .cyan)
            infoBanner(icon: "trash.slash", title: "Полное удаление системных приложений отключено", text: "ADB обычно скрывает приложение только для профиля и не удаляет системный образ. На GrapheneOS это неподдерживаемо и может навредить обновлениям.", tint: .orange)
        }
    }

    private var grapheneView: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 15) { ZStack { RoundedRectangle(cornerRadius: 13).fill(Color(red: 0.25, green: 0.82, blue: 0.64).opacity(0.16)); Image(systemName: "shield.lefthalf.filled").font(.system(size: 24)).foregroundStyle(Color(red: 0.35, green: 0.9, blue: 0.68)) }.frame(width: 54, height: 54); VStack(alignment: .leading, spacing: 4) { Text("GrapheneOS").font(.system(size: 18, weight: .bold)); Text("Совместим с базовыми ADB-подключением и передачей файлов").font(.system(size: 11)).foregroundStyle(.white.opacity(0.48)) }; Spacer(); Text("ADB OK").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(mint).padding(8).background(mint.opacity(0.1), in: Capsule()) }
            infoBanner(icon: "checkmark.shield", title: "Поддерживаемые сценарии", text: "USB debugging, штатное ADB Wi‑Fi pairing и передача пользовательских файлов работают как стандартные Android-функции.", tint: mint)
            infoBanner(icon: "exclamationmark.triangle", title: "Не рекомендуем системный debloat", text: "GrapheneOS указывает, что ADB uninstall системного приложения не освобождает место; изменение системных компонентов не является поддерживаемой конфигурацией.", tint: .orange)
            infoBanner(icon: "shippingbox", title: "Установка ОС не включена", text: "ADBOLT не собирает и не прошивает кастомный пакет. Используйте только официальный инсталлятор GrapheneOS для поддерживаемой модели Pixel; прошивка стирает данные и меняет состояние загрузчика.", tint: .cyan)
            HStack(spacing: 10) { externalLink("Официальная установка", url: "https://grapheneos.org/install/"); externalLink("FAQ GrapheneOS", url: "https://grapheneos.org/faq"); externalLink("ADB Wi‑Fi guide", url: "https://developer.android.com/tools/adb#wireless") }
        }
    }

    private func infoBanner(icon: String, title: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 13) { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 20); VStack(alignment: .leading, spacing: 5) { Text(title).font(.system(size: 12, weight: .semibold)); Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.53)).fixedSize(horizontal: false, vertical: true) } }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(tint.opacity(0.065), in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.13), lineWidth: 1))
    }
    private func externalLink(_ title: String, url: String) -> some View { Link(destination: URL(string: url)!) { Label(title, systemImage: "arrow.up.right.square").font(.system(size: 10, weight: .semibold)).foregroundStyle(mint).padding(11).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)) } }
    private func maintenanceCard(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(alignment: .leading, spacing: 10) { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(mint); Text(title).font(.system(size: 12, weight: .semibold)); Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.42)).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading).padding(14).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12)) }.buttonStyle(.plain)
    }

    private var terminalOutput: some View {
        ScrollView { Text(model.output).font(.system(size: 11, design: .monospaced)).foregroundStyle(mint.opacity(0.88)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(15) }.frame(minHeight: 130, maxHeight: 240).background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private var pairSheet: some View {
        VStack(alignment: .leading, spacing: 14) { Text("Сопряжение ADB по Wi‑Fi").font(.system(size: 17, weight: .bold)); Text("На телефоне откройте Параметры разработчика → Беспроводная отладка → Сопрячь устройство по коду. Mac и телефон должны быть в одной доверенной сети.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); TextField("IP:порт сопряжения, например 192.168.1.20:37123", text: $pairAddress); TextField("Код сопряжения", text: $pairCode); HStack { Spacer(); Button("Отмена") { showPair = false }; Button("Сопрячь") { showPair = false; model.perform(["pair", pairAddress, pairCode], label: "Сопряжение") }.keyboardShortcut(.defaultAction).disabled(pairAddress.isEmpty || pairCode.isEmpty) } }.padding(22).frame(width: 470).background(bg)
    }
    private var connectSheet: some View {
        VStack(alignment: .leading, spacing: 14) { Text("Подключить ADB Wi‑Fi").font(.system(size: 17, weight: .bold)); Text("После сопряжения в Wireless debugging возьмите IP-адрес и порт подключения (не порт pairing). Устройства должны быть в одной сети.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); TextField("IP:порт, например 192.168.1.20:42177", text: $connectAddress); HStack { Spacer(); Button("Отмена") { showConnect = false }; Button("Подключить") { showConnect = false; model.perform(["connect", connectAddress], label: "Подключение") }.keyboardShortcut(.defaultAction).disabled(connectAddress.isEmpty) } }.padding(22).frame(width: 440).background(bg)
    }
    private var commandSheet: some View {
        VStack(alignment: .leading, spacing: 12) { Text("ADB shell").font(.system(size: 17, weight: .bold)); Text("Команда отправится на выбранное устройство после подтверждения.").font(.system(size: 11)).foregroundStyle(.secondary); TextField("Например: getprop ro.product.model", text: $command); HStack { Spacer(); Button("Отмена") { showCommand = false }; Button("Выполнить…") { showCommand = false; submitCommand() }.keyboardShortcut(.defaultAction) } }.padding(22).frame(width: 440).background(bg)
    }

    private func pickFile() {
        guard let device = model.selectedID else { model.output = "Сначала подключите и выберите устройство."; return }
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.perform(["push", url.path, "/sdcard/Download/" + url.lastPathComponent], device: device, label: "Файл передан") }
    }
    private func pullFile() {
        guard let device = model.selectedID else { model.output = "Сначала подключите и выберите устройство."; return }
        let alert = NSAlert(); alert.messageText = "Скопировать файл с Android"; alert.informativeText = "Укажите полный путь к доступному файлу, например /sdcard/Download/report.pdf."; alert.addButton(withTitle: "Продолжить"); alert.addButton(withTitle: "Отмена")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24)); field.stringValue = "/sdcard/Download/"; alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn, field.stringValue.hasPrefix("/sdcard/") else { return }
        let save = NSSavePanel(); save.nameFieldStringValue = URL(fileURLWithPath: field.stringValue).lastPathComponent
        if save.runModal() == .OK, let target = save.url { model.perform(["pull", field.stringValue, target.path], device: device, label: "Файл скопирован") }
    }
    private func requestCommand(_ raw: String, title: String) { confirmAction = PendingAction(title: "Выполнить: \(title)?", message: "Команда adb shell \(raw) будет отправлена на \(model.selected?.model ?? "выбранное устройство").", run: { model.perform(["shell"] + raw.split(whereSeparator: \.isWhitespace).map(String.init), device: model.selectedID, label: title) }) }
    private func submitCommand() {
        let raw = command.trimmingCharacters(in: .whitespacesAndNewlines); guard !raw.isEmpty else { return }; command = ""
        requestCommand(raw, title: "Пользовательская команда")
    }
    private func requestClearCache() {
        guard let device = model.selectedID else { model.output = "Сначала выберите устройство."; return }
        let alert = NSAlert(); alert.messageText = "Очистить кеш какого приложения?"; alert.informativeText = "Введите точный package ID. Очистка удалит локальный кеш приложения и может сбросить его временное состояние."; alert.addButton(withTitle: "Далее"); alert.addButton(withTitle: "Отмена")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24)); field.placeholderString = "например org.example.app"; alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty { confirmAction = PendingAction(title: "Очистить кеш \(field.stringValue)?", message: "На выбранном устройстве будет выполнено pm clear для этого пакета. Это удалит и данные приложения.", run: { model.perform(["shell", "pm", "clear", field.stringValue], device: device, label: "Очистка завершена") }) }
    }
    private func runDeviceInfo() { guard let device = model.selectedID else { model.output = "Сначала выберите устройство."; return }; model.perform(["shell", "getprop", "ro.product.model"], device: device, label: "Сведения об устройстве") }
}

struct PendingAction: Identifiable { let id = UUID(); let title: String; let message: String; let run: () -> Void }
