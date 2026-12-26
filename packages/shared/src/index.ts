// API contracts shared between the Playarr server and web client.

export interface AudioFormat {
  codec: string; // e.g. "FLAC", "MP3"
  container: string; // file extension, e.g. "flac"
  bits?: number; // bit depth, lossless only
  sampleRate?: number; // Hz
  bitrate?: number; // kbps
  channels?: number;
  lossless: boolean;
}

export interface Artist {
  id: number;
  name: string;
  sortName: string;
  genres: string[];
  overview?: string;
  albumCount: number; // albums with at least one file
  trackCount: number; // tracks with files
  imageUrl?: string; // square-ish poster
  fanartUrl?: string; // wide background
  logoUrl?: string; // transparent PNG logo
  /** MusicBrainz artist, when known: the artist page uses it to list albums not in the library. */
  mbid?: string;
}

export interface Album {
  id: number;
  title: string;
  artistId: number;
  artistName: string;
  year?: number;
  releaseDate?: string;
  albumType: string;
  secondaryTypes: string[];
  genres: string[];
  duration: number; // seconds, sum of playable tracks
  trackCount: number; // tracks with files
  totalTrackCount: number;
  coverUrl?: string;
  /**
   * The cover's dominant color, `#rrggbb`: what it reads as from afar, for the space a loading cover takes. Present
   * once the server has read the cover (the library manager's, a folder file's, or its Cover Art Archive fallback), even a gray one.
   */
  coverColor?: string;
  /**
   * The vivid accent the cover gives, `#rrggbb`, picked as the apps pick theirs (the web's `accentOf`; lifted until it's
   * legible on the dark app). Absent when the cover has no color to give (a gray or black-and-white one), or hasn't been
   * read yet (no `coverColor`).
   */
  coverAccent?: string;
  addedAt?: string; // when the album first entered the library
  format?: AudioFormat; // most common format among its tracks
  /** MusicBrainz release group, when known: what a request for the rest of the album asks the library manager for. */
  mbid?: string;
  /**
   * No source knows how many songs the album has (folder files without a track total or a MusicBrainz
   * match), and the songs here don't look like all of it (just one, or numbers with gaps): the rest can
   * be requested.
   */
  mayBeIncomplete?: true;
}

export interface Track {
  id: number;
  /** Stable song id (MusicBrainz recording, or "track:<id>"); used for favorites. */
  recordingId: string;
  fileId: number;
  albumId: number;
  artistId: number;
  title: string;
  artistName: string;
  albumTitle: string;
  trackNumber: number;
  discNumber: number;
  duration: number; // seconds
  explicit: boolean;
  format: AudioFormat;
  size: number; // bytes
  streamUrl: string;
  coverUrl?: string;
  /** The album cover's dominant color, as `Album.coverColor`. */
  coverColor?: string;
  /** The album cover's accent, as `Album.coverAccent`: the player can change color with the song before its cover loads. */
  coverAccent?: string;
}

export interface ArtistDetail extends Artist {
  albums: Album[];
}

export interface AlbumDetail extends Album {
  overview?: string;
  tracks: Track[];
  discCount: number;
  /** Songs on this album that aren't in the library (shown greyed out). */
  missingTracks: MissingTrack[];
}

/** A song on an album that no source has a file for. */
export interface MissingTrack {
  recordingId: string;
  title: string;
  trackNumber: number;
  discNumber: number;
  duration: number; // seconds
}

export interface SearchResults {
  artists: Artist[];
  albums: Album[];
  tracks: Track[];
  /** Nothing matched as typed: these are a letter or two away ("radiohed" finds Radiohead). */
  near?: boolean;
}

export interface LibraryStats {
  artists: number;
  albums: number;
  tracks: number;
  durationSeconds: number;
  sizeBytes: number;
  refreshedAt: string;
}

/**
 * GET /api/health. Everyone hears whether things are fine; the details (the library manager's version, and why the library manager or the music
 * can't be reached, which can name addresses and paths) go to admins only.
 */
export interface HealthStatus {
  /** Private wishlist additions stay on this server and never start a search. */
  wishlistOnly?: boolean;
  ok: boolean;
  /** Absent when there is no library manager. `version` and `error` only for admins. */
  manager?: { ok: boolean; version?: string; error?: string };
  /** `error` only for admins. */
  media: { source: 'none' | 'local' | 'sftp' | 'ssh' | 'smb'; ok: boolean; error?: string };
  library?: LibraryStats;
  /** This account can add to a private wishlist or send albums to the configured library manager. */
  requests: boolean;
  /**
   * The database answers (a trivial query). An update waits for this, not `ok`, before it counts the new version as
   * started (docker/update.sh). Absent from servers before it was added.
   */
  database?: { ok: boolean; error?: string };
}

/**
 * GET /api/diagnostics, for admins: what someone helping with a problem asks first. What a server can't tell (its
 * database unreadable, no DJ mixing) is left out.
 */
