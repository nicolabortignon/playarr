import PlayarrAPI
import SwiftUI

/// Settings → Requests.
public struct RequestsPanel: View {
  @State private var model: RequestSettingsModel

  private let isAdmin: Bool

  /// `isAdmin`: a member reads only that an admin changes these (the server doesn't show them the settings).
  public init(api: any APISending, isAdmin: Bool = true, requestsChanged: @escaping @MainActor () -> Void = {}) {
    _model = State(initialValue: RequestSettingsModel(api: api, requestsChanged: requestsChanged))
    self.isAdmin = isAdmin
  }

  public var body: some View {
    Form {
      if !isAdmin {
        AdminOnlyNotice()
      } else if let info = model.info {
        Section {
          Text("Choose Save only in Settings → Accounts to let someone keep a wishlist without automatic searches. This works even without a library manager.")
        }
        if !info.manager {
          Text("Automatic searches need a library manager. You can add one in Sources.")
        } else {
          if let notice = model.notice { InlineMessage(text: notice) }
          Section("Library manager") {
            Toggle(isOn: Binding(get: { info.enabled }, set: { on in Task { await model.setEnabled(on) } })) {
              Text("Allow automatic searches")
              Text("Send new wishlist additions to the library manager, after admin approval where required.")
            }
            Toggle(isOn: Binding(get: { info.searchOnAdd }, set: { on in Task { await model.setSearchOnAdd(on) } })) {
              Text("Search immediately")
              Text("When off, the library manager searches for new albums on its own schedule.")
            }
          }
          destination(info)
        }
      } else if let error = model.loadError {
        InlineMessage(text: error)
      } else {
        ProgressView()
      }
    }
    .navigationTitle("Wishlist")
    .task { if isAdmin { await model.load() } }
  }

  private func destination(_ info: RequestSettingsInfo) -> some View {
    Section {
      if let problem = model.optionsProblem {
        InlineMessage(text: problem)
        Button(model.retrying ? "Trying again…" : "Try again", systemImage: "arrow.clockwise") { Task { await model.retry() } }.disabled(model.retrying)
      } else {
        Picker("Root folder", selection: Binding(get: { info.rootFolderPath }, set: { value in Task { await model.setRootFolder(value) } })) {
          ForEach(model.rootFolders, id: \.self) { Text($0.label).tag($0.value) }
        }
        Picker("Quality profile", selection: Binding(get: { info.qualityProfileId }, set: { value in Task { await model.setQualityProfile(value) } })) {
          ForEach(model.qualityProfiles, id: \.self) { Text($0.label).tag($0.value) }
        }
        Picker("Metadata profile", selection: Binding(get: { info.metadataProfileId }, set: { value in Task { await model.setMetadataProfile(value) } })) {
          ForEach(model.metadataProfiles, id: \.self) { Text($0.label).tag($0.value) }
        }
      }
    } header: {
      Text("Where new artists go")
    } footer: {
      Text(
        "The library manager uses these settings for new artists. Existing artists keep their settings. \(RequestSettingsModel.defaultHelp)")
    }
  }
}
