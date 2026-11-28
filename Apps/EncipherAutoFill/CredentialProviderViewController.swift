import AuthenticationServices
import SwiftUI

final class CredentialProviderViewController: ASCredentialProviderViewController {
    private let model = AutoFillModel()

    #if os(macOS)
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 520))
    }
    #endif

    override func viewDidLoad() {
        super.viewDidLoad()
        model.onSelect = { [weak self] username, password in
            self?.extensionContext.completeRequest(
                withSelectedCredential: ASPasswordCredential(user: username, password: password)
            )
        }
        model.onCancel = { [weak self] in
            self?.extensionContext.cancelRequest(withError: ASExtensionError(.userCanceled))
        }
        embed(AutoFillRootView(model: model))
    }

    /// The user opened Encipher from the password bar / AutoFill menu.
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        Task { await model.start(serviceIdentifiers: serviceIdentifiers.map(\.identifier)) }
    }

    /// The user tapped a QuickType suggestion. Without biometric unlock the key isn't available,
    /// so ask the system to show our UI (it then calls `prepareInterfaceToProvideCredential`).
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: ASExtensionError(.userInteractionRequired))
    }

    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        let identity = credentialRequest.credentialIdentity
        let itemID = identity.recordIdentifier.flatMap(UUID.init(uuidString:))
        Task {
            await model.start(serviceIdentifiers: [identity.serviceIdentifier.identifier], itemID: itemID)
        }
    }

    private func embed(_ rootView: some View) {
        #if os(iOS)
        let host = UIHostingController(rootView: rootView)
        #else
        let host = NSHostingController(rootView: rootView)
        #endif
        addChild(host)
        host.view.frame = view.bounds
        #if os(iOS)
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #else
        host.view.autoresizingMask = [.width, .height]
        #endif
        view.addSubview(host.view)
        #if os(iOS)
        host.didMove(toParent: self)
        #endif
    }
}