export interface ServerDiagnostics {
  /** Playarr's version, as ServerInfo's. */
  version: string;
  /** The database's schema: the migration it has had last (SQLite's user_version), and the latest this version knows. */
  schema?: { version: number; latest: number };
  /** Node.js's version, how long the server has been running, and its memory: all of it (rss) and the JavaScript heap. */
  node: { version: string; uptimeSeconds: number; rssBytes: number; heapUsedBytes: number; heapTotalBytes: number };
  /** The sources, in Settings' order, with when each last synced and why its last sync failed. */
  sources?: { id: number; kind: SourceKind; access?: FolderAccessKind; enabled: boolean; lastSyncAt?: string; lastError?: string }[];
  /** Work waiting and under way, where it's cheap to count. */
  queues: {
    /** Songs waiting for and under analysis, as AnalysisProgress counts them. */
    analysis?: { waiting: number; working: number; loudnessWaiting: number; loudnessWorking: number; tagsWaiting: number };
    /** DJ mix transitions waiting to be rendered and rendering (one at a time). Absent without audio analysis. */
    transitions?: { waiting: number; working: number };
    /** Songs being encoded for High and Normal quality streams. */
    encodes?: { working: number };
  };
  /** The answers given since the server started, by status class. */
  responses: { status2xx: number; status3xx: number; status4xx: number; status5xx: number };
  /**
   * Since the server started: how many times the stall monitor found its event loop blocked for 500 ms or more (it
   * looks once a minute), the longest block, and when it last found one.
   */
  stalls?: { count: number; longestMs: number; lastAt?: string };
}

export type AlbumSort = 'title' | 'artist' | 'year' | 'added';

/** How faithful a format is (`fidelityOf`): Hi-Res (lossless above CD quality), lossless (CD quality or less), or lossy. */
export type Fidelity = 'hi-res' | 'lossless' | 'lossy';

/**
 * GET /api/albums/filters: what the albums can be filtered by (GET /api/albums?genre=&fidelity=), each with how many
 * albums it finds. A filter by `lossless` finds every lossless album, Hi-Res ones too, and counts them so.
 */
export interface AlbumFilters {
  /** By name, A to Z; told apart regardless of case. */
  genres: { name: string; count: number }[];
  /** Those that find an album, in the order Hi-Res, lossless, lossy. */
  fidelities: { value: Fidelity; count: number }[];
}

/**
 * GET /api/albums with `offset`: one page of the albums, in the order asked for, and how many there are in all. Every
 * page comes from the library at `version`: a later page with another version was read after the library changed,
 * so the pages before it may have moved (start again from the first).
 */
export interface AlbumPage {
  albums: Album[];
  total: number;
  /** The library's version the page was read from; opaque, compare it for equality only. */
  version: string;
}

/** GET /api/artists with `offset`: one page of the artists, A to Z, as AlbumPage. */
export interface ArtistPage {
  artists: Artist[];
  total: number;
  /** As AlbumPage's. */
  version: string;
}

export interface FavoriteTrack extends Track {
  favoritedAt: string;
}

// ── Settings → Requests: what the library manager does when someone requests an album ────

export interface RequestSettings {
  enabled: boolean;
  /** Run the library manager's album search right after adding; off leaves it to the library manager's schedule. */
  searchOnAdd: boolean;
  /** Unset: .env, else the library manager's default. */
  rootFolderPath?: string;
  qualityProfileId?: number;
  metadataProfileId?: number;
}

/** PUT /api/settings/requests: a partial change; null clears a choice. */
export type RequestSettingsPatch = Partial<{
  enabled: boolean;
  searchOnAdd: boolean;
  rootFolderPath: string | null;
  qualityProfileId: number | null;
  metadataProfileId: number | null;
}>;

/** GET /api/settings/requests: the settings, and the library manager's choices (absent when the library manager isn't set up or can't be reached). */
export interface RequestSettingsInfo extends RequestSettings {
  manager: boolean;
  options?: {
    rootFolders: { path: string; freeSpace?: number }[];
    qualityProfiles: { id: number; name: string }[];
    metadataProfiles: { id: number; name: string }[];
  };
  /** Why the options are missing, when the library manager is set up. */
  error?: string;
}

// ── Discover & requests: music that isn't in the library yet ────────────────

export type AvailabilityState =
  | 'available' // playable in Playarr
  | 'partial' // some of its songs are playable; the rest can be requested
  | 'searching' // The library manager is searching indexers
  | 'downloading'
  | 'importing'
  | 'waiting' // saved privately or awaiting a release
  | 'failed'
  | 'none'; // not wanted by the library manager

export interface Availability {
  state: AvailabilityState;
  /** Playarr album id once playable (also while only some of its songs are). */
  albumId?: number;
  /** Songs in the library, and on the full album, when only some of them are. */
  have?: number;
  total?: number;
  /** 0..1 while downloading. */
  progress?: number;
  message?: string;
}

export interface DiscoverAlbum {
  mbid: string; // MusicBrainz release-group id (also used by the library manager)
  title: string;
  artistName: string;
  artistMbid: string;
  year?: number;
  type: string; // Album, EP, Single…
  secondaryTypes: string[];
  coverUrl?: string;
  availability: Availability;
}

export interface DiscoverArtist {
  mbid: string;
  name: string;
  disambiguation?: string;
  imageUrl?: string;
  genres: string[];
  /** Playarr artist id when the artist already has music in the library. */
  artistId?: number;
}

/** Identifies an album by name; the server resolves it to a MusicBrainz release group on request. */
export interface AlbumRef {
  /** MusicBrainz release-group id, when known. */
  mbid?: string;
  /** A specific MusicBrainz release (edition); resolved to its release group on request. */
  releaseMbid?: string;
  artistName: string;
  albumTitle: string;
}

export interface DiscoverTrack {
  id: string;
  title: string;
  artistName: string;
  albumTitle: string;
  duration?: number; // seconds
  coverUrl?: string;
  /** The album to request for this song. */
  album: AlbumRef;
  availability: Availability;
  /** Known without extra lookups: `artistId` if in the library, `artistMbid` if search turned it up. */
  artistId?: number;
  artistMbid?: string;
}

