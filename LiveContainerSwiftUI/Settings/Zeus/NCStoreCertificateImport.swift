//
//  NCStoreCertificateImport.swift
//  LiveContainerSwiftUI
//
//  Imports the signing certificate from an installed AltStore or SideStore.
//  Two routes, matching LiveContainer: when the store keeps its signing
//  certificate in the shared keychain service LiveContainer reads, take it
//  directly; otherwise ask the store to export it through its certificate
//  URL callback, which returns to the livecontainer:// certificate route.
//

import SwiftUI
import Security
import UIKit

enum NCExternalCertStore: String, Identifiable, CaseIterable {
    case sideStore
    case altStore

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sideStore: "SideStore"
        case .altStore: "AltStore"
        }
    }

    /// URL schemes the store is detected by.
    var querySchemes: [String] {
        switch self {
        case .sideStore: ["sidestore"]
        case .altStore: ["altstore-classic", "altstore"]
        }
    }

    /// Scheme used to invoke the store's certificate-export callback.
    var certificateCallbackScheme: String {
        switch self {
        case .sideStore: "sidestore"
        case .altStore: "altstore-classic"
        }
    }

    var isInstalled: Bool {
        querySchemes.contains { scheme in
            guard let url = URL(string: "\(scheme)://") else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }
}

@MainActor
enum NCStoreCertificateImport {
    /// Reads the certificate + password a SideStore-style signer stores under
    /// the shared keychain service. Returns nil when absent or unreadable; the
    /// caller then falls back to the store URL export.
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

    /// Validates the .p12 belongs to this app's team and stores it as the
    /// active certificate. Throws the same invalid-certificate error manual
    /// import uses when ZSign cannot open it or the team differs.
    static func accept(_ data: Data, password: String) async throws {
        let team = await ZeusCertificateImport.teamID(of: data, password: password)
        guard let team, team == LCSharedUtils.teamIdentifier() else {
            throw NSError(domain: "NCSourceCert", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "lc.settings.invalidCertError".loc
            ])
        }
        ZeusCertificateImport.store(data, password: password)
    }

    /// Opens AltStore/SideStore's certificate export, which calls back into
    /// the livecontainer certificate URL handled by HomeRouter.
    static func openStoreExport(_ store: NCExternalCertStore) -> Bool {
        // The callback template is URL-encoded exactly as LiveContainer sends
        // it; the store substitutes the base64 certificate and password.
        let callback = "livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29"
        let urlString = "\(store.certificateCallbackScheme)://certificate?callback_template=\(callback)"
        guard let url = URL(string: urlString) else { return false }
        UIApplication.shared.open(url)
        return true
    }
}

/// The Settings row: shown only when AltStore or SideStore is installed.
struct NCStoreCertificateButton: View {
    @Environment(ZeusConnection.self) private var connection

    @State private var stores: [NCExternalCertStore] = []
    @State private var selection: NCExternalCertStore?
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var title: String {
        let names = stores.map(\.displayName).joined(separator: " / ")
        return String(format: "lc.settings.importCertificateFromStore %@".loc, names)
    }

    var body: some View {
        if !stores.isEmpty {
            Button {
                tapped()
            } label: {
                HStack {
                    Text(title)
                    if isWorking {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isWorking)
            .confirmationDialog(
                "AltStore / SideStore",
                isPresented: Binding(
                    get: { selection != nil && stores.count > 1 },
                    set: { if !$0 { selection = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(stores) { store in
                    Button(store.displayName) { run(store) }
                }
                Button("lc.common.cancel".loc, role: .cancel) { selection = nil }
            }
            .alert(
                "lc.common.error".loc,
                isPresented: Binding<Bool>.isPresented(for: $errorMessage),
                presenting: errorMessage
            ) { _ in
                Button("lc.common.ok".loc) {}
            } message: { message in
                Text(message)
            }
            .onAppear(perform: detect)
        }
    }

    private func detect() {
        stores = NCExternalCertStore.allCases.filter(\.isInstalled)
    }

    private func tapped() {
        detect()
        if stores.count == 1 {
            run(stores[0])
        } else {
            selection = stores.first
        }
    }

    private func run(_ store: NCExternalCertStore) {
        selection = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if let keychain = NCStoreCertificateImport.readKeychainCertificate() {
                    try await NCStoreCertificateImport.accept(keychain.data, password: keychain.password)
                    connection.reload()
                    return
                }
                // No directly readable item: leave to the store URL export.
                if !NCStoreCertificateImport.openStoreExport(store) {
                    errorMessage = "nc.settings.storeOpenFailed".loc
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
