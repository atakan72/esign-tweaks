import SwiftUI

/// One device of the Apple account (GET /api/devices).
struct DeviceEntry: Decodable, Identifiable {
    var id: String
    var name: String
    var udid: String
    var model: String?
    var on: Bool
    var added: String?

    private enum K: String, CodingKey { case id, name, udid, model, on, added }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s } else { id = String(try c.decode(Int.self, forKey: .id)) }
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        udid = (try? c.decode(String.self, forKey: .udid)) ?? ""
        model = try? c.decode(String.self, forKey: .model)
        on = (try? c.decode(Bool.self, forKey: .on)) ?? true
        if let t = try? c.decode(Double.self, forKey: .added) { added = Date(timeIntervalSince1970: t).formatted(date: .numeric, time: .omitted) }
        else { added = (try? c.decode(String.self, forKey: .added)).map { String($0.prefix(10)) } }
    }
}

struct DeviceList: Decodable { var devices: [DeviceEntry]; var max: Int? }

/// Gerät tab: slots at Apple, enable/disable, add by UDID. Online only; offline the last list is shown read-only.
struct DevicesSection: View {
    @ObservedObject var model: Model
    let tick: Int
    @State private var list: DeviceList?
    @State private var cached = false
    @State private var removing: DeviceEntry?
    @State private var adding = false
    @State private var renaming: DeviceEntry?
    @State private var newName = ""
    private static let cacheFile = URL.cachesDirectory.appending(path: "devices.json")

    var body: some View {
        Section {
            if let l = list {
                ForEach(l.devices) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(d.name.isEmpty ? "Gerät" : d.name).font(.headline)
                            if !d.on { Text("entfernt").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1).background(.gray.opacity(0.3), in: .capsule) }
                        }
                        Text([d.model, String(d.udid.prefix(8)), d.added].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .opacity(d.on ? 1 : 0.6)
                    .swipeActions { actions(d) }
                    .contextMenu { actions(d) }
                }
            } else {
                Text(model.offline ? "Keine Liste gespeichert." : "Lädt …").foregroundStyle(.secondary)
            }
            if !model.offline { Button("Gerät per UDID hinzufügen", systemImage: "plus") { adding = true } }
        } header: {
            Text(list.map { "Geräte bei Apple – \($0.devices.count) / \($0.max ?? 100) belegt" } ?? "Geräte bei Apple")
        } footer: {
            if cached || model.offline { Text("Zwischengespeicherte Liste – nur lesen.") }
        }
        .task(id: tick) { await load() }
        .confirmationDialog("„\(removing?.name ?? "")“ entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { if let d = removing { Task { await toggle(d, false) } } }
        } message: { Text("Der Platz bei Apple bleibt bis zur jährlichen Verlängerung belegt.") }
        .alert("Gerät umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Speichern") { if let d = renaming { Task { await rename(d, newName) } } }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Der Name wird bei Apple geändert.") }
        .sheet(isPresented: $adding) { AddDeviceSheet(model: model) { Task { await load() } } }
    }

    @ViewBuilder private func actions(_ d: DeviceEntry) -> some View {
        if !model.offline && !cached {
            Button("Umbenennen") { newName = d.name; renaming = d }.tint(.orange)
            if d.on { Button("Entfernen", role: .destructive) { removing = d } }
            else { Button("Aktivieren") { Task { await toggle(d, true) } }.tint(.green) }
        }
    }

    private func rename(_ d: DeviceEntry, _ name: String) async {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if let (code, data) = try? await Server.postJSON("/api/devices/\(d.id)", ["name": n]) {
            if let e = Server.failure(code, data) { model.msg = e }
        } else { model.msg = "Server nicht erreichbar. Ist Tailscale an?" }
        await load()
    }

    private func toggle(_ d: DeviceEntry, _ on: Bool) async {
        await model.perform("/api/devices/\(d.id)", ["on": on])
        await load()
    }

    private func load() async {
        if !model.offline, let (code, data) = try? await Server.send("GET", "/api/devices"), (200..<300).contains(code),
           let l = try? JSONDecoder().decode(DeviceList.self, from: data) {
            list = l
            cached = false
            try? data.write(to: Self.cacheFile)
            return
        }
        if let data = try? Data(contentsOf: Self.cacheFile), let l = try? JSONDecoder().decode(DeviceList.self, from: data) { list = l; cached = true }
    }
}

struct AddDeviceSheet: View {
    @ObservedObject var model: Model
    var done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var udid = ""
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focus: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("UDID", text: $udid).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus)
                    TextField("Name (z. B. iPhone von Anna)", text: $name).submitLabel(.done).onSubmit(add)
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                    else { Text("Die UDID steht in Einstellungen › Allgemein › Info, oder am Surface unter „Gerät hinzufügen“.") }
                }
            }
            .navigationTitle("Gerät hinzufügen")
            .keyboardDone()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(busy ? "…" : "Hinzufügen", action: add).disabled(busy || udid.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            .task { focus = true }
        }
        .presentationDetents([.medium])
    }

    private func add() {
        hideKeyboard()
        let u = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let (code, d) = try await Server.postJSON("/api/devices", ["udid": u, "name": name.trimmingCharacters(in: .whitespaces)])
                if let e = Server.failure(code, d) { error = e; return }
                dismiss()
                await model.settle()
                done()
            } catch { self.error = "Server nicht erreichbar. Ist Tailscale an?" }
        }
    }
}