/** An artist name resolved to MusicBrainz (and the library, when owned). */
export interface ArtistMatch {
  mbid: string;
  artistId?: number;
}

export interface DiscoverResults {
  artists: DiscoverArtist[];
  albums: DiscoverAlbum[];
  tracks: DiscoverTrack[];
}

export interface DiscoverArtistDetail extends DiscoverArtist {
  overview?: string;
  albums: DiscoverAlbum[];
  /** Set when MusicBrainz couldn't be reached, so an empty list isn't mistaken for "no albums". */
  discographyError?: string;
}

/** Where a request stands with the admins, until it goes to the library manager: waiting for one to approve or decline it, or declined. */
export type RequestApproval = 'waiting' | 'declined';

/** GET /api/requests: a member gets the requests they asked for, an admin every request, the ones waiting for approval first. */
export interface AlbumRequest {
  /** Saved for this account only. Never queued for approval or acquisition. */
  wishlistOnly?: boolean;
  mbid: string;
  title: string;
  artistName: string;
  coverUrl?: string;
  requestedAt: string;
  availability: Availability;
  /** The account asking asked for it too. Missing from servers older than this field. */
  mine?: boolean;
  /** Only for admins: the other accounts that asked for it, by display name, the first to ask first. */
  askedBy?: string[];
  /** Absent once it has gone to the library manager (asked for by an account that may request, or approved); `waiting` while an admin
   *  hasn't answered, `declined` after one said no. */
  approval?: RequestApproval;
  /** One of the account's own that arrived, or was declined, since the account last looked at Requests
   *  (`POST /api/requests/seen`). */
  unseen?: boolean;
}

/** POST /api/requests/seen: the requests the account has now seen as they are (every one of its own when absent). */
export interface RequestsSeen {
  mbids?: string[];
}

// ── Playlists ───────────────────────────────────────────────────────────────

export type CoverLayout = 'ridges' | 'grooves' | 'blocks' | 'horizon' | 'currents' | 'colonies';

/** Artwork generated from what the playlist's songs sound like, pinned once drawn. */
export interface PlaylistCoverInfo {
  /** Versioned: changes when the cover or the playlist's name changes. */
  url: string;
  layout: CoverLayout;
  /** Which variation of the layout (the picker's Shuffle). */
  variant: number;
  /** Drawn and pinned: it changes only when the user picks a new cover. */
  frozen: boolean;
  /** The songs have changed a lot since the cover was drawn. */
  stale: boolean;
  /** Typical tempo of the songs with a clear beat. */
  tempo?: number;
  /** 0–1. */
  energy: number;
  /** Main styles, strongest first. */
  styles: string[];
  era?: [from: number, to: number];
  /** Songs whose audio has been analyzed, of `total`. */
  analyzed: number;
  total: number;
  /** Still listening to some songs (before the cover is pinned, it refines as they land). */
  pending: boolean;
}

export interface PlaylistSummary {
  id: number;
  name: string;
  description: string;
  trackCount: number;
  duration: number; // seconds, playable tracks only
  cover: PlaylistCoverInfo;
  updatedAt: string;
  /** The display name of the account it belongs to. */
  owner: string;
  /** Visible to every account on this server (only its owner changes it, but for the songs of a collaborative one). */
  shared: boolean;
  /** It belongs to the account asking: only its owner renames it, describes it, gives it a cover, shares it and deletes it. */
  mine: boolean;
  /**
   * Shared, and its owner lets everyone it's shared with add, remove and reorder its songs. Servers from before
   * collaborative playlists don't send it (nor `canEdit`): read none as false.
   */
  collaborative?: boolean;
  /** The account asking may add, remove and reorder its songs: its owner, or anyone while it's collaborative. Read none as `mine`. */
  canEdit?: boolean;
}

export interface PlaylistItem {
  itemId: number;
  recordingId: string;
  title: string;
  artistName: string;
  albumTitle: string;
  addedAt: string;
  /**
   * Who added it, by display name, when that was neither the playlist's owner nor the account asking: someone it's
   * shared with, while it was collaborative. None for its owner's songs, the asker's own, and songs from before
   * Playarr kept who added them.
   */
  addedBy?: string;
  /** The playable track, or undefined if the song is no longer in the library. */
  track?: Track;
}

export interface PlaylistDetail extends PlaylistSummary {
  items: PlaylistItem[];
}

// ── Recommendations ─────────────────────────────────────────────────────────

export interface RecommendedTrack {
  recordingId: string;
  title: string;
  artistName: string;
  albumTitle: string;
  coverUrl?: string;
  /** Title of the song it's most similar to: one of the playlist's, or a favorite. */
  because: string;
  /** Set when the song is in the library: play it or add it directly. */
  track?: Track;
  /** Set when it isn't: request its album through the library manager. */
  album?: AlbumRef;
  availability?: Availability;
  /** Lead artist, for linking: `artistId` when they're in the library, else their discover page by `artistMbid`. */
  artistId?: number;
  artistMbid?: string;
}

export interface Recommendations {
  /** Similar songs you already have. */
  owned: RecommendedTrack[];
  /** Similar songs you don't have yet. */
  missing: RecommendedTrack[];
  seedCount: number;
}

export * from './fidelity.ts';
export * from './playable.ts';
export * from './range.ts';

// ── Settings: catalog sources ───────────────────────────────────────────────

export type SourceKind = 'manager' | 'folder';

export type FolderAccessKind = 'local' | 'ssh' | 'sftp' | 'smb';

