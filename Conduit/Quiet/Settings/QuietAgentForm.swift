import PhotosUI
import SwiftUI

/// The agent's name and picture, saved where Hermes keeps them.
struct QuietAgentForm: View {
    @EnvironmentObject private var appState: AppState
    @State private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var isSaving = false
    @State private var failure: String?

    private var profile: String { appState.quietMainBot?.name ?? appState.activeProfile }
    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 14) {
                    QuietAgentFace(identity: appState.quietAgentIdentity, diameter: 96).clipShape(Circle())
                    PhotosPicker("Change picture", selection: $picked, matching: .images)
                        .buttonStyle(.borderless)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                TextField("Name", text: $name)
                    .submitLabel(.done)
                    .onSubmit(save)
            } footer: {
                if let failure { Text(verbatim: failure).foregroundStyle(QuietTheme.negative) }
            }
        }
        .disabled(isSaving)
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .tint(QuietTheme.accent)
        .navigationTitle("Your agent")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(isSaving || typed.isEmpty || typed == appState.quietAgentName)
            }
        }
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
