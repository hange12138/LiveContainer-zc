//
//  JITSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > Advanced > JIT: which tool enables JIT for the apps that need
/// it, as a list to tick like the Settings app's choices, and the address and
/// UDID the tools that run as a server need.
struct JITSettingsView: View {
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var enabler: JITEnablerType = .fallback
    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) private var serverAddress = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) private var deviceUDID = ""

    /// Picker binding that never carries a tag absent from `selectable`
    /// (a legacy Zeus value or an unrecognized future raw value), which is
    /// what made a selection look like it "didn't stick".
    private var selection: Binding<JITEnablerType> {
        Binding {
            JITEnablerType.selectable.contains(enabler) ? enabler : .fallback
        } set: { newValue in
            enabler = newValue
        }
    }

    private var current: JITEnablerType { selection.wrappedValue }

    var body: some View {
        List {
            Section {
                Picker("lc.settings.jitEnabler".loc, selection: selection) {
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

            if current.needsServerAddress {
                Section {
                    LabeledContent("lc.settings.JitAddress".loc) {
                        TextField("lc.settings.JitAddress".loc, text: $serverAddress, prompt: Text(verbatim: current.addressPlaceholder))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    if current == .SideJITServer {
                        LabeledContent("lc.settings.JitUDID".loc) {
                            TextField("lc.settings.JitUDID".loc, text: $deviceUDID)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                }
            }
        }
        .navigationTitle("zc.settings.advanced.jit".loc)
        .navigationBarTitleDisplayMode(.inline)
    }
}