/** The key an SSH or SFTP host showed when Playarr first connected (or when an admin last saved the source): a host with another key is refused. */
export interface SshHostKey {
  /** The key's type as SSH names it: ssh-ed25519, ecdsa-sha2-nistp256, ssh-rsa… */
  type: string;
  /** OpenSSH's SHA-256 fingerprint, as `ssh-keygen -l` shows it: SHA256: and the digest in base64, without padding. */
  fingerprint: string;
}

export interface SourceInfo {
  id: number;
  kind: SourceKind;
  name: string;
  /** Place in the priority list: equally good copies play from the source listed first. */
  position: number;
  enabled: boolean;
  /** Connection settings without secrets. Absent for visitors outside the local network. */
  settings?: {
    url?: string;
    path?: string;
    /** Folder sources: where the folder is. Absent means this server. For SMB, `path` is /share/folder. */
    access?: FolderAccessKind;
    host?: string;
    port?: number;
    user?: string;
    privateKeyPath?: string;
    /** SMB: the account's domain (rclone's default is WORKGROUP). */
    domain?: string;
    /** SSH and SFTP: the host key Playarr trusts for this host and port. Absent until the first connection. */
    hostKey?: SshHostKey;
  };
  /** Secret fields that have a saved value. The values themselves are never sent. */
  secrets: string[];
  lastSyncAt?: string;
  error?: string;
  syncing: boolean;
  songs: number;
  albums: number;
  /** Albums this source has every song of (their length known from the library manager, a MusicBrainz match or the files' track total). */
  albumsComplete: number;
  /** Albums this source has some of the songs of. */
  albumsIncomplete: number;
  /** Albums whose length isn't known (not identified on MusicBrainz), and each artist's loose songs. */
  albumsUnknown: number;
  /** Songs on the albums this source has every song of (adding up to `songs` with the two below). */
  songsComplete: number;
  /** Songs on the albums this source has some of the songs of. */
  songsIncomplete: number;
  /** Songs on albums of unknown length, and a folder's songs not matched yet (`review`) whatever their album. */
  songsUnknown: number;
  /** Folder sources: songs matched on MusicBrainz (automatically, by you, or by their tags), or named by you. */
  matched: number;
  /** Folder sources: songs waiting for the user's review (to pick a match, or found nowhere). */
  review: number;
  /** Folder sources: songs left as their tags describe them (ignored in review). */
  ignored: number;
  /** Folder sources: album groups still being matched. */
  matching: number;
  /** Folder sources: Playarr can write to the folder (needed to organize it). */
  writable?: boolean;
}

export interface SourcesResponse {
  sources: SourceInfo[];
  /** False for visitors outside the local network: Settings is read-only for them. */
  canEdit: boolean;
}

export interface SourceInput {
  kind?: SourceKind;
  name?: string;
  enabled?: boolean;
  /** Library manager: url, apiKey. Folder: path, plus access/host/port/user/password for SSH, SFTP or SMB, with privateKeyPath (SSH, SFTP) or domain (SMB); for SMB, `path` is /share/folder. Leaving a secret out keeps the saved one, but only for the same server: the saved API key for the same address, the saved password for the same host, port and user (400 otherwise). */
  settings?: {
    url?: string;
    apiKey?: string;
    path?: string;
    access?: FolderAccessKind;
    host?: string;
    port?: number;
    user?: string;
    password?: string;
    privateKeyPath?: string;
    domain?: string;
  };
}

export interface SourceTestResult {
  ok: boolean;
  version?: string;
  error?: string;
}

/** A folder on the server, for choosing a folder source. */
export interface FolderListing {
  /** null: the list of folders sources may use (FOLDER_ROOTS). */
  path: string | null;
  /** Where "up" goes; null: back to that list. */
  parent: string | null;
  folders: { name: string; path: string }[];
  /** Audio files directly in this folder. */
  audioFiles: number;
  /** A folder sources may use that is missing or completely empty: in Docker, nothing is mounted there yet. */
  emptyRoot?: boolean;
}

// ── Matching: identifying folder music on MusicBrainz ───────────────────────

export interface ReviewFile {
  rel: string;
  title: string;
  trackNumber: number;
  discNumber: number;
  duration: number;
}

export interface ReviewCandidate {
  releaseId: string;
  releaseGroupId: string;
  /** The album (release group) title. */
  title: string;
  /** This edition's own title, when it differs from the album's ("Mezzanine (Deluxe)"). */
  releaseTitle?: string;
  artistName: string;
  /** The album's first release year. */
  year?: number;
  /** This edition's release date: "1998", "1998-04" or "1998-04-20". */
  date?: string;
  /** ISO country code, or XE (Europe) / XW (worldwide). */
  country?: string;
  /** Official, Promotion, Bootleg… */
  status?: string;
  /** MusicBrainz's note telling editions apart ("deluxe", "remaster"). */
  disambiguation?: string;
  /** "Album", "Album · Compilation", "EP"… */
  type?: string;
  /** "2×CD", "Digital Media"… */
  format?: string;
  labels?: { name?: string; catalogNumber?: string }[];
  barcode?: string;
  /** The album cover (Cover Art Archive, through /art/remote). */
  coverUrl?: string;
  /** False while the edition details above are still being fetched from MusicBrainz. */
  detailed: boolean;
  /** 0..1 */
  score: number;
  tracks: { disc: number; position: number; title: string; duration: number }[];
  /** File (rel) → index in `tracks` it was matched to. */
  matches: Record<string, number>;
}

