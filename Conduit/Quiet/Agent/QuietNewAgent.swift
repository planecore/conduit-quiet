import PhotosUI
import SwiftUI

/// A new agent: its face, its name, what it is for and what it starts with.
/// Hermes makes it by upstream's own call.
struct QuietNewAgent: View {
    /// Its name to Hermes, and whether it can say hello.
    let made: (String, Bool) -> Void

    private struct Made { let name: String, warning: String, greets: Bool }

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var draft = BotEditorDraft()
    @State private var models = QuietModelSwitch(isDraft: true)
    @State private var firstFace = 0
    @State private var showsModels = false
    @State private var picked: PhotosPickerItem?
    @State private var picture: UIImage?
    @State private var isMaking = false
    @State private var failure: String?
    /// Made, though something about it wasn't kept.
    @State private var warned: Made?

    var body: some View {
        NavigationStack {
            Form {
                look
                Section {
                    LabeledContent {
                        TextField("Scout", text: $draft.name)
                            .accessibilityLabel("Name")
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                    } label: {
                        QuietSettingLabel(title: "Name", symbol: "person")
                    }
                } footer: {
                    if let problem = failure ?? taken {
                        Text(verbatim: problem).foregroundStyle(QuietTheme.negative)
                    }
                }
                Section {
                    TextField("Plans trips and looks for good deals", text: $draft.description, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("What it's for")
                } footer: {
                    Text("This shapes how it behaves. You can say more later, under Personality.")
                }
                Section {
                    if let pick = models.draft {
                        QuietSettingRow(open: { showsModels = true }) {
                            Label {
                                QuietModelTitle(id: pick.model.id, label: pick.model.label, provider: pick.provider.title)
                            } icon: {
                                ProviderLogoView(provider: pick.provider, size: 24)
                            }
                        }
                    } else {
                        QuietSettingRow("Model", symbol: "cpu", value: usualModel) { showsModels = true }
                    }
                    if models.draft != nil, !draft.cloneFrom.isEmpty {
                        Button("Use the same model") { models.draft = nil }.foregroundStyle(QuietTheme.accent)
                    }
                    Picker(selection: $draft.cloneFrom) {
                        ForEach(sources, id: \.name) { Text(verbatim: $0.displayLabel).tag($0.name) }
                        Text("Nothing").tag("")
                    } label: {
                        QuietSettingLabel(title: "Copy settings from", symbol: "square.on.square")
                    }
                    .tint(QuietTheme.textSecondary)
                } header: {
                    Text("Starts with")
                } footer: {
                    Text(draft.cloneFrom.isEmpty ? "It starts with Hermes' own skills and no MCP servers. Pick a model for it too."
                                                 : "It gets the same skills, tools and MCP servers. Its chats are its own.")
                }
            }
            .disabled(isMaking)
            .listSectionSpacing(.compact)
            .quietFormBackground()
            .navigationTitle("New bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isMaking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isMaking {
                        ProgressView()
                    } else {
                        Button("Create", action: make).disabled(!canMake)
                    }
                }
            }
            .navigationDestination(isPresented: $showsModels) { QuietModelList(models: models) }
        }
        .tint(QuietTheme.accent)
        .interactiveDismissDisabled(isMaking)
        .alert("Your bot is ready", isPresented: Binding(get: { warned != nil }, set: { if !$0 { warned = nil } }),
               presenting: warned) { agent in
            Button("OK") { finish(agent.name, greets: agent.greets) }
        } message: { agent in
            Text(verbatim: agent.warning)
        }
        .task { await models.follow(appState) }
        .onAppear {
            guard draft.face == nil else { return }
            firstFace = appState.nextStarterFace()
            draft.face = firstFace
            draft.cloneFrom = sources.first(where: \.isDefault)?.name ?? BotCreateRequest.mainProfile
        }
        .onChange(of: models.draft?.id) { _, _ in showsModels = false }
        .onChange(of: draft.name) { _, _ in failure = nil }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { await use(item) }
        }
    }

    // MARK: Its look

    private var look: some View {
        let identity = identity(draft.face ?? firstFace, picture: picture)
        return Section {
            VStack(spacing: 16) {
                PhotosPicker(selection: $picked, matching: .images) {
                    QuietAgentFace(identity: identity, diameter: 96).quietPencil()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose a picture")
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(faces, id: \.self) { face in faceButton(face) }
                    }
                    .padding(4)
                }
                .scrollIndicators(.hidden)
            }
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    /// The one no other agent wears comes first.
    private var faces: [Int] { [firstFace] + StarterFaces.set.indices.filter { $0 != firstFace } }

    private func faceButton(_ face: Int) -> some View {
        let isOn = picture == nil && draft.face == face
        return Button {
            Haptics.selection()
            picture = nil
            draft.newAvatarPNG = nil
            draft.face = face
        } label: {
            QuietAgentFace(identity: identity(face, picture: nil), diameter: 44)
                .overlay { Circle().stroke(isOn ? QuietTheme.accent : .clear, lineWidth: 2.5).padding(-3) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Face \((faces.firstIndex(of: face) ?? 0) + 1)"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func identity(_ face: Int, picture: UIImage?) -> ConversationAgentIdentity {
        ConversationAgentIdentity(name: draft.name, photoURL: nil, botFace: .init(
            name: "new-agent", colorString: StarterFaces.face(face).hex, image: picture, starterFace: face
        ))
    }

    private func use(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
              let png = BotAvatarImage.normalizedPNG(from: image) else {
            failure = String(localized: "That picture couldn't be used.")
            return
        }
        draft.newAvatarPNG = png
        picture = UIImage(data: png)
    }

    // MARK: Making it

    private var usualModel: String {
        guard let source = sources.first(where: { $0.name == draft.cloneFrom }) else { return String(localized: "None") }
        return String(localized: "Same as \(source.displayLabel)")
    }

    private var sources: [BotProfile] { appState.shownBotRoster.filter { !$0.isHiddenByMeta } }

    private var canMake: Bool {
        let identity = appState.newBotSlug(for: draft.name)
        return identity.isValid && !identity.isTaken
    }

    private var taken: String? {
        appState.newBotSlug(for: draft.name).isTaken ? String(localized: "You already have a bot with this name.") : nil
    }

    private func make() {
        guard canMake, !isMaking else { return }
        var agent = draft
        agent.provider = models.draft?.provider.name ?? ""
        agent.model = models.draft?.model.id ?? ""
        let name = appState.newBotSlug(for: agent.name).slug
        isMaking = true
        failure = nil
        Task {
            let result = await appState.createBot(agent)
            isMaking = false
            switch result {
            case .saved(let warning, let needsModel):
                guard let warning else {
                    Haptics.success()
                    return finish(name, greets: !needsModel)
                }
                Haptics.warning()
                warned = Made(name: name, warning: warning, greets: !needsModel)
            case .failed(let message), .confirmModel(let message):
                Haptics.error()
                failure = message
            }
        }
    }

    private func finish(_ name: String, greets: Bool) {
        dismiss()
        made(name, greets)
    }
}
