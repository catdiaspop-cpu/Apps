import SwiftUI
import ARM64Core

/// Memory viewer: the sparse page map (left/top) and a hex dump of the
/// selected 4 KiB page. Pages only get storage when the guest writes to them,
/// so `isDirty` tells you which pages really cost memory.
struct MemorySheetsView: View {
    @ObservedObject var model: EmulatorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section {
                        ForEach(model.pages) { page in
                            Button {
                                model.selectPage(page.id)
                            } label: {
                                HStack {
                                    Text(page.address)
                                        .font(.system(.caption, design: .monospaced))
                                    Spacer()
                                    Text(page.permissions)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.cyan)
                                    Circle()
                                        .fill(page.isDirty ? Color.green : Color.secondary.opacity(0.4))
                                        .frame(width: 8, height: 8)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("Страницы (\(model.mappedPages) замаплено, \(model.dirtyPages) занято)")
                    } footer: {
                        Text("Зелёная точка — страница реально выделена в памяти. Пустые страницы читаются как нули и не занимают ОЗУ.")
                    }
                }
                .frame(maxHeight: 240)

                Divider()

                if let address = model.selectedPageAddress {
                    HexDumpView(address: address, bytes: model.selectedPageBytes)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "memorychip")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Выберите страницу")
                            .font(.headline)
                        Text("Нажмите на страницу выше, чтобы увидеть её содержимое.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Память")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct HexDumpView: View {
    let address: UInt64
    let bytes: [UInt8]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: "Страница 0x%016llX", address))
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 8)

            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<(bytes.count / 16), id: \.self) { line in
                        HexLine(lineAddress: address + UInt64(line * 16),
                                bytes: Array(bytes[(line * 16)..<(line * 16 + 16)]))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
    }
}

struct HexLine: View {
    let lineAddress: UInt64
    let bytes: [UInt8]

    private var hexPart: String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private var asciiPart: String {
        bytes.map { b -> String in
            (0x20...0x7E).contains(b) ? String(Character(UnicodeScalar(b))) : "."
        }.joined()
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(String(format: "%08llX", lineAddress))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(hexPart)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
            Text(asciiPart)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.green)
        }
    }
}
