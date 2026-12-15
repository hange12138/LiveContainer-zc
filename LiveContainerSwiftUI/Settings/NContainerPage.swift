//
//  NContainerPage.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The page behind the NContainer card at the top of Settings: the mark, the
/// certificate NContainer signs its apps with (what Apple says about it, its
/// team and when it expires), the ways to put a certificate in or take it
/// out, and the JIT-less diagnostics. The old Zeus page's Check Setup step,
/// Discord row and "what Zeus does" copy are gone — this page is about
/// NContainer's own signing state.
struct NContainerPage: View {
    @Environment(ZeusConnection.self) private var connection

    var body: some View {
        List {
            Section {
                NContainerPageHeader()
            }
            .listRowBackground(Color.clear)

            // The Zeus "re-sign in Zeus / open Zeus" pitch is intentionally
            // absent: this page manages NContainer's own certificate. Current
            // certificate status and errors still show in the section below.
            if connection.hasCertificate {
                ZeusCertificateSection()
            }

            if connection.isSecondary {
                Section {
                    Text("lc.settings.multiLCIsSecond".loc)
                        .foregroundStyle(.secondary)
                }
            } else {
                ZeusCertificateActions()
            }

            // JIT-less signing/diagnostics are a primary-container concern;
            // a secondary copy only reports that it is one.
            if !connection.isSecondary {
                Section {
                    NavigationLink {
                        LCJITLessDiagnoseView()
                    } label: {
                        Label("lc.settings.jitlessDiagnose".loc, systemImage: "stethoscope")
                    }
                } header: {
                    Text("nc.settings.diagnostics".loc)
                }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("nc.settings.title".loc)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: connection.certificateVersion)
        .onAppear(perform: connection.reload)
        .task(id: connection.certificateVersion) {
            await connection.checkCertificateIfNeeded()
        }
    }
}

/// The top of the NContainer page, like the Apple Account page's but smaller:
/// the same N mark as the card on the list, then the name and a line on what
/// the page holds.
private struct NContainerPageHeader: View {
    var body: some View {
        VStack(spacing: SettingsDesign.headerSpacing) {
            NContainerMark(size: SettingsDesign.headerMarkSize)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            VStack(spacing: SettingsDesign.subtitleSpacing) {
                Text("nc.settings.title".loc)
                    .font(.title2)
                    .bold()

                Text("nc.settings.detail".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
