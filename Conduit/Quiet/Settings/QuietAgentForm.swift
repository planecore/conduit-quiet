import PhotosUI
import SwiftUI

/// The agent's name and picture, saved where Hermes keeps them, and in
/// Settings everything else about it.
struct QuietAgentForm: View {
    var showsSettings = false

    @EnvironmentObject private var appState: AppState
    @State private var models = QuietModelSwitch()
    @State private var showsModels = false
    @State private var pushed: QuietAgentSetting?
    @State private var presented: QuietAgentSetting?
    @State private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var isSaving = false
    @State private var failure: String?

    private var profile: String { appState.quietMainBot?.name ?? appState.activeProfile }
    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        // Read here: a picker's label isn't on the main actor.
        let identity = appState.quietAgentIdentity
        Form {
            Section {
                PhotosPicker(selection: $picked, matching: .images) {
                    QuietAgentFace(identity: identity, diameter: 96).quietPencil()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change picture")
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                LabeledContent {
                    TextField("Name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .submitLabel(.done)
                        .onSubmit(save)
                } label: {
                    QuietSettingLabel(title: "Name", symbol: "person")
                }
            } footer: {
                if let failure { Text(verbatim: failure).foregroundStyle(QuietTheme.negative) }
            }
            if showsSettings {
                QuietModelSections(models: models) { showsModels = true }
                QuietAgentSettings { setting in
                    if setting.isSheet { presented = setting } else { pushed = setting }
                }
            }
        }
        .disabled(isSaving)
        .listSectionSpacing(.compact)
        .quietFormBackground()
        .tint(QuietTheme.accent)
        .navigationTitle(showsSettings ? Text(verbatim: appState.quietAgentName) : Text("Your bot"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(isSaving || typed.isEmpty || typed == appState.quietAgentName)
            }
        }
        .navigationDestination(isPresented: $showsModels) { QuietModelList(models: models) }
        .navigationDestination(item: $pushed) { QuietAgentSettingPage(setting: $0) }
        .sheet(item: $presented) { QuietAgentSettingPage(setting: $0) }
        .modifier(QuietModelConfirmation(models: models))
        .task { if showsSettings { await models.follow(appState) } }
        .onAppear { name = appState.quietAgentName }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            run {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: Self.fitted(data)) else {
                    return String(localized: "That picture couldn't be used.")
                }
                return await appState.setProfilePhoto(image, for: profile)
            }
        }
    }

    /// Small enough to keep, in its own shape.
    private static func fitted(_ data: Data) -> CGSize {
        let size = UIImage(data: data)?.size ?? CGSize(width: 1, height: 1)
        let scale = min(1, 1024 / max(size.width, size.height, 1))
        return CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
    }

    private func save() {
        guard !typed.isEmpty, typed != appState.quietAgentName else { return }
        let next = typed
        run { await appState.renameProfile(profile, to: next) }
    }

    private func run(_ work: @escaping @MainActor () async -> String?) {
        isSaving = true
        failure = nil
        Task {
            failure = await work()
            if failure == nil { Haptics.success() } else { Haptics.error() }
            isSaving = false
        }
    }
}
