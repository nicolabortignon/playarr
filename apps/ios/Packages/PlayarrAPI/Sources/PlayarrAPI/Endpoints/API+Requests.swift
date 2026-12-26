extension API {
    /// A private save or removal must never become a library search or delete a shared entry if permissions change.
    public enum Wishlist {
        public static func save(_ album: AlbumRef) -> Endpoint<AlbumRequest> {
            Endpoint(.post, "/api/wishlist", body: album)
        }

        public static func remove(mbid: String) -> Endpoint<NoContent> {
            Endpoint(.delete, "/api/wishlist/\(Endpoint<NoContent>.segment(mbid))")
        }
    }

    /// Both kinds of wishlist use this list. The mutations here are for managed albums.
    public enum Requests {
        public static func list() -> Endpoint<[AlbumRequest]> { Endpoint(.get, "/api/requests") }
        public static func request(_ album: AlbumRef) -> Endpoint<AlbumRequest> { Endpoint(.post, "/api/requests", body: album) }

        /// Off the account's list (an admin's: off everyone's).
        public static func remove(mbid: String) -> Endpoint<NoContent> {
            Endpoint(.delete, "/api/requests/\(Endpoint<NoContent>.segment(mbid))")
        }

        /// An admin's yes to a request waiting for approval: it goes to Manager.
        public static func approve(mbid: String) -> Endpoint<AlbumRequest> {
            Endpoint(.post, "/api/requests/\(Endpoint<AlbumRequest>.segment(mbid))/approve")
        }

        /// An admin's no: whoever asked sees it declined.
        public static func decline(mbid: String) -> Endpoint<AlbumRequest> {
            Endpoint(.post, "/api/requests/\(Endpoint<AlbumRequest>.segment(mbid))/decline")
        }

        /// The account has looked at these of its requests as they are now, so they're no longer news (the badge on Requests).
        public static func seen(mbids: [String]) -> Endpoint<NoContent> {
            Endpoint(.post, "/api/requests/seen", body: RequestsSeen(mbids: mbids))
        }
    }
}
