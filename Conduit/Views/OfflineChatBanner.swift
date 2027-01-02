//
//  OfflineChatBanner.swift
//  Conduit
//
//  The banner over a saved copy (#99) while Hermes can't be reached. The
//  copy's rows draw in the chat's own scroll view (ChatView), as the chat's.
//

import SwiftUI

/// Up only while Hermes can't be reached: Retry and Sign In are what it
/// offers.
struct OfflineChatBanner: View {
    let savedAt: Date?
    /// A saved conversation is on screen. Without one (a chat picked in the
    /// saved list that has no copy) the banner says Hermes can't be reached.
    let showsCopy: Bool
    @EnvironmentObject var appState: AppState

    private var title: String {
        // QUIET: says what is wrong first; the line under it says it is a saved copy
        showsCopy && !QuietPreference.isOn
            ? AppLocalization.string("Showing a saved copy", table: .chat)
            : AppLocalization.string("Can't reach Hermes")
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                bannerHeader
                Spacer(minLength: 8)
                bannerActions(singleLine: true)
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                bannerHeader
                bannerActions(singleLine: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .conduitGlassControl(cornerRadius: 16, tint: .conduitAccent.opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("offline-chat-banner")
    }

    private var bannerHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "icloud.slash")
                .scaledFont(.subheadline.weight(.semibold))
                .conduitFixedGlyph()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                // QUIET: a launch meant to show the main chat
                if appState.quietMissesMainChat {
                    Text("Your main chat isn't saved here.")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let savedAt {
                    Text(AppLocalization.string("Saved \(savedAt.formatted(.relative(presentation: .named).locale(AppLocalization.formattingLocale)))", table: .chat))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func bannerActions(singleLine: Bool) -> some View {
        AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .center, spacing: 12) {
            Button {
                // QUIET: the try runs behind the banner, which stays until it has connected
                if QuietPreference.isOn { appState.quietRetryByHand() } else { appState.retryFromOfflineChat() }
            } label: {
                Text(AppLocalization.string("Retry"))
                    .scaledFont(.footnote.weight(.semibold))
                    .lineLimit(singleLine ? 1 : nil)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                    .modifier(QuietRetryWaits()) // QUIET
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.conduitAccent)
            // QUIET: a Hermes with a sign-in kept here that is only out of reach needs reaching, not signing in to again
            if appState.connection == nil,
               !(QuietPreference.isOn && appState.quietHasSavedSignIn && appState.quietIsOnlyOutOfReach) {
                Button {
                    appState.signInFromOfflineChat()
                } label: {
                    Text(AppLocalization.string("Sign In"))
                        .scaledFont(.footnote.weight(.semibold))
                        .lineLimit(singleLine ? 1 : nil)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.conduitAccent)
            }
        }
    }
}
