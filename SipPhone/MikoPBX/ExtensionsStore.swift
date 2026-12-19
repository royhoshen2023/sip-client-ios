import Foundation

/// Holds the extension list for the Extensions tab and refreshes it from MikoPBX.
@MainActor
final class ExtensionsStore: ObservableObject {
    static let shared = ExtensionsStore()

    @Published private(set) var settings = PbxApiSettings.load()
    @Published private(set) var extensions: [ExtensionStatus] = []
    @Published private(set) var errorText: String?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isLoading = false

    private let client = MikoPBXClient()

    var onlineCount: Int { extensions.filter { $0.state == .available }.count }

    func update(_ newSettings: PbxApiSettings) {
        newSettings.save()
        settings = newSettings
        extensions = []
        errorText = nil
        lastUpdated = nil
    }

    func refresh() async {
        guard settings.isComplete, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            extensions = try await client.fetchExtensionStatuses(settings)
            errorText = nil
            lastUpdated = Date()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorText = error.localizedDescription
        }
    }
}