export interface ReviewGroup {
  groupKey: string;
  artistName: string;
  albumTitle?: string;
  files: ReviewFile[];
  candidates: ReviewCandidate[];
  /** Matching found nothing on MusicBrainz for these files: search with other names, or fix the names. */
  notFound?: boolean;
}

export interface ReviewAction {
  groupKey: string;
  /** A candidate to use; null: leave this group unmatched for good. */
  releaseId?: string | null;
  /** Look for other candidates. */
  search?: { artist: string; album: string };
  /** Use these names instead of the files' own (no MusicBrainz match): song titles by file. */
  names?: { artist: string; album: string; titles: Record<string, string> };
}

export interface MatchingSettings {
  /** An AcoustID key is saved (the key itself is never sent). */
  acoustid: boolean;
  /** fpcalc (Chromaprint) is installed, so fingerprints can be computed. */
  fingerprints: boolean;
}

/** MusicBrainz answers about one request per second; the UI explains waits with this. */
export interface MusicBrainzStatus {
  /** Lookups waiting in line (including the one running). */
  queued: number;
  /** Of those, how many are background work (identifying folder music). */
  background: number;
  /** Rough seconds until the queue is empty. */
  etaSeconds: number;
  /** Folder album groups still waiting to be matched. */
  matching: number;
}

// ── Organizing folder files ─────────────────────────────────────────────────

export interface OrganizeMove {
  /** Current path, relative to the folder. Also the move's id. */
  from: string;
  to: string;
  artist: string;
  album?: string;
  /** Album and song known on MusicBrainz; guesses start unchecked. */
  confident: boolean;
}

export interface OrganizeSkip {
  from: string;
  to?: string;
  reason: string;
}

export interface OrganizePlan {
  writable: boolean;
  /** Why files can't be organized here, when they can't. */
  reason?: string;
  moves: OrganizeMove[];
  skipped: OrganizeSkip[];
  /** The newest batch that can still be undone. */
  lastBatch?: { id: number; files: number; at: string };
}

export interface OrganizeResult {
  batchId: number;
  moved: number;
  skipped: OrganizeSkip[];
}

/** Browse folders on this server, or over a (possibly unsaved) SSH, SFTP or SMB connection. For SMB, `/` lists the shares. */
export interface FolderBrowseRequest {
  path?: string;
  /** A saved source whose connection to use: its saved password for the same host, port and user, its host key for the same host and port. */
  id?: number;
  connection?: {
    access: FolderAccessKind;
    host?: string;
    port?: number;
    user?: string;
    password?: string;
    privateKeyPath?: string;
    domain?: string;
  };
}

/** Which folder locations this server can reach. */
export interface FolderAccessOptions {
  /** rclone is installed, so SMB shares work. */
  smb: boolean;
}

/** Settings → Updates: how often the updater container checks GitHub. */
export type UpdateInterval = 15 | 60 | 360 | 1440;

/** Settings → Updates: stable installs the newest release on GitHub, edge every commit on main; either once its checks pass. */
export type UpdateChannel = 'stable' | 'edge';

/** What Settings → Updates can change. Not the repository, branch or commit: only the configured repository's releases or main are deployed. */
export interface UpdateSettings {
  enabled: boolean;
  intervalMinutes: UpdateInterval;
  /** A new install starts on stable; one that saved its settings before there were channels stays on edge. Absent from older servers, which follow main. */
  channel?: UpdateChannel;
}

export interface UpdateInfo extends UpdateSettings {
  /** Updates can be managed here (Docker setup with the updater running). */
  available: boolean;
  /** Why not, when not. */
  reason?: string;
  status?: {
    state: 'idle' | 'checking' | 'failed';
    /** Unix seconds. 0: never. */
    lastCheck: number;
    lastUpdate: number;
    /** Commit running (full SHA), and the newest on the channel, when known. */
    deployed?: string;
    latest?: string;
    /** Unix seconds when the running commit was installed (by the updater or by hand), when known. */
    deployedAt?: number;
    /** Unix seconds when the newest version came out: its release's publication on stable, the commit's date on edge. */
    latestAt?: number;
    error?: string;
    /** The channel the last check followed. */
    channel?: UpdateChannel;
    /** On stable, the newest release's tag (the release `latest` is). */
    release?: string;
    /**
     * Why the last check didn't install `latest`: its checks on GitHub haven't finished (waiting) or failed (checksFailed),
     * stable has no release yet (noRelease), or it didn't start and the version that was running came back (rolledBack).
     * waiting and noRelease aren't failures (state idle); the others come with `error`. Absent: updated, up to date, or
     * another failure.
     */
    outcome?: 'waiting' | 'checksFailed' | 'noRelease' | 'rolledBack';
  };
  /** A Check now is waiting for the updater. */
  requested: boolean;
  /** The last run's output (update.sh), last 60 lines. */
  log?: string;
}

// ── Settings → Away from home: reachable from outside over HTTPS? ───────────

/** The reachability check's steps, in the order they run. */
export type ReachabilityStepKind = 'address' | 'dns' | 'connect' | 'certificate' | 'playarr';

/** How a step went; skipped when an earlier one failed. */
export type ReachabilityStatus = 'ok' | 'warn' | 'fail' | 'skipped';

/**
 * What the check concluded: reachable when every step passed, unreachable when one failed for sure, unconfirmed when
 * the server couldn't tell from inside the home (many routers don't let a machine reach its own public address).
 */
export type ReachabilityVerdict = 'reachable' | 'unreachable' | 'unconfirmed';

