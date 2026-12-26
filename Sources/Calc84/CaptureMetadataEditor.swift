#if os(iOS)
import SwiftUI
import CalcCore

extension VaultModel {
    func saveCaptureMetadata(id: UUID, captured: Date?, latitude: Double?, longitude: Double?) async throws {
        guard unlocked else { throw VaultError.locked }
        guard !busy else { throw VaultError.changed }
        let ticket = generation, operation = beginOperation()
        defer { endOperation(operation) }
        let result = try await engine.updateCaptureMetadata(id: id, captured: captured,
                                                           latitude: latitude, longitude: longitude)
        guard recordCommittedChange(in: ticket) else { throw VaultError.locked }
        items = result
        scheduleAutomaticBackup()
    }
}

struct CaptureMetadataEditor: View {
    let item: VaultItem
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var hasLocation: Bool
    @State private var latitude: String
    @State private var longitude: String
    @State private var saving = false
    @State private var error: String?
    @FocusState private var editing: Bool

    init(item: VaultItem) {
        self.item = item
        _hasDate = State(initialValue: item.captured != nil)
        // An unknown capture time stays unknown unless the user explicitly enables it.
        _date = State(initialValue: item.captured ?? item.added)
        _hasLocation = State(initialValue: item.latitude != nil && item.longitude != nil)
        _latitude = State(initialValue: item.latitude.map { String($0) } ?? "")
        _longitude = State(initialValue: item.longitude.map { String($0) } ?? "")
    }

    static func coordinate(_ input: String, limit: Double) -> Double? {
        let decimal = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "−", with: "-")
        guard let value = Double(decimal), value.isFinite, abs(value) <= limit else { return nil }
        return value
    }
    private var lat: Double? { hasLocation ? Self.coordinate(latitude, limit: 90) : nil }
    private var lon: Double? { hasLocation ? Self.coordinate(longitude, limit: 180) : nil }
    private var locationValid: Bool { !hasLocation || (lat != nil && lon != nil) }
    private var modified: Bool {
        (hasDate ? date : nil) != item.captured || lat != item.latitude || lon != item.longitude
    }
    private var seconds: Binding<Int> {
        Binding(get: { Calendar.current.component(.second, from: date) }, set: { value in
            let old = Calendar.current.component(.second, from: date)
            date = date.addingTimeInterval(TimeInterval(value - old))
        })
    }
    var body: some View {
        ThemedForm {
            Section {
                if item.captured == nil { Toggle("Set capture date", isOn: $hasDate) }
                if hasDate {
                    DatePicker("Captured", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    Stepper("Seconds · \(seconds.wrappedValue)", value: seconds, in: 0...59)
                }
            } header: { Text("Date and time") } footer: {
                if hasDate {
                    Text("Shown in \(TimeZone.current.identifier). The import date stays the same.")
                } else {
                    Text("No stored date. Turn this on to choose when it was taken.")
                }
            }
            Section {
                Toggle("Store a location", isOn: $hasLocation)
                if hasLocation {
                    coordinateField("Latitude", value: $latitude, hint: "−90 to 90")
                    coordinateField("Longitude", value: $longitude, hint: "−180 to 180")
                    if !locationValid {
                        Text("Enter decimal degrees. South and west use negative values.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Location") } footer: {
                Text("Changes apply to the encrypted library and future backups. Original files still contain their original metadata. Use a metadata-free photo copy to share without GPS.")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .disabled(saving)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Date & Location").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(saving)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    editing = false
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await vault.saveCaptureMetadata(id: item.id, captured: hasDate ? date : nil,
                                                                latitude: lat, longitude: lon)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(vault.busy || saving || !modified || !locationValid)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editing = false }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func coordinateField(_ label: String, value: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: value, prompt: Text(hint))
                .keyboardType(.numbersAndPunctuation).focused($editing)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel(label)
                .frame(minHeight: 44)
        }
    }
}
#endif
