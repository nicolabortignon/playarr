import SwiftUI

/// Shared by sign-in and Settings. The summaries and deletion steps are available without a connection.
struct HelpAndPrivacySection: View {
  enum Page: String {
    case privacy, support, credits, deletion

    /// Public pages are independent of the server address, account and sign-in code.
    var url: URL? {
      let path = self == .deletion ? "support#account-deletion" : rawValue
      return URL(string: "https://tracklist.me/\(path)")
    }
  }

  var body: some View {
    Section("Help and privacy") {
      link(
        .privacy, "Privacy policy",
        summary: "Your Playarr server stores your account, playlists, favorites and listening history. Downloads stay on this device.")
      link(
        .support, "Support and contact",
        summary: "For sign-in help, ask your server owner. GitHub issues are public. Keep server addresses, passwords and personal details private.")
      DisclosureGroup {
        Text("Sign in to the server that holds your account. Open Settings → Accounts and tap Delete my account under You.")
        Text("Enter your current password, tap Delete my account, then confirm with Delete. Deletion is permanent. Signing out keeps your account on the server.")
        Text("If you’re the last admin, first make someone you trust an admin and make sure they’ve set a password.")
        link(.deletion, "More help with account deletion")
      } label: {
        Text("Account deletion help").accessibilityIdentifier("help.deletionGuide")
      }
      link(
        .credits, "Music credits",
        summary: "Music in the App Store screenshots by Chris Zabriskie, Josh Woodward and Kevin MacLeod, licensed under CC BY 4.0.")
    }
  }

  @ViewBuilder private func link(_ page: Page, _ title: String, summary: String? = nil) -> some View {
    if let url = page.url {
      Link(destination: url) {
        VStack(alignment: .leading, spacing: 4) {
          Label(title, systemImage: "arrow.up.right.square")
          if let summary { Text(summary).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
      }
      .accessibilityIdentifier("help.\(page.rawValue)")
    }
  }
}