export interface ReachabilityStep {
  id: ReachabilityStepKind;
  /** What it checks: "Connection". */
  label: string;
  status: ReachabilityStatus;
  /** What it found: "music.example.com is 203.0.113.7", "The certificate has expired." */
  detail?: string;
  /** What to do about it, when it isn't ok. */
  fix?: string;
}

/**
 * POST /api/settings/reachability/check: whether phones away from home reach this server at PUBLIC_URL over HTTPS,
 * checked from the server itself, which asks its own public address the way a phone would.
 */
export interface ReachabilityCheck {
  verdict: ReachabilityVerdict;
  /** The verdict in a sentence: "Phones away from home can reach this server at https://music.example.com." */
  summary: string;
  /** PUBLIC_URL as checked; absent when it isn't set. */
  publicUrl?: string;
  steps: ReachabilityStep[];
  /** When it ran (ISO 8601). */
  checkedAt: string;
}

// ── Song metadata (track menu → Show metadata) ───────────────────────────────

/** A file's own tags (folder sources), as read from the file. */
export interface FileTags {
  title?: string;
  artist?: string;
  albumArtist?: string;
  album?: string;
  trackNumber?: number;
  trackTotal?: number;
  discNumber?: number;
  year?: number;
  genres: string[];
  recordingMbid?: string;
  releaseGroupMbid?: string;
  releaseId?: string;
  artistMbid?: string;
  albumArtistMbid?: string;
}

/** One file of a song, in one source. */
export interface TrackCopyMetadata {
  fileId: number;
  /** The copy Playarr plays (best quality, then source order). */
  playing: boolean;
  source: {
    id: number;
    name: string;
    kind: SourceKind;
    /** "This server", "me@nas (SSH)"…: home network only. */
    location?: string;
  };
  /** Where the source keeps the file: home network only. */
  path?: string;
  /** Where Playarr reads it, when that differs (a managed path mapped through PATH_MAP): home network only. */
  readPath?: string;
  size: number;
  format: AudioFormat;
  /** When this file entered the library. */
  addedAt?: string;
  /** Folder files: the tags inside the file. */
  tags?: FileTags;
  /** Folder files: how the song was identified on MusicBrainz. */
  match?: { state: string; score?: number };
}

/** POST /api/files/:fileId/rematch: what matching a file on MusicBrainz again did. */
export type RematchResult =
  | {
      kind: 'folder';
      /** What became of the file: matched (auto), waiting for review, or left with its own tags. */
      state: 'auto' | 'manual' | 'review' | 'unmatched' | 'ignored';
      /** The song the file belongs to now (it changes when a match gives it its real MusicBrainz id). */
      trackId?: number;
    }
  | {
      kind: 'manager';
      /** The library manager is refreshing the artist from MusicBrainz; Playarr picks the changes up on its next sync. */
      message: string;
    };

/** GET /api/tracks/:id/metadata: everything Playarr knows about a song. */
export interface TrackMetadata {
  trackId: number;
  title: string;
  artistName: string;
  albumTitle: string;
  trackNumber: number;
  discNumber: number;
  duration: number;
  explicit: boolean;
  /** MusicBrainz recording id, or Playarr's own "local:"/"track:" id when unknown. */
  recordingId: string;
  albumId: number;
  albumMbid?: string;
  releaseDate?: string;
  albumType: string;
  secondaryTypes: string[];
  genres: string[];
  artistId: number;
  artistMbid?: string;
  /** Every file of this song, the one that plays first. */
  copies: TrackCopyMetadata[];
  /** What the song sounds like (Playarr's own analysis), when measured. */
  analysis?: {
    /** Tempo, and how sure the beat is (0–1): from beat analysis, once the song has one. */
    bpm?: number;
    pulse?: number;
    loudness: number;
    dynamics: number;
    brightness: number;
    busyness: number;
    bass: number;
  };
  /** Paths and locations were left out: the request didn't come from the home network. */
  pathsHidden: boolean;
}

// ── Made for you: generated mixes and the listening history behind them ─────

/** One song heard (or skipped) on a device, reported when it stops being the current song. */
export interface PlayReport {
  trackId: number;
  recordingId: string;
  /** When it started, ISO. */
  at: string;
  /** Local hour (0–23) and weekday (0 = Sunday) where it was heard: the server may be in another time zone. */
  hour: number;
  weekday: number;
  /** Seconds actually heard. */
  seconds: number;
  /** Left for another song early: a "not now". */
  skipped: boolean;
}

export type MixKind =
  | 'vibes'
  | 'discovery'
  | 'repeat'
  | 'blast'
  | 'deepcuts'
  | 'fresh'
  | 'decade'
  | 'genre'
  | 'energy'
  | 'chill'
  | 'winddown'
  | 'focus'
  | 'onthisday';

/** Feeling Lucky: songs put together on the spot from one that suits the hour. */
export interface LuckyMix {
  tracks: Track[];
  /** What the first song was picked for: "Your 9 PM sound", "Evening: warm". */
  subtitle: string;
}

export interface MixSummary {
  /** Stable per mix, e.g. "vibes", "genre-electronic", "decade-1990". */
  key: string;
  kind: MixKind;
  title: string;
  /** One line under the title on Home. */
  subtitle: string;
  /** Why these songs: shown on the mix's page. */
  description: string;
  trackCount: number;
  duration: number;
  /** Up to four album covers for the mix's cover. */
  covers: string[];
  /** OKLCH hue of the mix's colour. */
  hue: number;
  generatedAt: string;
  /** When it will be made again (a new hour, day or week). */
  refreshesAt: string;
}

