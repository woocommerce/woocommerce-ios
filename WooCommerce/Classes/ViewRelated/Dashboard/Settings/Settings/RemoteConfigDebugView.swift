import SwiftUI
import Yosemite

struct RemoteConfigDebugView: View {
    @State private var rows: [RemoteConfigDebugRow] = []
    @State private var searchText = ""
    @State private var isFetching = false
    @State private var fetchFailure: RemoteConfigFetchFailure?

    private var filteredRows: [RemoteConfigDebugRow] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return query.isEmpty ? rows : rows.filter { $0.wireName.lowercased().contains(query) }
    }

    var body: some View {
        List {
            if let fetchFailure {
                Text("Fetch failed: \(String(describing: fetchFailure))")
                    .foregroundStyle(.secondary)
            }
            ForEach(filteredRows) { row in
                NavigationLink(destination: RemoteConfigDebugDetailView(wireName: row.wireName)) {
                    VStack(alignment: .leading) {
                        Text(row.wireName)
                        ForEach(row.subtitles, id: \.self) { subtitle in
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search remote config")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Fetch now", systemImage: "arrow.clockwise") {
                    isFetching = true
                    Task { await fetchNow() }
                }
                .disabled(isFetching)
                Button("Reset All", systemImage: "eraser") {
                    ServiceLocator.remoteConfigService.removeAllOverrides()
                    rows = RemoteConfigDebugRow.current()
                }
            }
        }
        .navigationTitle("Remote Config")
        .onAppear { rows = RemoteConfigDebugRow.current() }
    }

    private func fetchNow() async {
        fetchFailure = await ServiceLocator.remoteConfigService.refresh(force: true)
        rows = RemoteConfigDebugRow.current()
        isFetching = false
    }
}

private struct RemoteConfigDebugDetailView: View {
    let wireName: String
    @State private var row: RemoteConfigDebugRow?
    @State private var choice = RemoteConfigDebugRow.Choice.server
    @State private var text = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        List {
            if let row {
                Section {
                    option("Override", .override) {
                        isFieldFocused = true
                    }
                    option("Server", .server, isDisabled: row.fetched == nil)
                    option("Default", .appDefault)
                }
                Section {
                    switch choice {
                    case .override:
                        TextField(RemoteConfigDebugRow.plain(row.defaultValue), text: $text)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($isFieldFocused)
                    case .server:
                        Text(row.fetched.map(RemoteConfigDebugRow.plain) ?? "Not sent")
                    case .appDefault:
                        Text(RemoteConfigDebugRow.plain(row.defaultValue))
                    }
                } header: {
                    Text("Value")
                } footer: {
                    switch choice {
                    case .override: Text("Used only on this device.")
                    case .server: Text("Sent by the server.")
                    case .appDefault: Text(row.fetched == nil ? "The server sends nothing, so the app uses its default." : "Built into the app.")
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save", action: save).disabled(!canSave)
            }
        }
        .navigationTitle(wireName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    private var savedText: String {
        row?.override.map(RemoteConfigDebugRow.plain) ?? ""
    }

    private var canSave: Bool {
        guard let row, choice != row.savedChoice || (choice == .override && text != savedText) else {
            return false
        }
        return choice != .override || row.overrideValue(from: text) != nil
    }

    private func option(_ title: String,
                        _ option: RemoteConfigDebugRow.Choice,
                        isDisabled: Bool = false,
                        onSelect: @escaping () -> Void = {}) -> some View {
        Button {
            choice = option
            onSelect()
        } label: {
            HStack {
                Text(title).foregroundStyle(isDisabled ? Color.secondary : Color.primary)
                Spacer()
                if choice == option {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
        }
        .disabled(isDisabled)
    }

    private func save() {
        guard let row else {
            return
        }
        let value: RemoteConfigValue? = switch choice {
        case .override: row.overrideValue(from: text)
        case .server: nil
        case .appDefault: row.defaultOverride
        }
        ServiceLocator.remoteConfigService.setOverride(value, forKey: wireName)
        isFieldFocused = false
        reload()
    }

    private func reload() {
        row = RemoteConfigDebugRow.current().first { $0.wireName == wireName }
        choice = row?.savedChoice ?? .server
        text = choice == .override ? savedText : ""
    }
}

struct RemoteConfigDebugRow: Identifiable, Equatable {
    let wireName: String
    let effective: RemoteConfigValue
    let fetched: RemoteConfigValue?
    let defaultValue: RemoteConfigValue
    let override: RemoteConfigValue?

    var id: String { wireName }

    var subtitles: [String] {
        let server = "Server: \(fetched.map(Self.literal) ?? "not sent")"
        guard let override else {
            return [server]
        }
        let literal = Self.literal(override)
        return [server, effective == override ? "Overridden locally: \(literal)" : "Local override ignored: \(literal)"]
    }

    enum Choice {
        case override, server, appDefault
    }

    /// Forcing the default while the server sends a value is stored as an override equal to the default.
    var savedChoice: Choice {
        guard let override else {
            return fetched == nil ? .appDefault : .server
        }
        return override == defaultValue ? .appDefault : .override
    }

    /// Pins the default over the server's value; nil when nothing was fetched.
    var defaultOverride: RemoteConfigValue? {
        fetched == nil ? nil : defaultValue
    }

    /// Nil when the text is not a value of the key's type, which keeps Save disabled.
    func overrideValue(from text: String) -> RemoteConfigValue? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return nil
        }
        switch defaultValue {
        case .string:
            return .string(text)
        case .int:
            return Int32(text).map { RemoteConfigValue.int(Int($0)) }
        case .double:
            // The override store cannot encode nan or infinity, so saving one would do nothing.
            return Double(text).flatMap { $0.isFinite ? RemoteConfigValue.double($0) : nil }
        case .bool:
            return Bool(text).map(RemoteConfigValue.bool)
        }
    }

    /// Strings in quotes, so the list tells `"5"` from `5`.
    static func literal(_ value: RemoteConfigValue) -> String {
        if case .string(let string) = value {
            return "\"\(string)\""
        }
        return plain(value)
    }

    static func plain(_ value: RemoteConfigValue) -> String {
        switch value {
        case .string(let value): value
        case .int(let value): "\(value)"
        case .double(let value): "\(value)"
        case .bool(let value): "\(value)"
        }
    }

    static func current() -> [RemoteConfigDebugRow] {
        let service = ServiceLocator.remoteConfigService
        let fetched = service.fetchedConfig
        let overrides = service.overrides
        // JSON stores a whole double as an int, so stored values are read back as the key's type.
        return AnyRemoteConfigKey.all.sorted { $0.wireName < $1.wireName }.map { key in
            RemoteConfigDebugRow(wireName: key.wireName,
                                 effective: service.value(for: key),
                                 fetched: fetched?[key.wireName].map { key.convert($0) ?? $0 },
                                 defaultValue: key.defaultValue,
                                 override: overrides[key.wireName].map { key.convert($0) ?? $0 })
        }
    }
}

#Preview {
    RemoteConfigDebugView()
}
