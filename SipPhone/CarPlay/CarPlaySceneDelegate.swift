import CarPlay
import Combine
import UIKit

/// SipPhone on the car's screen: a Recents tab and an Extensions tab with live status. Tapping a row
/// places the call through CallKit, and the car then shows its own call screen (CarPlay apps can't
/// draw a dialer or call screen themselves). Account settings stay on the iPhone.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var recentsTemplate: CPListTemplate?
    private var extensionsTemplate: CPListTemplate?
    private var subscriptions = Set<AnyCancellable>()

    private var sip: SipManager { .shared }
    private var presence: PresenceManager { .shared }

    // MARK: - Connect and disconnect

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        appLog("SipPhone: CarPlay connected")
        self.interfaceController = interfaceController

        let recents = CPListTemplate(title: "Recents", sections: [])
        recents.tabTitle = "Recents"
        recents.tabImage = UIImage(systemName: "clock.fill")
        let extensions = CPListTemplate(title: "Extensions", sections: [])
        extensions.tabTitle = "Extensions"
        extensions.tabImage = UIImage(systemName: "person.3.fill")
        recentsTemplate = recents
        extensionsTemplate = extensions
        refresh()
        interfaceController.setRootTemplate(CPTabBarTemplate(templates: [recents, extensions]),
                                            animated: false, completion: nil)

        // Keep both lists current while the car is connected. Presence changes come in bursts
        // (one NOTIFY per extension), so they're gathered for a second before redrawing.
        // @Published fires before the value changes, so every redraw waits at least a moment.
        Publishers.MergeMany(
            presence.$watched.map { _ in () }.eraseToAnyPublisher(),
            presence.$presence.map { _ in () }.eraseToAnyPublisher(),
            presence.$isActive.map { _ in () }.eraseToAnyPublisher(),
            presence.$isLoadingDirectory.map { _ in () }.eraseToAnyPublisher(),
            presence.$directoryError.map { _ in () }.eraseToAnyPublisher()
        )
        .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
        .merge(with: Publishers.MergeMany(
            CallHistory.shared.$records.map { _ in () }.eraseToAnyPublisher(),
            sip.$isRegistered.map { _ in () }.eraseToAnyPublisher(),
            sip.$settings.map { _ in () }.eraseToAnyPublisher()
        ).debounce(for: .milliseconds(200), scheduler: DispatchQueue.main))
        .sink { [weak self] in self?.refresh() }
        .store(in: &subscriptions)

        // The extension list is normally loaded when the phone's Extensions tab opens; in the car
        // the phone may not have been opened, so load it now (it's cached between launches).
        Task { await PresenceManager.shared.refreshDirectory() }
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        appLog("SipPhone: CarPlay disconnected")
        subscriptions.removeAll()
        recentsTemplate = nil
        extensionsTemplate = nil
        self.interfaceController = nil
    }

    /// Siri in the car ("call 203 with SipPhone") can hand the call to this scene instead of the phone's,
    /// either when the scene starts or while it's running.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        connectionOptions.userActivities.forEach { CallIntentHandler.dial(from: $0) }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        CallIntentHandler.dial(from: userActivity)
    }

    // MARK: - Lists

    private func refresh() {
        let ready = sip.settings.isComplete
        let blankTitle = ready ? nil : ["Set up SipPhone on your iPhone", "Set up on iPhone"]
        let blankSubtitle = ready ? nil : ["Enter your SIP account in SipPhone's Account tab."]

        if let recents = recentsTemplate {
            recents.updateSections(ready ? recentsSections() : [])
            recents.emptyViewTitleVariants = blankTitle ?? ["No recent calls"]
            recents.emptyViewSubtitleVariants = blankSubtitle ?? []
        }
        if let extensions = extensionsTemplate {
            extensions.updateSections(ready ? extensionsSections() : [])
            extensions.emptyViewTitleVariants = blankTitle
                ?? [presence.isLoadingDirectory ? "Loading extensions…" : "No extensions"]
            extensions.emptyViewSubtitleVariants = blankSubtitle
                ?? (presence.directoryError.map { [$0] } ?? [])
        }
    }

    private func recentsSections() -> [CPListSection] {
        let limit = max(1, CPListTemplate.maximumItemCount)
        let items = CallHistory.shared.records.prefix(limit).map { record -> CPListItem in
            let name = record.knownName
            let item = CPListItem(text: name.isEmpty ? record.number : name,
                                  detailText: "\(record.detailText(name: name)) · \(record.whenText)",
                                  image: Self.symbol(record.iconName, color: record.isMissed ? .systemRed : .label))
            item.handler = { [weak self] _, completion in
                self?.call(record.number)
                completion()
            }
            return item
        }
        return [CPListSection(items: items)]
    }

    private func extensionsSections() -> [CPListSection] {
        let limit = max(1, CPListTemplate.maximumItemCount)
        let me = sip.settings.username
        let live = presence.isActive
        let items = presence.watched
            .filter { $0.number != me && !$0.isDisabled }
            .prefix(limit)
            .map { ext -> CPListItem in
                let state = live ? presence.presence[ext.number] : nil
                let item = CPListItem(text: ext.name.isEmpty ? ext.number : "\(ext.name) (\(ext.number))",
                                      detailText: ext.statusText(live: state),
                                      image: Self.dot(Self.color(for: ext.shownState(live: state))))
                item.handler = { [weak self] _, completion in
                    self?.call(ext.number)
                    completion()
                }
                return item
            }
        let header = live ? nil : "Not registered: status may be out of date"
        return [CPListSection(items: Array(items), header: header, sectionIndexTitle: nil)]
    }

    private func call(_ number: String) {
        guard sip.isRegistered else {
            showAlert("SipPhone isn't connected to the PBX yet. Try again in a moment.")
            return
        }
        appLog("SipPhone: CarPlay call to \(number)")
        sip.dial(number)
    }

    private func showAlert(_ message: String) {
        guard let interfaceController else { return }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [
            CPAlertAction(title: "OK", style: .cancel) { _ in
                interfaceController.dismissTemplate(animated: true, completion: nil)
            },
        ])
        interfaceController.presentTemplate(alert, animated: true, completion: nil)
    }

    // MARK: - Images

    /// The same colours the phone's Extensions tab uses.
    private static func color(for state: ExtensionPresence?) -> UIColor {
        switch state {
        case .available?: return .systemGreen
        case .ringing?: return .systemOrange
        case .onCall?, .onHold?: return .systemRed
        case .offline?: return .systemGray
        case .notFound?, .failed?: return .systemYellow
        case .waiting?, nil: return .systemGray.withAlphaComponent(0.4)
        }
    }

    private static func symbol(_ name: String, color: UIColor) -> UIImage? {
        UIImage(systemName: name)?.withTintColor(color, renderingMode: .alwaysOriginal)
    }

    /// A status dot, centred in a square so the list rows line up.
    private static func dot(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 44, height: 44)
        return UIGraphicsImageRenderer(size: size).image { _ in
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: 12, y: 12, width: 20, height: 20)).fill()
        }
    }
}
