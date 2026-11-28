import AuthenticationServices
import EncipherAutoFillCore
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
        model.onPassword = { [weak self] username, password in
            self?.extensionContext.completeRequest(
                withSelectedCredential: ASPasswordCredential(user: username, password: password)
            )
        }
        model.onOneTimeCode = { [weak self] code in
            if #available(iOS 18.0, macOS 15.0, *) {
                self?.extensionContext.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: code))
            }
        }
        model.onPasskeyAssertion = { [weak self] assertion, relyingPartyID, clientDataHash in
            self?.extensionContext.completeAssertionRequest(using: ASPasskeyAssertionCredential(
                userHandle: assertion.userHandle,
                relyingParty: relyingPartyID,
                signature: assertion.signature,
                clientDataHash: clientDataHash,
                authenticatorData: assertion.authenticatorData,
                credentialID: assertion.credentialID
            ))
        }
        model.onPasskeyRegistration = { [weak self] registration, request, itemID in
            // Make the new passkey show up as a suggestion straight away.
            try? await ASCredentialIdentityStore.shared.saveCredentialIdentities([
                ASPasskeyCredentialIdentity(
                    relyingPartyIdentifier: request.relyingPartyID,
                    userName: request.userName,
                    credentialID: registration.passkey.credentialID,
                    userHandle: request.userHandle,
                    recordIdentifier: itemID.uuidString
                ),
            ])
            _ = await self?.extensionContext.completeRegistrationRequest(using: ASPasskeyRegistrationCredential(
                relyingParty: request.relyingPartyID,
                clientDataHash: request.clientDataHash,
                credentialID: registration.passkey.credentialID,
                attestationObject: registration.attestationObject
            ))
        }
        model.onCancel = { [weak self] in
            self?.extensionContext.cancelRequest(withError: ASExtensionError(.userCanceled))
        }
        embed(AutoFillRootView(model: model))
    }

    /// The user opened Encipher from the password bar / AutoFill menu.
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        start(.password(serviceIdentifiers: serviceIdentifiers.map(\.identifier), itemID: nil))
    }

    /// A website asked to sign in with a passkey and the user chose Encipher.
    override func prepareCredentialList(
        for serviceIdentifiers: [ASCredentialServiceIdentifier],
        requestParameters: ASPasskeyCredentialRequestParameters
    ) {
        start(.passkeyAssertion(
            relyingPartyID: requestParameters.relyingPartyIdentifier,
            clientDataHash: requestParameters.clientDataHash,
            allowedCredentialIDs: requestParameters.allowedCredentials,
            itemID: nil
        ))
    }

    /// A site asked for a verification code and the user chose Encipher.
    @available(iOS 18.0, macOS 15.0, *)
    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        start(.oneTimeCode(serviceIdentifiers: serviceIdentifiers.map(\.identifier), itemID: nil))
    }

    /// The user tapped a QuickType suggestion. The vault key isn't available without UI
    /// (password or biometric prompt), so ask the system to show ours.
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: ASExtensionError(.userInteractionRequired))
    }

    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        let identity = credentialRequest.credentialIdentity
        let itemID = identity.recordIdentifier.flatMap(UUID.init(uuidString:))
        if let passkeyRequest = credentialRequest as? ASPasskeyCredentialRequest,
           let passkeyIdentity = passkeyRequest.credentialIdentity as? ASPasskeyCredentialIdentity {
            start(.passkeyAssertion(
                relyingPartyID: passkeyIdentity.relyingPartyIdentifier,
                clientDataHash: passkeyRequest.clientDataHash,
                allowedCredentialIDs: [passkeyIdentity.credentialID],
                itemID: itemID
            ))
        } else if #available(iOS 18.0, macOS 15.0, *), credentialRequest.type == .oneTimeCode {
            start(.oneTimeCode(serviceIdentifiers: [identity.serviceIdentifier.identifier], itemID: itemID))
        } else {
            start(.password(serviceIdentifiers: [identity.serviceIdentifier.identifier], itemID: itemID))
        }
    }

    /// A website asked to create a passkey and the user chose Encipher.
    override func prepareInterface(forPasskeyRegistration registrationRequest: any ASCredentialRequest) {
        guard let request = registrationRequest as? ASPasskeyCredentialRequest,
              let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity
        else {
            extensionContext.cancelRequest(withError: ASExtensionError(.failed))
            return
        }
        start(.passkeyRegistration(AutoFillModel.PasskeyRegistrationRequest(
            relyingPartyID: identity.relyingPartyIdentifier,
            userName: identity.userName,
            userHandle: identity.userHandle,
            clientDataHash: request.clientDataHash,
            supportedAlgorithms: request.supportedAlgorithms.map(\.rawValue)
        )))
    }

    private func start(_ request: AutoFillModel.Request) {
        Task { await model.start(request) }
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
