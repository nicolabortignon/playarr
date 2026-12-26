import SwiftUI

/// The password stays in this screen and goes only to the server after the final confirmation.
struct DeleteMyAccountView: View {
  let model: AccountsModel
  @State private var password = ""
  @State private var confirming = false

  var body: some View {
    Form {
      if let me = model.me {
        Section {
          Text("Deleting @\(me.username) permanently removes your listening history, mixes, Favorites, wishlist and playlists, including playlists you share.")
          Text("You’ll be signed out everywhere. Downloads on this device will be removed. Other devices may keep offline copies.")
          Text("Your listening services will be disconnected. Data already sent to them stays with those services.")
        }
        if model.needsAnotherAdmin {
          Section("Keep an admin on this server") {
            Text("Go back to Accounts and add someone you trust as an admin, or select an existing account and tap Edit to make them an admin. They must set their password first.")
            Button("Check again") { Task { await model.load() } }
          }
        } else {
          Section {
            SecureField("Current password", text: $password)
              .playarrPasswordField(new: false)
              .accessibilityIdentifier("account.deletePassword")
              .disabled(model.busy)
            if let error = model.error { InlineMessage(text: error) }
            Button(model.busy ? "Deleting…" : "Delete my account", systemImage: "trash", role: .destructive) {
              confirming = true
            }
            .accessibilityIdentifier("account.deleteConfirm")
            .disabled(password.isEmpty || model.busy)
            .confirmLoss(
              LossQuestion(
                title: "Delete @\(me.username) permanently?",
                message: "This cannot be undone. Other accounts and the server’s music will stay.",
                verb: "Delete"),
              isPresented: $confirming
            ) {
              let current = password
              password = ""
              Task { _ = await model.deleteMyAccount(password: current) }
            }
          }
        }
      }
    }
    .navigationTitle("Delete my account")
    .onAppear { model.error = nil }
    .onDisappear { password = "" }
  }
}