export interface MixDetail extends MixSummary {
  tracks: Track[];
}

export interface MixSettings {
  /** Kinds of mix to make; missing kinds count as on. */
  enabled: Partial<Record<MixKind, boolean>>;
  /** Songs per mix. */
  length: 25 | 50 | 75 | 100;
  /** Discovery Weekly: 0 (more of what you like) … 1 (further afield). */
  adventurous: number;
  /** Blast from the past: songs not heard for at least this many days. */
  blastDays: 30 | 90 | 180 | 365;
  genreMixes: number;
  decadeMixes: number;
  /** Record what's played (the history the mixes learn from). */
  recordHistory: boolean;
  /** Measure the sound of every song in the library (energy, tempo…), not just those in playlists. */
  analyzeLibrary: boolean;
  /** The household's time zone, for hours, days and Mondays; set from the first device that asks. */
  timeZone?: string;
}

export interface MixSettingsInfo extends MixSettings {
  /** Whether this server can measure sound at all (ANALYSIS=on). */
  analysisAvailable: boolean;
  history: { plays: number; since?: string };
}

/**
 * How much to turn a song (dB) so it plays at the standard loudness (−14 LUFS): negative turns a loud
 * song down, positive a quiet one up (as far as its peak leaves room).
 */
export interface TrackLevel {
  /** The song on its own. */
  track: number;
  /** The song within its album, keeping the album's quiet and loud songs as they were mastered. */
  album?: number;
  /** What was measured (for Stats for nerds): its loudness (LUFS, EBU R128) and its highest sample (dBFS). */
  lufs?: number;
  peak?: number;
}

/** Settings → Mixes → ListenBrainz. The token is never sent back. */
export interface ListenBrainzInfo {
  /** A token is saved. */
  connected: boolean;
  /** The ListenBrainz account the token belongs to. */
  user?: string;
  enabled: boolean;
  /** Plays waiting to be sent. */
  pending: number;
  /** Plays sent so far. */
  sent: number;
  /** Plays in the history from before connecting, which can be sent too. */
  earlier: number;
  lastSentAt?: string;
  /** Why sending stopped, e.g. the token was revoked. */
  error?: string;
}

/**
 * Settings → Mixes → Last.fm: as ListenBrainzInfo, for the account's Last.fm. Accounts connect through the server's
 * own Last.fm API account, which an admin adds once (`PUT /api/settings/lastfm/app`); its shared secret and the
 * accounts' session keys are never sent back.
 */
export interface LastFmInfo {
  /** The server has a Last.fm API account, so accounts can connect. */
  available: boolean;
  /** For an admin: the API key of the server's Last.fm API account. */
  apiKey?: string;
  /** A session is saved. */
  connected: boolean;
  /** The Last.fm user the session belongs to. */
  user?: string;
  enabled: boolean;
  /** Plays waiting to be sent. */
  pending: number;
  /** Plays sent so far. */
  sent: number;
  /** Plays in the history from before connecting, which can be sent too. */
  earlier: number;
  lastSentAt?: string;
  /** Why sending stopped, e.g. access was taken back on Last.fm. */
  error?: string;
}

/**
 * POST /api/settings/lastfm/connect: the Last.fm page where the account allows Playarr, and the token to finish with
 * (POST /api/settings/lastfm/finish) once it has. The token lasts an hour.
 */
export interface LastFmConnect {
  url: string;
  token: string;
}

/** A song's words: timed lines when known (to follow along), else the text. */
export interface Lyrics {
  /** Lines with when they're sung, in seconds. */
  synced?: { at: number; text: string }[];
  plain?: string;
  /** Known to have no words. */
  instrumental?: boolean;
  /** Where they came from: the file (its tags or an .lrc beside it) or LRCLIB. */
  source: 'file' | 'lrclib';
}

/** Listening stats: the last 4 weeks, 6 months, 12 months, all time, or a calendar year ("2026"). */
export type StatsRange = 'month' | 'halfyear' | 'year' | 'all' | `${number}`;

/** What was played in a period, from the listening history. Minutes are minutes heard. */
export interface ListeningStats {
  range: StatsRange;
  from?: string;
  to: string;
  minutes: number;
  plays: number;
  songs: number;
  artists: number;
  /** Days with something played. */
  days: number;
  /** Artists first heard in this period. */
  newArtists: number;
  /** Most days in a row with something played. */
  longestStreak: number;
  /**
   * Days in a row with something played up to today, or up to yesterday until something is played today (a streak
   * isn't broken before the day's first song). Days as `longestStreak` counts them, within the period; 0 for a past
   * year, or when nothing was played yesterday or today. A new record when it's above 1 and equals `longestStreak`.
   * Absent from servers before it (read as 0).
   */
  currentStreak?: number;
  topArtists: { artist: Artist; plays: number; minutes: number }[];
  topAlbums: { album: Album; plays: number; minutes: number }[];
  topTracks: { track: Track; plays: number }[];
  topGenres: { genre: string; minutes: number }[];
  /** Minutes by hour of the day (local time where it was played). */
  hours: number[];
  /** Minutes by day of the week, Sunday first. */
  weekdays: number[];
  /** Minutes by month, for a calendar year. */
  months?: number[];
  /** The first song played in the period. */
  firstSong?: { track: Track; at: string };
  /** Calendar years with history, newest first: each has a year in review. */
  years: number[];
}

// ── Accounts ────────────────────────────────────────────────────────────────

export type AccountRole = 'admin' | 'member';

