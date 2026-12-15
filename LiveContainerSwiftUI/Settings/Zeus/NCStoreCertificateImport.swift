//
//  NCStoreCertificateImport.swift
//  LiveContainerSwiftUI
//
//  The AltStore / SideStore certificate row. Which store is asked is decided
//  from how this copy was installed (LCUtils.installedStore): the store
//  declares a UTType when it installs an app, and its app group is the
//  fallback. A copy that neither store installed shows no row at all.
//
//  SideStore keeps its active certificate in the shared keychain service, so
//  that is read directly; otherwise (and for AltStore) the store's certificate
//  export URL is opened, which calls back into livecontainer://certificate.
//  Pushing a certificate in from outside (Baristore and friends) is that same
//  callback route and is left untouched.
//

import SwiftUI
import Security
import UIKit

enum NCExternalCertStore {
    case sideStore
    case altStore

    var displayName: String {
        switch self {
        case .sideStore: "SideStore"
        case .altStore: "AltStore"
        }
    }

    var certificateCallbackScheme: String {
        switch self {
        case .sideStore: "sidestore"
        case .altStore: "altstore-classic"
        }
    }

    /// The store this copy came from, or nil when neither installed it.
    static var installed: NCExternalCertStore? {
        switch LCUtils.installedStore() {
        case .sideStore: .sideStore
        case .altStore: .altStore
        default: nil
        }
    }
}

@MainActor
enum NCStoreCertificateImport {
    /// Reads the certificate + password a SideStore-style signer stores under
    /// the shared keychain service. Nil when absent or unreadable.
    static func readKeychainCertificate() -> (data: Data, password: String)? {
        func read(account: String) -> Data? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccount as String: account,
                kSecAttrService as String: "com.kdt.livecontainer",
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else {
                return nil
            }
            return item as? Data
        }

        guard let certData = read(account: "signingCertificate") else { return nil }
        var password = ""
        if let passwordData = read(account: "signingCertificatePassword"),
           let value = String(data: passwordData, encoding: .utf8) {
            password = value
        }
        return (certData, password)
    }

    /// Stores a certificate the way the store callback route does.
    static func store(_ data: Data, password: String) {
        ZeusCertificateImport.store(data, password: password)
    }

    /// Opens the store's certificate export, which calls back into the
    /// livecontainer certificate URL handled by HomeRouter.
    @discardableResult
    static func openStoreExport(_ store: NCExternalCertStore) -> Bool {
        let callback = "livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29"
        let urlString = "\(store.certificateCallbackScheme)://certificate?callback_template=\(callback)"
        guard let url = URL(string: urlString) else { return false }
        UIApplication.shared.open(url)
        return true
    }
}

/// The row under Import Certificate. Renders nothing unless AltStore or
/// SideStore installed this copy; once a certificate is stored it offers a
/// refresh from the same store instead.
struct NCStoreCertificateButton: View {
    @Environment(ZeusConnection.self) private var connection

    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        if let store = NCExternalCertStore.installed {
            Button {
                run(store)
            } label: {
                HStack {
                    Text(title(for: store))
                    if isWorking {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isWorking)
            .alert(
                "lc.common.error".loc,
                isPresented: Binding<Bool>.isPresented(for: $errorMessage),
                presenting: errorMessage
            ) { _ in
                Button("lc.common.ok".loc) {}
            } message: { message in
                Text(message)
            }
        }
    }

    /// "Import Certificate from X" until one is stored, then "Refresh
    /// Certificate from X".
    private func title(for store: NCExternalCertStore) -> String {
        let key = connection.hasCertificate
            ? "nc.settings.refreshFromStore %@"
            : "nc.settings.importFromStore %@"
        return String(format: key.loc, store.displayName)
    }

    private func run(_ store: NCExternalCertStore) {
        isWorking = true
        Task {
            defer { isWorking = false }

            if let keychain = NCStoreCertificateImport.readKeychainCertificate() {
                NCStoreCertificateImport.store(keychain.data, password: keychain.password)
                connection.reload()
                return
            }
            if !NCStoreCertificateImport.openStoreExport(store) {
                errorMessage = "nc.settings.storeOpenFailed".loc
            }
        }
    }
}
