//
//  JITSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > Advanced > JIT: which tool enables JIT for the apps that need
/// it. Uses the same direct `@AppStorage` Picker binding as upstream
/// LiveContainer so a tick moves immediately; a legacy Zeus/unknown stored
/// value is migrated once on appear so the selection always has a tag.
struct JITSettingsView: View {
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var enabler: JITEnablerType = .fallback
    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) private var serverAddress = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) private var deviceUDID = ""

    var body: some View {
        List {
            Section {
                Picker("lc.settings.jitEnabler".loc, selection: $enabler) {
                    ForEach(JITEnablerType.selectable) { type in
                        Text(type.displayName)
                            .tag(type)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("lc.settings.jitEnabler".loc)
                .settingsSectionHeader()
            } footer: {
                Text("lc.settings.JitDesc".loc)
            }

            if enabler.needsServerAddress {
                Section {
                    LabeledContent("lc.settings.JitAddress".loc) {
                        TextField("lc.settings.JitAddress".loc, text: $serverAddress, prompt: Text(verbatim: enabler.addressPlaceholder))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    if enabler == .SideJITServer {
                        LabeledContent("lc.settings.JitUDID".loc) {
                            TextField("lc.settings.JitUDID".loc, text: $deviceUDID)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                }
            }
        }
        .navigationTitle("zc.settings.advanced.jit".loc)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Zeus (raw 7) is kept only for decoding and isn't offered; move a
            // saved Zeus choice to the upstream default so the Picker has a
            // matching tag and ticks immediately.
            if !JITEnablerType.selectable.contains(enabler) {
                enabler = .fallback
            }
        }
    }
}
