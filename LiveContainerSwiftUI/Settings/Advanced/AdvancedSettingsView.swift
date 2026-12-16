//
//  AdvancedSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > Advanced: LiveContainer's power-user settings, with the pages
/// it already had. Tweaks and Multitask; the JIT enabler and the 32-bit
/// emulator; Don't Sign New Apps; whether guest apps switch apps and open
/// links without asking; the frame on icons made by Add to Home Screen; and
/// the JIT-less diagnosis. zContainer's version sits at the bottom, and five
/// taps on it add the Developer page.
struct AdvancedSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel

    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .fallback
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) private var selected32BitEmulator = ""
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) private var dontSignApp = false
    // In the app group, where apps in multitasking windows read them too.
    @AppStorage("LCSwitchAppWithoutAsking", store: LCUtils.appGroupUserDefault) private var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking", store: LCUtils.appGroupUserDefault) private var silentOpenWebPage = false
    @AppStorage("LCFrameShortcutIcons") private var frameShortcutIcons = false

    var body: some View {
        List {
            // A second zContainer uses the first one's tweaks.
            if sharedModel.multiLCStatus != 2 {
                Section {
                    NavigationLink {
                        LCTweakFolderView(baseUrl: LCPath.tweakPath, isRoot: true)
                            .settingsPageMargins()
                    } label: {
                        Text("lc.tabView.tweaks".loc)
                    }
                }
            }

            Section {
                NavigationLink {
                    LCMultitaskSettingView()
                        .settingsPageMargins()
                } label: {
                    Text("lc.appBanner.multitask".loc)
                }
            } footer: {
                Text("lc.settings.multitaskDesc".loc)
            }

            Section {
                NavigationLink {
                    LCKeepAliveSettingsView()
                        .settingsPageMargins()
                } label: {
                    Text("lc.keepAlive.entry".loc)
                }
            } footer: {
                Text("lc.keepAlive.desc".loc)
            }

            if sharedModel.multiLCStatus != 2 {
                Section {
                    NavigationLink {
                        LCMultiLCManagementView()
                            .settingsPageMargins()
                    } label: {
                        Text("lc.settings.multiLC".loc)
                    }
                } footer: {
                    Text("lc.settings.multiLCDesc".loc)
                }
            }

            Section {
                NavigationLink {
                    JITSettingsView()
                        .settingsPageMargins()
                } label: {
                    LabeledContent("zc.settings.advanced.jit".loc, value: JITEnablerType.current.displayName)
                }

                Picker("zc.settings.advanced.emulator".loc, selection: $selected32BitEmulator) {
                    Text("lc.common.none".loc)
                        .tag("")
                    ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                        Text(app.displayName)
                            .tag(app.appInfo.relativeBundlePath ?? "")
                    }
                }
                .pickerStyle(.navigationLink)
            } footer: {
                Text("zc.settings.advanced.emulatorFooter".loc)
            }

            Section {
                Toggle("lc.settings.dontSign".loc, isOn: $dontSignApp)
            } footer: {
                Text("lc.settings.dontSignDesc".loc)
            }

            Section {
                Toggle("lc.settings.silentSwitchApp".loc, isOn: $silentSwitchApp)
            } footer: {
                Text("lc.settings.silentSwitchAppDesc".loc)
            }

            Section {
                Toggle("lc.settings.silentOpenWebPage".loc, isOn: $silentOpenWebPage)
            } footer: {
                Text("lc.settings.silentOpenWebPageDesc".loc)
            }

            Section {
                Toggle("lc.settings.FrameIcon".loc, isOn: $frameShortcutIcons)
            } footer: {
                Text("zc.settings.advanced.frameIconsFooter".deviceLoc)
            }

            Section {
                NavigationLink {
                    LCJITLessDiagnoseView()
                        .settingsPageMargins()
                } label: {
                    Text("lc.settings.jitlessDiagnose".loc)
                }

                if sharedModel.developerMode {
                    NavigationLink {
                        DeveloperSettingsView()
                            .settingsPageMargins()
                    } label: {
                        Text("zc.settings.developer".loc)
                    }
                }
            } footer: {
                SettingsVersionFooter()
            }
        }
        .navigationTitle("zc.settings.advanced".loc)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reconcileSelectedEmulator(sharedModel.arm32EmuApps) }
        .onReceive(sharedModel.$arm32EmuApps) { reconcileSelectedEmulator($0) }
    }

    /// Picks a sensible default translation layer instead of showing "None"
    /// when the user has never chosen one and an emulator is installed. A
    /// manual "None" choice is stored as an empty string and is not overridden;
    /// a selected emulator that was since deleted falls back to the first one.
    private func reconcileSelectedEmulator(_ emulators: [LCAppModel]) {
        let paths = emulators.compactMap { $0.appInfo.relativeBundlePath }
        let defaults = LCUtils.appGroupUserDefault

        if selected32BitEmulator.isEmpty {
            guard defaults.object(forKey: "LCSelected32BitEmulator") == nil else { return }
            if let first = paths.first {
                selected32BitEmulator = first
            }
        } else if !paths.contains(selected32BitEmulator) {
            selected32BitEmulator = paths.first ?? ""
        }
    }
}
