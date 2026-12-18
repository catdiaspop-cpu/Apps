import SwiftUI
import Network

final class Connectivity: ObservableObject {
    @Published var symbol = "network"
    @Published var title = "Проверка сети"
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi)
            let cellular = path.usesInterfaceType(.cellular)
            DispatchQueue.main.async {
                self?.symbol = !online ? "wifi.slash" : wifi ? "wifi" : cellular ? "antenna.radiowaves.left.and.right" : "network"
                self?.title = !online ? "Нет сети" : wifi ? "Wi-Fi" : cellular ? "Сотовая сеть" : "Сеть"
            }
        }
        monitor.start(queue: DispatchQueue(label: "CuOS.network"))
    }
    deinit { monitor.cancel() }
}

struct Island: View {
    @EnvironmentObject var k: Kernel
    @Environment(\.accessibilityReduceMotion) var reduce
    @StateObject private var network = Connectivity()
    @State private var level = -1
    @State private var charging = false
    @State private var expanded = false
    func battery() {
        let device = UIDevice.current
        level = Int((device.batteryLevel * 100).rounded())
        charging = device.batteryState == .charging
    }
    var body: some View {
        VStack(spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 9) {
                    TimelineView(.everyMinute) { context in
                        Text(context.date, style: .time).monospacedDigit()
                    }
                    if let start = k.os.session.start {
                        Text(Date(timeIntervalSince1970: start), style: .timer).foregroundStyle(.orange).monospacedDigit().lineLimit(1)
                    } else {
                        Capsule().fill(Color.accentColor).frame(width: 18, height: 4)
                    }
                    Image(systemName: network.symbol).accessibilityLabel(network.title)
                    HStack(spacing: 3) {
                        if level >= 0 { Text("\(level)%").contentTransition(.numericText()) }
                        Image(systemName: charging ? "battery.100.bolt" : "battery.\(max(0, (level+12)/25)*25)")
                            .foregroundStyle(charging ? Color.green : (0...19).contains(level) ? .red : .white)
                    }
                }.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 14).frame(height: 34).contentShape(Rectangle())
            }
            if expanded {
                VStack(spacing: 10) {
                    HStack {
                        Text(k.os.name).bold().lineLimit(1)
                        Spacer(); Text(network.title).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Окна · \(k.os.session.panels.count)") { k.open("tasks"); expanded = false }
                        Spacer()
                        Button("Настройки") { k.open("settings"); expanded = false }
                    }.buttonStyle(.bordered)
                }.padding(.horizontal, 16).padding(.bottom, 12).frame(maxWidth: 290).transition(.opacity)
            }
        }.background(.black.opacity(0.95), in: RoundedRectangle(cornerRadius: expanded ? 24 : 18))
            .shadow(color: .black.opacity(0.32), radius: 9, y: 4)
            .animation(reduce ? nil : .spring(duration: 0.4, bounce: 0.2), value: expanded)
            .sensoryFeedback(.selection, trigger: expanded)
            .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true; battery() }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in battery() }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in battery() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in battery() }
    }
}
