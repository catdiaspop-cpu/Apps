import SwiftUI

struct Notebook: View {
    @EnvironmentObject var k: Kernel
    @State private var browsing = false
    @State private var search = ""
    @State private var deleting = false
    @FocusState private var editing: Bool
    private var notes: [String] { k.os.session.archive ?? [] }

    func select(_ index: Int?) {
        var history = notes
        let next = index.map { history.remove(at: $0) } ?? ""
        let current = k.os.session.note
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { history.insert(current, at: 0) }
        k.os.session.archive = history
        k.os.session.note = next
        browsing = false
        search = ""
        editing = index == nil
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Button { editing = false; browsing.toggle() } label: {
                    Label(browsing ? "Назад" : "Записи", systemImage: browsing ? "chevron.left" : "list.bullet")
                }
                Spacer()
                if editing {
                    Button("Готово") { editing = false }.bold()
                } else if !browsing {
                    ShareLink(item: k.os.session.note) { Image(systemName: "square.and.arrow.up") }
                    Button { deleting = true } label: { Image(systemName: "trash") }.disabled(k.os.session.note.isEmpty)
                }
                Button { select(nil) } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("Новая заметка")
            }.foregroundStyle(.yellow).frame(height: 30)
            Divider()
            if browsing {
                TextField("Поиск по записям", text: $search).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(0..<(notes.count + 1), id: \.self) { i in
                            let text = i == 0 ? k.os.session.note : notes[i-1]
                            if !text.isEmpty && (search.isEmpty || text.localizedCaseInsensitiveContains(search)) {
                                Button {
                                    if i == 0 { browsing = false } else { select(i-1) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(text.components(separatedBy: .newlines).first ?? "").bold().lineLimit(1)
                                        Text("\(text.count) симв.").font(.caption).foregroundStyle(.secondary)
                                    }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                }.scrollDismissesKeyboard(.immediately)
            } else {
                TextEditor(text: $k.os.session.note).focused($editing).font(.system(size: 16)).lineSpacing(4)
                    .scrollContentBackground(.hidden).scrollDismissesKeyboard(.interactively)
                    .overlay(alignment: .topLeading) {
                        if k.os.session.note.isEmpty {
                            Text("Начните писать…").foregroundStyle(.secondary).padding(7).allowsHitTesting(false)
                        }
                    }
                Text("\(k.os.session.note.count) симв.").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.alert("Удалить текущую запись?", isPresented: $deleting) {
            Button("Удалить", role: .destructive) { k.os.session.note = ""; editing = false }
            Button("Отмена", role: .cancel) {}
        }
    }
}
