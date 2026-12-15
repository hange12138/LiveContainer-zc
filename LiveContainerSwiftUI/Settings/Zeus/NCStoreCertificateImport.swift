//
//  NCStoreCertificateImport.swift
//  LiveContainerSwiftUI
//
//  Imports the signing certificate from AltStore / SideStore. Mirrors
//  LiveContainer's importCertificateFromSideStore: SideStore keeps its current
//  certificate in the shared keychain service, so take it directly when present;
//  otherwise (and for AltStore) open the store's certificate export URL, which
//  calls back into the livecontainer:// certificate route.
//
//  The row is always shown: URL-scheme detection (canOpenURL) is unreliable for
//  sideloaded builds and used to hide the entry entirely. Failure is reported
//  only after an actual attempt.
//

import SwiftUI
import Security
import UIKit

enum NCExternalCertStore: String, Identifiable {
    case sideStore
    case altStore

    var id: String { rawValue }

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
}

@MainActor
enum NCStoreCertificateImport {
    /// Reads the certificate + password a SideStore-style signer stores under
    /// the shared keychain service. Returns nil when absent or unreadable.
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

    /// Stores a certificate exactly as LiveContainer's store callback does:
    /// app-group defaults, then the connection reloads and validates it.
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

/// Settings row. Always visible; asks which store to import from and reports
/// failures instead of disappearing when the store isn't detected up front.
struct NCStoreCertificateButton: View {
    @Environment(ZeusConnection.self) private var connection

    @State private var showStorePicker = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Button {
            showStorePicker = true
        } label: {
            HStack {
                Text("nc.settings.importFromStore".loc)
                if isWorking {
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            }
        }
        .disabled(isWorking)
        .confirmationDialog(
            "AltStore / SideStore",
            isPresented: $showStorePicker,
            titleVisibility: .visible
        ) {
            Button("SideStore") { run(.sideStore) }
            Button("AltStore") { run(.altStore) }
            Button("lc.common.cancel".loc, role: .cancel) {}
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
    }

    private func run(_ store: NCExternalCertStore) {
        isWorking = true
        Task {
            defer { isWorking = false }

            // SideStore (and compatible stores) keep the active certificate in
            // the shared keychain; use it without leaving the app.
            if store == .sideStore,
               let keychain = NCStoreCertificateImport.readKeychainCertificate() {
                NCStoreCertificateImport.store(keychain.data, password: keychain.password)
                connection.reload()
                return
            }

            // Otherwise hand off to the store's certificate export callback.
            if !NCStoreCertificateImport.openStoreExport(store) {
                errorMessage = "nc.settings.storeOpenFailed".loc
            }
        }
    }
}
