import PlayarrAPI
@testable import PlayarrUI

extension FakeAPI {
  /// A fake server that answers with the demo library (`Demo.routes`, and the library's search by what's typed, as
  /// `DemoAPI` does); tests change the answers they need.
  static func demoLibrary() -> FakeAPI {
    let api = FakeAPI()
    for route in Demo.routes { api.on(route.method, route.path, route.answer) }
    api.on(.get, "/api/search") { query in Demo.search(query.first { $0.name == "q" }?.value ?? "") }
    return api
  }
}
