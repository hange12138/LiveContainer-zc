//
//  NCSourceManageView.swift
//  LiveContainerSwiftUI
//
//  Add and manage sources in one page, as the old LC #46 had: each source
//  row carries an on/off switch and swipe-to-delete, and the add field sits
//  at the bottom. Presented from the Sources toolbar.
//

import SwiftUI

struct NCSourceManageView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var store = NCSourceStore.shared
    @State private var address = ""
    @State private var error: String?
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.entries.isEmpty {
                        Text("lc.sources.empty".loc)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.entries) { entry in
                            row(entry)
                        }
                        // Native swipe-to-delete, the same red Delete action and
                        // row removal animation the Tweaks module list uses.
                        .onDelete(perform: removeSources)
                    }
                } header: {
                    Text("nc.sources.manage.current".loc + " (\(store.entries.count))")
                }

                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("https://example.com/source.json", text: $address)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            Task { await add() }
                        } label: {
                            if isAdding {
                                ProgressView().frame(maxWidth: .infinity)
                            } else {
                                Text("lc.sources.addSource".loc)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmed.isEmpty || isAdding)

                        if let error {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("nc.sources.manage.add".loc)
                }
            }
            .navigationTitle("nc.sources.manage.title".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("lc.common.done".loc) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    /// Remove the chosen sources; the List animates the rows out natively.
    private func removeSources(at offsets: IndexSet) {
        withAnimation(.default) {
            for index in offsets {
                store.remove(store.entries[index])
            }
        }
    }

    private func row(_ entry: NCSourceStore.Entry) -> some View {
        HStack(spacing: 12) {
            NCSourceAppIcon(url: entry.source?.iconURL, tint: entry.source?.tintColor, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(entry.address)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let count = entry.source?.apps.count {
                    Text("nc.sources.manage.appCount".localizeWithFormat(count))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if entry.error != nil {
                    Text("nc.sources.manage.loadFailed".loc)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(
                get: { entry.isEnabled },
                set: { store.setEnabled($0, for: entry.address) }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 3)
        .opacity(entry.isEnabled ? 1 : 0.55)
    }

    private var trimmed: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func add() async {
        guard !trimmed.isEmpty, !isAdding else { return }
        isAdding = true
        error = nil
        do {
            try await store.add(address: trimmed)
            address = ""
        } catch {
            self.error = error.localizedDescription
        }
        isAdding = false
    }
}
