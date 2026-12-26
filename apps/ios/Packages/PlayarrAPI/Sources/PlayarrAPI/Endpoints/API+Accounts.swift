extension API {
    /// Settings → Accounts (admin; an account may rename itself and see its own sessions).
    public enum Accounts {
        /// Everyone, with how many songs each has played and playlists each has made.
        public static func list() -> Endpoint<[ListedAccount]> { Endpoint(.get, "/api/accounts") }

        /// A new account and its one-time setup code. `sources` nil: every source.
        /// `requestAccess`: whether its requests wait for an admin (servers that predate it go by `canRequest`). `locked`: the
        /// device settings it may not change.
        public static func create(
            username: String, name: String, role: AccountRole, canRequest: Bool, requestAccess: RequestAccess? = nil, sources: [Int]?,
            locked: [DeviceSetting] = []
        ) -> Endpoint<CreatedAccount> {
            Endpoint(
                .post, "/api/accounts",
                body: CreateBody(username: username, name: name, role: role, canRequest: canRequest, requestAccess: requestAccess, sources: sources, locked: locked))
        }

        public static func update(id: Int, _ patch: AccountPatch) -> Endpoint<Account> { Endpoint(.patch, "/api/accounts/\(id)", body: patch) }

        /// The accounts left (the last admin can't be deleted).
        public static func delete(id: Int) -> Endpoint<[ListedAccount]> { Endpoint(.delete, "/api/accounts/\(id)") }

        /// Only the signed-in account, confirmed with its current password.
        public static func deleteMine(password: String) -> Endpoint<NoContent> {
            Endpoint(.post, "/api/accounts/me/delete", body: ["password": password])
        }

        /// A new setup code; every session of the account is signed out.
        public static func reset(id: Int) -> Endpoint<SetupCode> { Endpoint(.post, "/api/accounts/\(id)/reset") }

        public static func sessions(accountId: Int) -> Endpoint<[SessionInfo]> { Endpoint(.get, "/api/accounts/\(accountId)/sessions") }

        /// The sessions left.
        public static func endSession(accountId: Int, sessionId: Int) -> Endpoint<[SessionInfo]> {
            Endpoint(.delete, "/api/accounts/\(accountId)/sessions/\(sessionId)")
        }

        private struct CreateBody: Encodable, Sendable {
            let username, name: String
            let role: AccountRole
            let canRequest: Bool
            let requestAccess: RequestAccess?
            let sources: [Int]?
            let locked: [DeviceSetting]

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(username, forKey: .username)
                try container.encode(name, forKey: .name)
                try container.encode(role, forKey: .role)
                try container.encode(canRequest, forKey: .canRequest)
                try container.encodeIfPresent(requestAccess, forKey: .requestAccess)
                try container.encode(sources, forKey: .sources) // null: every source
                try container.encode(locked, forKey: .locked)
            }

            private enum CodingKeys: String, CodingKey { case username, name, role, canRequest, requestAccess, sources, locked }
        }
    }
}

/// PATCH /api/accounts/:id: only the fields set are changed. `sources: .some(nil)` gives every source.
public struct AccountPatch: Encodable, Sendable, Equatable {
    public var username: String?
    public var name: String?
    public var role: AccountRole?
    public var canRequest: Bool?
    public var requestAccess: RequestAccess?
    public var sources: [Int]??
    public var locked: [DeviceSetting]?

    public init(
        username: String? = nil, name: String? = nil, role: AccountRole? = nil, canRequest: Bool? = nil, requestAccess: RequestAccess? = nil,
        sources: [Int]?? = nil, locked: [DeviceSetting]? = nil
    ) {
        self.username = username
        self.name = name
        self.role = role
        self.canRequest = canRequest
        self.requestAccess = requestAccess
        self.sources = sources
        self.locked = locked
    }
}

extension ListedAccount {
    /// The account without its counts.
    public var account: Account {
        Account(
            id: id, username: username, name: name, role: role, canRequest: canRequest, requestAccess: requestAccess, sources: sources,
            hasPassword: hasPassword, locked: locked)
    }
}
