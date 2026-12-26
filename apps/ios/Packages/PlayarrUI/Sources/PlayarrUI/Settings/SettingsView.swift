import PlayarrAPI
import SwiftUI

/// Settings (apps/web/src/pages/Settings.tsx): who's signed in, then the panels in groups (`SettingsGroup`): This
/// device · Server for an admin, This device · Your account · Server for a member, who can read the server's but not
/// change them. Your listening isn't a setting: it's in Library and the account menu.
struct SettingsView: View {
  let session: AccountSession
  @Environment(AppModel.self) private var app
  @Environment(Theme.self) private var theme
  @State private var copying = false

  var body: some View {
    List {
      Section {
        if app.isTrial {
          // The demo tried from the welcome screen has no accounts to switch to (a server added there would go with
          // it): what it is, and the way back.
          LabeledContent("Signed in as \(session.account.name)", value: session.serverName)
          Button("Leave the demo") { app.leavesTrial?() }
        } else {
          // A row that opens Accounts, drawn as one: the words in the text color, not the accent, which is for actions
          // (docs/design.md, Words), and a chevron for where it leads.
          Button { app.showingAccounts = true } label: {
            HStack {
              LabeledContent("Signed in as \(session.account.name)", value: session.serverName)
              Image(systemName: "chevron.right").font(.sans(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
            .foregroundStyle(.paper)
          }
          .accessibilityHint("Switch accounts or add one")
        }
      } footer: {
        if app.isTrial { Text("A made-up library, kept on this device, whose songs play silence.") }
      }
      ForEach(SettingsGroup.groups(for: role), id: \.title) { group in
        Section {
          ForEach(group.panels, id: \.self) { panel in
            NavigationLink(panel.title, value: Route.settingsPanel(panel))
              .accessibilityIdentifier("settings.\(panel.rawValue)")
          }
        } header: {
          Text(group.title)
        } footer: {
          if let note = group.note { Text(note) }
        }
      }
      #if DEBUG
        if session.client != nil {
          Section("Debug") { NavigationLink(SettingsPanel.playerLab.title, value: Route.settingsPanel(.playerLab)) }
        }
      #endif
      Section {
        Button("Copy diagnostics", systemImage: "doc.on.doc", action: copyDiagnostics)
          .disabled(copying)
      } footer: {
        Text("For someone helping with a problem: the app’s and the server’s versions, the network, the player and the app’s recent log, without addresses, passwords or song titles.")
      }
      HelpAndPrivacySection()
      Section {
      } footer: {
        Text("Playarr \(app.appVersion.description)").frame(maxWidth: .infinity)
      }
    }
    .navigationTitle("Settings")
    // Its rows are lighter than the page: the accent lifted to read on them.
    .tint(theme.listAccent.color)
  }

  /// The store's copy, which follows a role changed in Settings → Accounts.
  private var role: AccountRole { app.store.activeAccount?.account.role ?? session.account.role }

  /// Copy diagnostics: gathered (the server asked, the log read), then on the pasteboard, with a toast.
  private func copyDiagnostics() {
    copying = true
    Task {
      let report = await Diagnostics.gather(app: app, session: session)
      Pasteboard.copy(report.text)
      session.toasts.push("Diagnostics copied")
      copying = false
    }
  }
}

/// One panel of Settings.
struct SettingsPanelView: View {
  let panel: SettingsPanel
  let session: AccountSession
  /// Opened as one of the owner's first steps (Sources or Accounts).
  var firstStep: FirstStep?
  @Environment(AppModel.self) private var app
  @Environment(Theme.self) private var theme

  var body: some View {
    // A system list, its sheets too: the accent lifted to read on their rows ("Sign out on this device", "Add source").
    content.tint(theme.listAccent.color)
  }

  @ViewBuilder
  private var content: some View {
    switch panel {
    case .playback:
      PlaybackPanel(
        settings: app.playback, downloads: session.player.downloads, openDownloads: { session.router.open(.downloads) },
        locked: isLocked(.playback))
    case .appearance: AppearancePanel(appearance: app.appearance, locked: isLocked(.appearance))
    #if DEBUG
      case .playerLab:
        if let client = session.client { PlayerLabView(player: session.player, client: client) }
    #endif
    case .sources: SourcesPanel(api: session.api, libraryChanged: libraryChanged, firstStep: firstStep)
    case .accounts:
      AccountsPanel(
        api: session.api,
        // Signing out of the demo tried from the welcome screen leaves it: there's no server to sign in to again.
        signOutHere: { [app, key = session.key] in if let leave = app.leavesTrial { leave() } else { await app.store.signOut(key) } },
        accountDeleted: session.client == nil ? nil : { [app, key = session.key] in await app.accountDeleted(key) },
        accountChanged: { [store = app.store, key = session.key] account in store.update(account, on: key.serverId) },
        // The setup links made on this device, kept for the server (the demo keeps them only while it runs).
        invites: session.client == nil ? InviteStore() : InviteStore(file: InviteStore.file(serverId: session.key.serverId)),
        toast: { [toasts = session.toasts] in toasts.push($0) }, firstStep: firstStep)
    case .mixes: MixesPanel(api: session.api, isAdmin: isAdmin, mixesChanged: { Task { await session.mixes.load() } })
    case .analysis: AnalysisPanel(api: session.api, isAdmin: isAdmin)
    case .requests: RequestsPanel(api: session.api, isAdmin: isAdmin, requestsChanged: { session.discover.invalidate([.requests, .health]) })
    case .updates: UpdatesPanel(api: session.api, isAdmin: isAdmin)
    case .away: AwayFromHomePanel(api: session.api, isAdmin: isAdmin)
    }
  }

  /// An admin has stopped this account from changing this setting on its devices (the store's copy follows changes).
  private func isLocked(_ setting: DeviceSetting) -> Bool {
    (app.store.activeAccount?.account ?? session.account).locked?.contains(setting) == true
  }

  private var isAdmin: Bool { (app.store.activeAccount?.account.role ?? session.account.role) == .admin }

  /// A source synced or was removed, or files moved: everything showing the library is asked again.
  private func libraryChanged() {
    session.discover.invalidate(CacheFamily.allCases)
    Task { await session.mixes.load() }
  }
}
