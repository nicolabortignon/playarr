import SwiftUI

/// A saved server can be unreachable before the sign-in form or Settings can open.
struct HelpAndPrivacyButton: View {
  @State private var showingHelp = false

  var body: some View {
    Button("Help and privacy", systemImage: "questionmark.circle") { showingHelp = true }
      .sheet(isPresented: $showingHelp) {
        NavigationStack {
          List { HelpAndPrivacySection() }
            .navigationTitle("Playarr")
            .toolbar {
              ToolbarItem(placement: .cancellationAction) { Button(role: .close) { showingHelp = false } }
            }
        }
      }
  }
}
