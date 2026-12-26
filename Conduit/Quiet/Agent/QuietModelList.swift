import SwiftUI

/// Every model Hermes offers, found by name or by provider.
struct QuietModelList: View {
    let models: QuietModelSwitch

    @State private var query = ""
    /// The provider picked above the list; nil shows them all.
    @State private var provider: String?

    private var shown: [ProviderInfo] {
        models.providers.filter { !$0.models.isEmpty && (provider == nil || $0.name == provider) }
    }

    var body: some View {
        List {
            if models.providers.count > 1 { chips }
            if let line = models.failure ?? models.note {
                Text(verbatim: line)
                    .font(.footnote)
                    .foregroundStyle(models.failure == nil ? QuietTheme.textSecondary : QuietTheme.negative)
                    .quietRow(bottom: 8)
            }
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ForEach(shown, id: \.name) { provider in
                    Section {
                        ForEach(provider.models.map { QuietModelSwitch.Pick(provider: provider, model: $0) }) { pick in
                            row(pick, showsProvider: false)
                        }
                    } header: {
                        HStack(spacing: 8) {
                            ProviderLogoView(provider: provider, size: 16)
                            Text(verbatim: provider.title)
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(QuietTheme.textSecondary)
                        .quietListHeader()
                    }
                }
            } else {
                ForEach(QuietModelSwitch.matches(query, in: shown)) { row($0, showsProvider: true) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .overlay { emptyState }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Models")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await models.load(refresh: true) }
    }

    private func row(_ pick: QuietModelSwitch.Pick, showsProvider: Bool) -> some View {
        QuietModelRow(models: models, pick: pick, showsProvider: showsProvider)
            .quietListRow()
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(nil, title: String(localized: "All"))
                ForEach(models.providers.filter { !$0.models.isEmpty }, id: \.name) { row in
                    chip(row.name, title: row.title, count: row.models.count)
                }
            }
            .padding(.horizontal, QuietTheme.pageMargin)
        }
        .scrollIndicators(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func chip(_ name: String?, title: String, count: Int? = nil) -> some View {
        let isOn = provider == name
        return Button {
            Haptics.selection()
            provider = name
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: title)
                if let count { Text(count, format: .number).opacity(0.6) }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isOn ? .white : QuietTheme.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isOn ? QuietTheme.accent : QuietTheme.agentBubble, in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private var emptyState: some View {
        if models.providers.isEmpty {
            if !models.isLoaded {
                ProgressView()
            } else if models.loadFailed {
                ContentUnavailableView {
                    Label("Couldn't get the models", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Try again") { Task { await models.load() } }
                }
            } else {
                ContentUnavailableView("No models", systemImage: "cpu")
            }
        } else if !query.isEmpty, QuietModelSwitch.matches(query, in: shown).isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }
}