/** Someone who signs in to this server: their history, mixes, favorites and playlists are their own. */
/** Settings kept on each device that an admin can stop an account from changing. */
export type DeviceSetting = 'playback' | 'appearance';

/** How an account adds albums: automatic, subject to approval, private wishlist only, or disabled. */
export type RequestAccess = 'on' | 'ask' | 'wishlist' | 'off';

export interface Account {
  id: number;
  username: string;
  name: string; // display name
  role: AccountRole;
  /** May ask for albums: true for `on`, `ask` and `wishlist`. */
  canRequest: boolean;
  /** Whether its requests wait for an admin's approval (`ask`, for members only: an admin's own go straight to the library manager).
   *  Missing from servers older than this field: `canRequest` alone, `on` or `off`. */
  requestAccess?: RequestAccess;
  sources: number[] | null; // null = every source
  hasPassword: boolean; // false until set up
  /** The device settings an admin has stopped this account from changing (never an admin's own). Missing from
   *  servers older than this field: nothing locked. */
  locked?: DeviceSetting[];
}

/** An account as Settings → Accounts lists it for admins: with how many songs it has played (skips aside) and
 *  how many playlists it has made. */
export interface ListedAccount extends Account {
  plays: number;
  playlists: number;
}

/** A device signed in to an account. */
export interface SessionInfo {
  id: number;
  device: string;
  platform: string;
  createdAt: string;
  lastSeenAt: string;
  current: boolean;
}

/** GET /api/server: which server this is, for apps finding and remembering it. */
export interface ServerInfo {
  id: string;
  name: string;
  version: string;
  minAppVersion: string;
  /** The oldest TV app this server works with (plan 9). Missing from servers older than the TV app. */
  minTvVersion?: string;
  setup: boolean;
  /** Only while `setup`: the owner's current username, for the setup page to pre-fill. */
  ownerUsername?: string;
  /** PUBLIC_URL when set (e.g. https://tracklist.me): the address every client should use. */
  publicUrl?: string;
}

export interface SignInResponse {
  token: string;
  account: Account;
}

/** GET /api/auth/proof: the server at an app's home address proving it holds the app's session, before the app sends
 *  its token there (docs/server/accounts-and-access.md, "The home address"). */
export interface AuthProof {
  /** HMAC-SHA256 keyed by the SHA-256 of the session's token, of "playarr-home-proof:" and the nonce; base64url. */
  proof: string;
}

/** POST /api/auth/device: a TV (or anything without a keyboard) starts signing in. It shows `code` and a QR code for
 *  `verifyUrl`; someone signed in on a phone or the web approves it there, and the TV, asking with `pollToken` every
 *  `interval` seconds, gets a session of the approver's account (plan 9 §3). */
export interface DeviceCodeStart {
  /** 8 characters from the setup codes' alphabet, shown as two groups of four. */
  code: string;
  /** `<server>/link?code=<code>`, for the QR code. */
  verifyUrl: string;
  /** Only the TV has it: the code alone can't collect the session. */
  pollToken: string;
  /** Seconds the code lasts (600). */
  expiresIn: number;
  /** Seconds to wait between polls (5). */
  interval: number;
}

/** POST /api/auth/device/poll: still waiting, approved (with the TV's own session), or expired (start again). */
export type DevicePoll = { status: 'pending' } | { status: 'expired' } | ({ status: 'approved' } & SignInResponse);

/** POST /api/auth/device/lookup (signed in): which device a code is for, before approving it. */
export interface DeviceCodeInfo {
  device: string;
  platform: string;
  expiresAt: string;
}

/** A one-time code (and link) for choosing a first password. */
export interface SetupCode {
  code: string;
  link: string;
  expiresAt: string;
}

/** POST /api/accounts: the new account, with the code its person chooses a password with. */
export interface CreatedAccount {
  account: Account;
  setup: SetupCode;
}

// ── Settings → Analysis (here, not in the web client, so the iOS models are generated from it) ──

/** The analyses Settings → Analysis runs over the library. */
export type AnalysisKind = 'beats' | 'sound' | 'loudness' | 'tags';

/** How far each analysis has got over the library (GET /api/analysis/progress). */
export interface AnalysisProgress {
  /** Audio analysis is on (beat and sound analysis need it; tags are looked up without). */
  enabled: boolean;
  /** Songs in the library. */
  songs: number;
  /** Songs with a mix map; of those, the ones whose beats the beat model found; failed lately (tried again a day later). */
  beats: { ready: number; beatModel: number; failed: number };
  /** Songs with their tempo, energy and texture measured; failed lately. */
  sound: { ready: number; failed: number };
  /** Songs with their loudness measured (for even volume); failed lately. */
  loudness: { ready: number; failed: number };
  /** Of the songs with a MusicBrainz id (the only ones ListenBrainz knows), those looked up. */
  tags: { ready: number; songs: number };
  /** Songs queued for beat or sound analysis, and being analysed now. */
  waiting: number;
  working: number;
  /** The same for loudness analysis (its own queue). */
  loudnessWaiting: number;
  loudnessWorking: number;
  /** Songs queued for a tag lookup. */
  tagsWaiting: number;
  /** The whole library is analysed in the background; otherwise songs as they come up to play. */
  libraryScan: boolean;
}

/** PUT /api/settings/mixes: the settings to change. */
export type MixSettingsPatch = Partial<MixSettings>;

/** PUT /api/settings/updates: the settings to change. */
export type UpdateSettingsPatch = Partial<UpdateSettings>;
