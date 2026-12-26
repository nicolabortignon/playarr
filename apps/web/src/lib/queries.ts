import type {
  AlbumRef,
  AlbumRequest,
  AlbumSort,
  AvailabilityState,
  CoverLayout,
  DeviceSetting,
  FavoriteTrack,
  FolderBrowseRequest,
  LibraryStats,
  LastFmInfo,
  ListenBrainzInfo,
  MixDetail,
  MixSettings,
  MixSettingsInfo,
  PlaylistDetail,
  RequestSettingsInfo,
  RequestSettingsPatch,
  ReviewAction,
  ReviewGroup,
  SourceInput,
  StatsRange,
  Track,
  UpdateInfo,
  UpdateSettings,
} from '@playarr/shared';
import { MIX_MAP_VERSION, type MixMap, type MixMapEntry } from '@playarr/mix';
import { keepPreviousData, queryOptions, useInfiniteQuery, useMutation, useQueries, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useMemo, useRef, useState } from 'react';
import { api, ApiError, type AlbumFilter, type AnalysisKind } from './api';
import { plural } from './format';
import { queryClient } from './queryClient';
import { toast } from './toast';

export const useHealth = () =>
  useQuery({ queryKey: ['health'], queryFn: api.health, staleTime: 30_000, refetchInterval: 60_000 });

/** The pages that show the library, asked again once it changes. */
const LIBRARY_KEYS = ['albums', 'artists', 'artist', 'search', 'discover', 'discover-artist', 'recommendations'];

/** What the library holds, as health counts it: it changes when albums or songs arrive or go, not when a sync finds nothing new. */
export const libraryContents = (stats: LibraryStats | undefined) => stats && `${stats.albums} ${stats.tracks} ${stats.sizeBytes}`;

/**
 * The library changed on the server (an album someone else asked for arrived, a source synced): the pages that show it
 * are asked again. A member's requests are only their own, so it's health, asked every minute, that says so. Mounted
 * once (AppShell).
 */
export function useWatchLibrary() {
  const client = useQueryClient();
  const contents = libraryContents(useHealth().data?.library);
  const previous = useRef<string>(undefined);
  useEffect(() => {
    if (!contents) return;
    const changed = previous.current !== undefined && previous.current !== contents;
    previous.current = contents;
    if (changed) for (const key of LIBRARY_KEYS) void client.invalidateQueries({ queryKey: [key] });
  }, [contents, client]);
}

/** How busy MusicBrainz is. Polled quickly while lookups wait, slowly otherwise; off when `enabled` is false. */
export const useMusicBrainzStatus = (enabled = true) =>
  useQuery({
    queryKey: ['musicbrainz-status'],
    queryFn: api.musicbrainzStatus,
    enabled,
    refetchInterval: (q) => (q.state.data?.queued ? 1500 : 15_000),
  });

/** How far each analysis has got over the library: polled while songs are waiting or being analyzed, then left alone. */
export const useAnalysisProgress = (enabled = true) =>
  useQuery({
    queryKey: ['analysis-progress'],
    queryFn: api.analysisProgress,
    enabled,
    refetchInterval: (q) => {
      const d = q.state.data;
      return d && (d.waiting > 0 || d.working > 0 || d.loudnessWaiting > 0 || d.loudnessWorking > 0 || d.tagsWaiting > 0) ? 10_000 : false;
    },
  });

/** Settings → Analysis → Analyze all songs now (or again): the progress then polls while they're analyzed. */
export function useRunAnalysis() {
  const client = useQueryClient();
  return useMutation({
    /** `again`: every song, those already done included. */
    mutationFn: ({ kind, again = false }: { kind: AnalysisKind | 'all'; again?: boolean }) => api.runAnalysis(kind, again),
    onSuccess: ({ queued }, { kind, again }) => {
      const songs = `${queued.toLocaleString('en')} ${queued === 1 ? 'song' : 'songs'}`;
      const doing = kind === 'tags' ? 'Looking up' : 'Analyzing';
      toast(
        queued
          ? `${doing} ${songs}${again ? ' again' : ''} in the background`
          : `Every song is already ${kind === 'tags' ? 'looked up' : 'analyzed'} or waiting its turn`,
      );
      void client.invalidateQueries({ queryKey: ['analysis-progress'] });
    },
    onError: (err) => toast((err as Error).message, 'error'),
  });
}

export const useArtists = () => useQuery({ queryKey: ['artists'], queryFn: api.artists });

export const artistQuery = (id: number) => queryOptions({ queryKey: ['artist', id], queryFn: () => api.artist(id) });
export const useArtist = (id: number) => useQuery({ ...artistQuery(id), enabled: Number.isFinite(id) });

export const useAlbums = (sort: AlbumSort, limit?: number) =>
  useQuery({
    queryKey: ['albums', sort, limit],
    queryFn: () => api.albums(sort, limit),
    placeholderData: keepPreviousData,
  });

/** How many albums the Albums page asks for at a time: a few screenfuls, and a multiple of every grid's columns. */
export const ALBUM_PAGE = 120;

/**
 * The albums in this order a page at a time (`fetchNextPage` for the next), so a collector's 10,000 open as fast
 * as a few dozen: the first page is about 60 KB where the whole list is about 5 MB.
 */
export const useAlbumPages = (sort: AlbumSort, filter: AlbumFilter = {}) =>
  useInfiniteQuery({
    queryKey: ['albums', sort, 'pages', filter.genre ?? '', filter.fidelity ?? ''],
    queryFn: ({ pageParam }) => api.albumPage(sort, pageParam, ALBUM_PAGE, filter),
    initialPageParam: 0,
    getNextPageParam: (last, pages) => {
      const loaded = pages.reduce((n, page) => n + page.albums.length, 0);
      return last.albums.length && loaded < last.total ? loaded : undefined;
    },
    placeholderData: keepPreviousData,
  });

/** What the albums can be filtered by: their genres and fidelities, with how many albums each finds. */
export const useAlbumFilters = () => useQuery({ queryKey: ['albums', 'filters'], queryFn: api.albumFilters });

/** `seed` is only part of the cache key: bump it to draw a fresh random set. */
export const useRandomAlbums = (limit = 12, seed = 0) =>
  useQuery({
    queryKey: ['albums', 'random', limit, seed],
    queryFn: () => api.randomAlbums(limit),
    staleTime: Infinity,
    placeholderData: keepPreviousData,
  });

export const albumQuery = (id: number) => queryOptions({ queryKey: ['album', id], queryFn: () => api.album(id) });
export const useAlbum = (id: number) => useQuery({ ...albumQuery(id), enabled: Number.isFinite(id) });

export const useSearch = (q: string) =>
  useQuery({
    queryKey: ['search', q],
    queryFn: ({ signal }) => api.search(q, signal),
    enabled: q.trim().length > 0,
    placeholderData: keepPreviousData,
  });

export const useDiscover = (q: string) =>
  useQuery({
    queryKey: ['discover', q],
    queryFn: ({ signal }) => api.discover(q, signal),
    enabled: q.trim().length >= 2,
    staleTime: 60_000,
    placeholderData: keepPreviousData,
    retry: false,
  });

export const useDiscoverArtist = (mbid: string | undefined) =>
  useQuery({
    queryKey: ['discover-artist', mbid],
    queryFn: ({ signal }) => api.discoverArtist(mbid!, signal),
    enabled: !!mbid,
    staleTime: 60_000,
  });

/** Artists like this one (ListenBrainz), in the library or not. Changes slowly: kept for an hour. */
export const useSimilarArtists = (mbid: string | undefined) =>
  useQuery({
    queryKey: ['similar-artists', mbid],
    queryFn: ({ signal }) => api.similarArtists(mbid!, signal),
    enabled: !!mbid,
    staleTime: 60 * 60_000,
    retry: false,
  });

export const useArtistLookup = (name: string) =>
  useQuery({
    queryKey: ['artist-lookup', name],
    queryFn: ({ signal }) => api.findArtist(name, signal),
    enabled: !!name,
    staleTime: Infinity,
  });

const ACTIVE: AvailabilityState[] = ['searching', 'downloading', 'importing'];

/** Requests, polled while any are in flight. Read-only: safe to use in many places (album cards, say). */
export function useRequests() {
  return useQuery({
    queryKey: ['requests'],
    queryFn: api.requests,
    refetchInterval: (q) => (q.state.data?.some((r) => ACTIVE.includes(r.availability.state)) ? 10_000 : 60_000),
    staleTime: 5000,
  });
}

/**
 * What changed in the requests since the last look: the account's own that became playable, and others' newly waiting
 * for an admin's answer (only an admin's list holds others'). Nothing counts until there was a list to compare with, so
 * opening the app with albums already in doesn't announce them; after that, a request first seen already there does.
 */
export function requestChanges(
  previous: ReadonlyMap<string, Pick<AlbumRequest, 'availability' | 'approval'>> | undefined,
  requests: AlbumRequest[],
): { landed: AlbumRequest[]; waiting: AlbumRequest[] } {
  if (!previous) return { landed: [], waiting: [] };
  return {
    // The landed refresh the library whoever asked; `mine` is missing from servers that predate it.
    landed: requests.filter((r) => r.availability.state === 'available' && previous.get(r.mbid)?.availability.state !== 'available'),
    waiting: requests.filter((r) => r.approval === 'waiting' && r.mine === false && previous.get(r.mbid)?.approval !== 'waiting'),
  };
}

/** "Sam asked for “Heligoland”", "2 albums are waiting for your approval". */
export function waitingMessage(waiting: AlbumRequest[]): string | undefined {
  if (!waiting.length) return undefined;
  if (waiting.length > 1) return `${waiting.length} albums are waiting for your approval`;
  const [request] = waiting as [AlbumRequest];
  const who = request.askedBy?.[0];
  return who ? `${who} asked for “${request.title}”` : `“${request.title}” is waiting for your approval`;
}

/**
 * When a request becomes playable: refresh the library, and tell whoever asked. When one starts waiting for an admin's
 * answer: tell the admin. Mounted once (AppShell), so the toasts and the refresh happen once however many places show
 * requests.
 */
export function useWatchRequests() {
  const client = useQueryClient();
  const query = useRequests();
  const previous = useRef<Map<string, AlbumRequest>>(undefined);
  useEffect(() => {
    if (!query.data) return;
    const { landed, waiting } = requestChanges(previous.current, query.data);
    previous.current = new Map(query.data.map((r) => [r.mbid, r]));
    if (landed.length) {
      for (const key of [...LIBRARY_KEYS, 'health']) void client.invalidateQueries({ queryKey: [key] });
      const yours = landed.filter((r) => r.mine !== false);
      if (yours.length) toast(yours.length === 1 ? `“${yours[0]!.title}” is ready to play` : `${yours.length} albums are ready to play`);
    }
    const asked = waitingMessage(waiting);
    if (asked) toast(asked);
  }, [query.data, client]);
}

export const activeRequestCount = (requests: AlbumRequest[] | undefined) =>
  requests?.filter((r) => ACTIVE.includes(r.availability.state)).length ?? 0;

/**
 * What the badge on Requests counts: the account's own requests that arrived (or were declined) since it last looked, and
 * for an admin the requests waiting for their answer (a member's list never holds another's).
 */
export const requestNewsCount = (requests: AlbumRequest[] | undefined) =>
  requests?.filter((r) => r.unseen || (r.approval === 'waiting' && r.mine === false)).length ?? 0;

/** The badge on Requests (the sidebar's, the phone's Library tab and Library's row). */
export const useRequestNews = () => requestNewsCount(useRequests().data);

/**
 * Requests open on screen: what's news there has been seen, so it leaves the badge. Returns the ones that were news when
 * the page saw them, to mark as new for as long as it's open.
 */
export function useSeeRequests(requests: AlbumRequest[] | undefined): ReadonlySet<string> {
  const client = useQueryClient();
  const [fresh, setFresh] = useState<ReadonlySet<string>>(() => new Set());
  // Once for each set of news: a list asked for again while the mark is on its way still has it.
  const unseen = requests?.filter((r) => r.unseen).map((r) => r.mbid).join(' ') ?? '';
  useEffect(() => {
    if (!unseen) return;
    const mbids = unseen.split(' ');
    setFresh((kept) => new Set([...kept, ...mbids]));
    // A server that can't say what was seen keeps the badge: nothing to tell anyone.
    void api
      .markRequestsSeen(mbids)
      .then(() => client.invalidateQueries({ queryKey: ['requests'] }))
      .catch(() => {});
  }, [unseen, client]);
  return fresh;
}

/** A save-only wishlist never sends the album to the library manager, even when it is connected. */
export function useWishlist() {
  const { data: health, isPending: loadingHealth } = useHealth();
  const { data: me, isPending: loadingMe } = useMe();
  const saveOnly = !!health?.wishlistOnly || me?.requestAccess === 'wishlist';
  const description = saveOnly
    ? 'Playarr saves albums on this server without starting a search or asking for approval.'
    : me?.requestAccess === 'ask'
      ? 'An admin must approve each addition before the library manager can search for it.'
      : 'Adding an album sends it to the library manager, which may search for it now or on its own schedule.';
  return { health, me, pending: loadingHealth || loadingMe, enabled: health?.requests === true, saveOnly, description };
}

export function useRequestAlbum() {
  const client = useQueryClient();
  return useMutation({
    // Capture the action at button press. A queued save must keep using the private endpoint.
    mutationFn: ({ ref, saveOnly }: { ref: AlbumRef; saveOnly: boolean }) => saveOnly ? api.saveWish(ref) : api.requestAlbum(ref),
    onSuccess: (req) => {
      const added = `Added “${req.title}” to your wishlist`;
      if (req.wishlistOnly) toast(added);
      else if (req.approval === 'waiting') toast(`${added}. Waiting for admin approval`);
      else if (req.availability.state === 'searching') toast(`${added}. The library manager is searching for it`);
      else toast(`${added}. Sent to the library manager`);
      void client.invalidateQueries({ queryKey: ['requests'] });
      // A private save only changes the list. Don’t repeat the discovery search.
      if (req.wishlistOnly) return;
      void client.invalidateQueries({ queryKey: ['discover'] });
      void client.invalidateQueries({ queryKey: ['discover-artist'] });
      void client.invalidateQueries({ queryKey: ['recommendations'] });
    },
    onError: (err) => toast((err as Error).message, 'error'),
  });
}

/** An admin's answer to a request waiting for approval: yes sends it to the library manager, no tells whoever asked. */
export function useAnswerRequest() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ mbid, yes }: { mbid: string; yes: boolean }) => (yes ? api.approveRequest(mbid) : api.declineRequest(mbid)),
    onSuccess: (req, { yes }) => {
      toast(
        !yes
          ? `Declined “${req.title}”`
          : req.availability.state === 'searching'
            ? `Approved “${req.title}”. The library manager is searching for it`
            : `Approved “${req.title}”. Sent to the library manager`,
      );
      void client.invalidateQueries({ queryKey: ['requests'] });
      if (yes) {
        void client.invalidateQueries({ queryKey: ['discover'] });
        void client.invalidateQueries({ queryKey: ['discover-artist'] });
      }
    },
    onError: (err) => toast((err as Error).message, 'error'),
  });
}

/** `enabled` false: whatever is known already, without asking. */
export const useFavorites = (enabled = true) => useQuery({ queryKey: ['favorites'], queryFn: api.favorites, staleTime: 60_000, enabled });

export const useIsFavorite = (recordingId: string | undefined) =>
  useQuery({
    queryKey: ['favorites'],
    queryFn: api.favorites,
    staleTime: 60_000,
    select: (favs) => !!recordingId && favs.some((f) => f.recordingId === recordingId),
  }).data ?? false;

/**
 * When each song un-hearted since the page opened had first been favorited: hearted again (or with Undo), it goes back
 * where it was in Favorites, newest first, rather than to the top.
 */
const unhearted = new Map<string, string>();

/** Add/remove a favorite with an optimistic update, so the heart responds instantly. */
export function useToggleFavorite() {
  const client = useQueryClient();
  return useMutation({
    // After onMutate: a song hearted again sends the time it was first favorited.
    mutationFn: ({ track, favorite }: { track: Track; favorite: boolean }) =>
      favorite ? api.addFavorite(track.recordingId, unhearted.get(track.recordingId)) : api.removeFavorite(track.recordingId),
    onMutate: async ({ track, favorite }) => {
      await client.cancelQueries({ queryKey: ['favorites'] });
      const previous = client.getQueryData<FavoriteTrack[]>(['favorites']);
      const since = previous?.find((t) => t.recordingId === track.recordingId)?.favoritedAt;
      if (!favorite && since) unhearted.set(track.recordingId, since);
      const favoritedAt = favorite ? (unhearted.get(track.recordingId) ?? new Date().toISOString()) : undefined;
      client.setQueryData<FavoriteTrack[]>(['favorites'], (old = []) => {
        const rest = old.filter((t) => t.recordingId !== track.recordingId);
        if (!favoritedAt) return rest;
        return [{ ...track, favoritedAt }, ...rest].sort((a, b) => b.favoritedAt.localeCompare(a.favoritedAt));
      });
      return { previous };
    },
    onSuccess: (_data, { track, favorite }) => {
      if (favorite) unhearted.delete(track.recordingId);
    },
    onError: (err, _vars, ctx) => {
      client.setQueryData(['favorites'], ctx?.previous);
      toast(`Couldn’t update Favorites: ${(err as Error).message}`, 'error');
    },
    onSettled: () => client.invalidateQueries({ queryKey: ['favorites'] }),
  });
}

/** The songs "Songs like these" starts from: a playlist's, or the account's favorites. */
export type RecommendationSource = { kind: 'playlist'; id: number } | { kind: 'favorites' };

/** ListenBrainz "songs like these"; `variant` > 0 is a reshuffled mix. Slow-moving, so cache generously. */
export const useRecommendations = (source: RecommendationSource, variant: number, enabled: boolean) =>
  useQuery({
    queryKey: ['recommendations', source.kind === 'playlist' ? source.id : 'favorites', variant],
    queryFn: () => (source.kind === 'playlist' ? api.playlistRecommendations(source.id, variant) : api.favoriteRecommendations(variant)),
    enabled,
    staleTime: 10 * 60_000,
    placeholderData: keepPreviousData,
  });

/** While the server is still listening to new songs, poll so the generated covers refine. */
const COVER_POLL_MS = 4000;

export const usePlaylists = () =>
  useQuery({
    queryKey: ['playlists'],
    queryFn: api.playlists,
    staleTime: 60_000,
    refetchInterval: (q) => (q.state.data?.some((p) => p.cover.pending) ? COVER_POLL_MS : false),
  });

export const playlistQuery = (id: number) => queryOptions({ queryKey: ['playlist', id], queryFn: () => api.playlist(id) });
export const usePlaylist = (id: number) =>
  useQuery({
    ...playlistQuery(id),
    enabled: Number.isFinite(id),
    refetchInterval: (q) => (q.state.data?.cover.pending ? COVER_POLL_MS : false),
  });

/** A song by its title in quotes, or how many: "“Teardrop”", "11 songs". */
const songsNamed = (tracks: Track[]) => (tracks.length === 1 ? `“${tracks[0]!.title}”` : `${tracks.length} songs`);

/**
 * For Add to playlist's ticks: how many of these songs each playlist the account can add to already holds, by playlist
 * id (those holding none are left out). Asked afresh each time the picker opens; while it's closing (`open` false) it
 * keeps what it has without asking again.
 */
export const usePlaylistsHolding = (recordingIds: string[], open = true) =>
  useQuery({
    queryKey: ['playlists-holding', [...new Set(recordingIds)].sort()],
    queryFn: () => api.playlistsHolding(recordingIds),
    enabled: open && recordingIds.length > 0,
    staleTime: 0,
  });

/** Playlist mutations: each returns the updated playlist, which refreshes both caches. */
export function usePlaylistMutations() {
  const client = useQueryClient();
  const settle = (p: PlaylistDetail) => {
    client.setQueryData(['playlist', p.id], p);
    void client.invalidateQueries({ queryKey: ['playlists'] });
    void client.invalidateQueries({ queryKey: ['playlists-holding'] });
  };
  const onError = (err: Error) => toast(err.message, 'error');

  return {
    create: useMutation({
      mutationFn: api.createPlaylist,
      onSuccess: (p) => {
        settle(p);
        toast(p.trackCount ? `Created “${p.name}” with ${p.trackCount} ${p.trackCount === 1 ? 'song' : 'songs'}` : `Created “${p.name}”`);
      },
      onError,
    }),
    add: useMutation({
      mutationFn: ({ id, tracks }: { id: number; tracks: Track[] }) => api.addToPlaylist(id, tracks.map((t) => t.recordingId)),
      onSuccess: (p, { tracks }) => {
        settle(p);
        toast(`Added ${songsNamed(tracks)} to “${p.name}”`);
      },
      onError,
    }),
    /** The picker's Add: the songs go to every playlist chosen, with one toast for those that took them and one for any that didn't. */
    addToMany: useMutation({
      mutationFn: ({ ids, tracks }: { ids: number[]; tracks: Track[] }) =>
        Promise.allSettled(ids.map((id) => api.addToPlaylist(id, tracks.map((t) => t.recordingId)))),
      onSuccess: (results, { tracks }) => {
        const added = results.flatMap((r) => (r.status === 'fulfilled' ? [r.value] : []));
        const failed = results.flatMap((r) => (r.status === 'rejected' ? [r.reason as Error] : []));
        added.forEach(settle);
        const names = added.length > 2 ? `${added.length} playlists` : added.map((p) => `“${p.name}”`).join(' and ');
        if (added.length) toast(`Added ${songsNamed(tracks)} to ${names}`);
        if (failed.length) toast(failed.length === 1 ? failed[0]!.message : `Couldn’t add to ${failed.length} playlists: ${failed[0]!.message}`, 'error');
      },
      onError,
    }),
    setCover: useMutation({
      mutationFn: ({ id, layout, variant }: { id: number; layout: CoverLayout; variant: number }) => api.setPlaylistCover(id, layout, variant),
      onSuccess: settle,
      onError,
    }),
    update: useMutation({
      mutationFn: ({ id, ...patch }: { id: number } & Parameters<typeof api.updatePlaylist>[1]) => api.updatePlaylist(id, patch),
      onSuccess: settle,
      onError,
    }),
    /** Remove from playlist: gone from the list at once (back if the server says no); the page offers Undo. */
    remove: useMutation({
      mutationFn: ({ id, itemId }: { id: number; itemId: number }) => api.removeFromPlaylist(id, itemId),
      onMutate: async ({ id, itemId }) => {
        await client.cancelQueries({ queryKey: ['playlist', id] });
        const previous = client.getQueryData<PlaylistDetail>(['playlist', id]);
        if (previous) client.setQueryData(['playlist', id], { ...previous, items: previous.items.filter((i) => i.itemId !== itemId) });
        return { previous };
      },
      onSuccess: settle,
      onError: (err: Error, { id }, ctx) => {
        if (ctx?.previous) client.setQueryData(['playlist', id], ctx.previous);
        onError(err);
      },
    }),
    reorder: useMutation({
      mutationFn: ({ id, itemIds }: { id: number; itemIds: number[] }) => api.reorderPlaylist(id, itemIds),
      // Optimistic: the list already moved under the user's finger.
      onMutate: ({ id, itemIds }) => {
        const previous = client.getQueryData<PlaylistDetail>(['playlist', id]);
        if (previous) {
          const byId = new Map(previous.items.map((i) => [i.itemId, i]));
          client.setQueryData(['playlist', id], { ...previous, items: itemIds.map((i) => byId.get(i)!).filter(Boolean) });
        }
        return { previous };
      },
      onSuccess: settle,
      onError: (err: Error, { id }, ctx) => {
        if (ctx?.previous) client.setQueryData(['playlist', id], ctx.previous);
        onError(err);
      },
    }),
    destroy: useMutation({
      mutationFn: (id: number) => api.deletePlaylist(id),
      onSuccess: (_r, id) => {
        client.removeQueries({ queryKey: ['playlist', id] });
        void client.invalidateQueries({ queryKey: ['playlists'] });
      },
      onError,
    }),
  };
}

/** A playlist the server changed: its page and the lists that show it. */
function playlistChanged(p: PlaylistDetail) {
  queryClient.setQueryData(['playlist', p.id], p);
  void queryClient.invalidateQueries({ queryKey: ['playlists'] });
  void queryClient.invalidateQueries({ queryKey: ['playlists-holding'] });
}

/**
 * Undo for Remove from playlist: the song goes back where it was, after the item that came before it (or at its old
 * place, if that one's gone too). The server adds songs at the end, so it's added, then moved. Plain functions rather
 * than hooks: an Undo may come after its page has closed.
 */
export async function restorePlaylistItem(id: number, recordingId: string, { after, index }: { after?: number; index: number }) {
  try {
    const added = await api.addToPlaylist(id, [recordingId]);
    const ids = added.items.map((i) => i.itemId);
    const back = ids.pop()!;
    const at = after === undefined ? 0 : ids.indexOf(after) + 1 || Math.min(index, ids.length);
    ids.splice(at, 0, back);
    playlistChanged(at === ids.length - 1 ? added : await api.reorderPlaylist(id, ids));
  } catch (err) {
    toast((err as Error).message, 'error');
  }
}

/**
 * Share a playlist with everyone on the server, or stop: Stop sharing's Undo, which lets everyone add songs again when
 * they could (`collaborative`), as stopping sharing stopped that too.
 */
export async function setPlaylistShared(id: number, shared: boolean, collaborative?: boolean) {
  try {
    playlistChanged(await api.updatePlaylist(id, collaborative ? { shared, collaborative } : { shared }));
  } catch (err) {
    toast((err as Error).message, 'error');
  }
}

/** Sources for Settings. Polls while they sync, and refreshes everything once a sync finishes. */
export function useSources() {
  const client = useQueryClient();
  const query = useQuery({
    queryKey: ['sources'],
    queryFn: api.sources,
    refetchInterval: (q) => (q.state.data?.sources.some((s) => s.syncing || s.matching > 0) ? 2000 : 30_000),
  });
  const syncing = !!query.data?.sources.some((s) => s.syncing);
  const wasSyncing = useRef(false);
  useEffect(() => {
    if (wasSyncing.current && !syncing) void client.invalidateQueries();
    wasSyncing.current = syncing;
  }, [syncing, client]);
  return query;
}

/** Folders to choose from: on this server, or over a (possibly unsaved) SSH, SFTP or SMB connection. */
export const useFolderListing = (req: FolderBrowseRequest, enabled = true) =>
  useQuery({
    // The password itself stays out of the cache key.
    queryKey: ['folders', req.path ?? '', req.id ?? null, req.connection ? { ...req.connection, password: !!req.connection.password } : null],
    queryFn: () => api.browseFolders(req),
    enabled,
    retry: false,
  });

/** Which folder locations this server can reach: SMB shares need rclone on the server. */
export const useFolderAccess = () => useQuery({ queryKey: ['folder-access'], queryFn: api.folderAccess, staleTime: 5 * 60_000 });

/** The server decides whether this account can add albums, including save-only access. */
export function useRequestsEnabled() {
  const { data } = useHealth();
  return data === undefined || data.requests;
}

/** Settings → Requests. Outside the home network the server answers 403: no point retrying. */
export const useRequestSettings = () =>
  useQuery({
    queryKey: ['request-settings'],
    queryFn: api.requestSettings,
    retry: (count, err) => !(err instanceof ApiError && err.status === 403) && count < 2,
  });

/** Saves a change at once, showing it before the server answers. */
export function useSaveRequestSettings() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (patch: RequestSettingsPatch) => api.saveRequestSettings(patch),
    onMutate: async (patch) => {
      await client.cancelQueries({ queryKey: ['request-settings'] });
      const previous = client.getQueryData<RequestSettingsInfo>(['request-settings']);
      if (previous) {
        const next: RequestSettingsInfo = { ...previous };
        for (const [key, value] of Object.entries(patch)) {
          if (value === null) delete next[key as keyof RequestSettingsPatch];
          else if (value !== undefined) Object.assign(next, { [key]: value });
        }
        client.setQueryData(['request-settings'], next);
      }
      return { previous };
    },
    onSuccess: (data) => client.setQueryData(['request-settings'], data),
    onError: (err: Error, _patch, ctx) => {
      if (ctx?.previous) client.setQueryData(['request-settings'], ctx.previous);
      void client.invalidateQueries({ queryKey: ['request-settings'] });
      toast(`Couldn’t save: ${err.message}`, 'error');
    },
    // Request buttons follow health.requests.
    onSettled: () => void client.invalidateQueries({ queryKey: ['health'] }),
  });
}

/** Settings → Updates: polled every 5 s while a check is waiting or running, every minute otherwise. */
export const useUpdates = () =>
  useQuery({
    queryKey: ['updates'],
    queryFn: api.updates,
    retry: (count, err) => !(err instanceof ApiError && err.status === 403) && count < 2,
    refetchInterval: (query) => {
      const data = query.state.data;
      return data && (data.requested || data.status?.state === 'checking') ? 5_000 : 60_000;
    },
  });

/** Turns automatic updates on or off, or changes how often or the channel; shown at once. */
export function useSaveUpdates() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (patch: Partial<UpdateSettings>) => api.saveUpdates(patch),
    onMutate: async (patch) => {
      await client.cancelQueries({ queryKey: ['updates'] });
      const previous = client.getQueryData<UpdateInfo>(['updates']);
      if (previous) client.setQueryData<UpdateInfo>(['updates'], { ...previous, ...patch });
      return { previous };
    },
    onSuccess: (data) => client.setQueryData(['updates'], data),
    onError: (err: Error, _patch, ctx) => {
      if (ctx?.previous) client.setQueryData(['updates'], ctx.previous);
      void client.invalidateQueries({ queryKey: ['updates'] });
      toast(`Couldn’t save: ${err.message}`, 'error');
    },
  });
}

/** Check now: the updater picks it up within half a minute. */
export function useCheckForUpdates() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: api.checkForUpdates,
    onSuccess: (data) => client.setQueryData(['updates'], data),
    onError: (err: Error) => toast(`Couldn’t check for updates: ${err.message}`, 'error'),
  });
}

export function useSourceActions() {
  const client = useQueryClient();
  const changed = () => {
    void client.invalidateQueries({ queryKey: ['sources'] });
    void client.invalidateQueries({ queryKey: ['health'] });
  };
  const fail = (err: Error) => toast(err.message, 'error');
  return {
    add: useMutation({ mutationFn: api.addSource, onSuccess: changed, onError: fail }),
    update: useMutation({
      mutationFn: ({ id, input }: { id: number; input: SourceInput }) => api.updateSource(id, input),
      onSuccess: changed,
      onError: fail,
    }),
    remove: useMutation({
      mutationFn: api.removeSource,
      onSuccess: () => void client.invalidateQueries(), // its songs leave every list
      onError: fail,
    }),
    reorder: useMutation({
      mutationFn: api.reorderSources,
      onSuccess: (data) => client.setQueryData(['sources'], data),
      onError: (err: Error) => {
        fail(err);
        changed();
      },
    }),
    rescan: useMutation({ mutationFn: api.rescanSource, onSuccess: changed, onError: fail }),
    rematch: useMutation({ mutationFn: api.rematchSource, onSuccess: changed, onError: fail }),
  };
}

/** A folder source's albums waiting for review (doubtful matches). */
/** Everything about one song (track menu → Show metadata). Always fresh: files and matches change. */
/** A song's words; fetched once per song and visit. */
export const useLyrics = (trackId: number, enabled = true) =>
  useQuery({ queryKey: ['lyrics', trackId], queryFn: () => api.lyrics(trackId), enabled, staleTime: Infinity, retry: 1 });

/**
 * The mix maps (tempo, key, energy) of these songs, by recording id. A song not measured yet is
 * missing and gets measured on the server meanwhile, so it's asked for again a minute later (a few
 * times: a server that can't analyze audio never has them).
 */
export const useMixMaps = (recordingIds: string[], enabled = true) => useQuery(mixMapsQuery(recordingIds, enabled));

/**
 * One song's mix map (its beat, its energy), once it's measured. The next song's is asked for ahead (AppShell's
 * FollowTheSong), so the accent, the now-playing bars and Now Playing's glow find it at once when it plays. `enabled`
 * false only reads what's here.
 */
export function useSongMap(track: Pick<Track, 'recordingId'> | undefined, enabled = true): MixMapEntry | undefined {
  const id = track?.recordingId;
  return useMixMaps(id ? [id] : [], enabled && !!id).data?.[id ?? ''];
}

export const mixMapsQuery = (recordingIds: string[], enabled = true) =>
  queryOptions({
    queryKey: ['mix-maps', ...recordingIds],
    queryFn: () => api.mixMaps(recordingIds),
    enabled: enabled && recordingIds.length > 0,
    staleTime: 60_000,
    // Songs not measured yet, or measured by an older version (the server measures those again, ahead of
    // the rest): asked again until they're current, a few times.
    refetchInterval: (q) =>
      q.state.data && q.state.dataUpdateCount < MIX_MAP_POLLS && recordingIds.some((id) => (q.state.data![id]?.version ?? 0) < MIX_MAP_VERSION)
        ? MIX_MAP_POLL_MS
        : false,
  });

/** How often, and how many times, songs whose mix map isn't current are asked for again. */
const MIX_MAP_POLL_MS = 30_000;
const MIX_MAP_POLLS = 10;

/** The server answers mix maps for at most this many songs at a time. */
const MIX_MAPS_PER_REQUEST = 50;

/**
 * Each song's measured tempo in BPM, by recording id, for song lists to show next to the length.
 * From the songs' mix maps, asked for 50 songs at a time; a song not measured yet (or without a
 * beat) is left out.
 */
export function useTempos(tracks: readonly (Track | undefined)[]): Record<string, number> {
  const key = [...new Set(tracks.flatMap((t) => (t ? [t.recordingId] : [])))].join('\n');
  const queries = useMemo(() => {
    const ids = key ? key.split('\n') : [];
    const batches: string[][] = [];
    for (let i = 0; i < ids.length; i += MIX_MAPS_PER_REQUEST) batches.push(ids.slice(i, i + MIX_MAPS_PER_REQUEST));
    return batches.map((batch) => mixMapsQuery(batch));
  }, [key]);
  return useQueries({ queries, combine: temposOf });
}

/**
 * The tempos in mix-map answers. Kept outside the hook and a plain object: useQueries then reuses the
 * last result while the answers are the same, rather than handing every render a new one.
 */
function temposOf(results: { data?: Record<string, MixMap> }[]): Record<string, number> {
  const tempos: Record<string, number> = {};
  for (const { data } of results) for (const [id, map] of Object.entries(data ?? {})) if (map.bpm > 0) tempos[id] = map.bpm;
  return tempos;
}

export const useTrackMetadata = (id: number | null) =>
  useQuery({ queryKey: ['track-metadata', id], queryFn: () => api.trackMetadata(id!), enabled: id !== null, staleTime: 0 });

/**
 * Show metadata → Match again: a folder file is matched on MusicBrainz again (and the library rebuilt);
 * a managed file's artist is refreshed in the library manager. Everything showing songs may change, so refresh it all.
 */
export function useRematchFile() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (fileId: number) => api.rematchFile(fileId),
    onSuccess: () => void client.invalidateQueries(),
  });
}

/** How many times to ask again while MusicBrainz details are still coming (every 2 s: about a minute). */
const REVIEW_DETAIL_POLLS = 30;

export const useReview = (id: number | null) =>
  useQuery({
    queryKey: ['review', id],
    queryFn: () => api.review(id!),
    enabled: id !== null,
    // The server fetches edition details in the background for the album on screen and the next one.
    refetchInterval: (q) =>
      q.state.dataUpdateCount < REVIEW_DETAIL_POLLS && q.state.data?.slice(0, 2).some((g) => g.candidates.some((c) => !c.detailed))
        ? 2000
        : false,
  });

/**
 * Review actions. Choosing an album or leaving it unmatched takes the album off the list at once (and
 * puts it back if saving fails); a search keeps its pending state until the new candidates are in.
 */
export function useReviewAction(id: number) {
  const client = useQueryClient();
  const key = ['review', id];
  return useMutation({
    mutationKey: ['review-action', id],
    mutationFn: (action: ReviewAction) => api.reviewAction(id, action),
    onMutate: async (action) => {
      if (action.search) return {};
      await client.cancelQueries({ queryKey: key });
      const previous = client.getQueryData<ReviewGroup[]>(key);
      client.setQueryData<ReviewGroup[]>(key, (groups) => groups?.filter((g) => g.groupKey !== action.groupKey));
      return { previous };
    },
    onError: (_err, _action, context) => {
      if (context?.previous) client.setQueryData(key, context.previous);
    },
    onSuccess: async (_data, action) => {
      void client.invalidateQueries({ queryKey: ['sources'] });
      if (action.search) await client.invalidateQueries({ queryKey: key });
      else void client.invalidateQueries({ queryKey: key });
    },
  });
}

/** A folder source's proposed moves into Artist/Album/NN Title (Settings → Sources → Organize files). */
export const useOrganizePlan = (id: number | null) =>
  useQuery({ queryKey: ['organize', id], queryFn: () => api.organizePlan(id!), enabled: id !== null, staleTime: 0 });

export function useOrganizeActions(id: number) {
  const client = useQueryClient();
  const done = () => void client.invalidateQueries(); // paths and covers changed everywhere
  return {
    apply: useMutation({
      mutationFn: (moves: string[]) => api.organize(id, moves),
      onSuccess: (r) => {
        toast(`Moved ${plural(r.moved, 'file')}${r.skipped.length ? `; ${r.skipped.length} skipped` : ''}`);
        done();
      },
      onError: (err: Error) => toast(err.message, 'error'),
    }),
    undo: useMutation({
      mutationFn: (batchId: number) => api.undoOrganize(id, batchId),
      onSuccess: (r) => {
        toast(`Put ${plural(r.restored, 'file')} back`);
        done();
      },
      onError: (err: Error) => toast(err.message, 'error'),
    }),
  };
}

export const useMatching = () => useQuery({ queryKey: ['matching'], queryFn: api.matching });

export function useSaveMatching() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: api.saveMatching,
    onSuccess: (data) => client.setQueryData(['matching'], data),
    onError: (err: Error) => toast(err.message, 'error'),
  });
}

// ── Made for you ────────────────────────────────────────────────────────────

/**
 * When to look at mixes again: just after the soonest is due, then every 15 s for a little while
 * (the server serves the old ones while it makes the new ones in the background).
 */
function mixRecheck(dueTimes: number[]): number {
  const due = Math.min(...dueTimes);
  if (!Number.isFinite(due)) return 60_000;
  const wait = due - Date.now() + 5_000;
  return wait > 0 ? wait : 15_000;
}

/** Jump back in: albums heard lately. */
export const useRecentAlbums = () => useQuery({ queryKey: ['recent-albums'], queryFn: api.recentAlbums, staleTime: 60_000 });

/** The generated mixes. Each changes on its own schedule (hour, day, week). */
export const useMixes = () =>
  useQuery({
    queryKey: ['mixes'],
    queryFn: api.mixes,
    staleTime: 30_000,
    refetchInterval: (q) => mixRecheck((q.state.data ?? []).map((m) => Date.parse(m.refreshesAt))),
    refetchOnWindowFocus: true,
  });

export const useMix = (key: string) =>
  useQuery({
    queryKey: ['mix', key],
    queryFn: () => api.mix(key),
    staleTime: 30_000,
    refetchInterval: (q) => mixRecheck(q.state.data ? [Date.parse(q.state.data.refreshesAt)] : []),
    refetchOnWindowFocus: true,
  });

/** "New mix": another draw for the same hour, day or week. */
export function useRegenerateMix(key: string) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: () => api.regenerateMix(key),
    onSuccess: (mix: MixDetail) => {
      client.setQueryData(['mix', key], mix);
      void client.invalidateQueries({ queryKey: ['mixes'] });
    },
    onError: (err: Error) => toast(`Couldn’t make a new mix: ${err.message}`, 'error'),
  });
}

/** Keep a mix as an ordinary playlist. */
export function useSaveMix(key: string) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: () => api.saveMix(key),
    onSuccess: (playlist: PlaylistDetail) => {
      void client.invalidateQueries({ queryKey: ['playlists'] });
      toast(`Saved as “${playlist.name}”`);
    },
    onError: (err: Error) => toast(`Couldn’t save the mix: ${err.message}`, 'error'),
  });
}

export const useMixSettings = () =>
  useQuery({
    queryKey: ['mix-settings'],
    queryFn: api.mixSettings,
    retry: (count, err) => !(err instanceof ApiError && err.status === 403) && count < 2,
  });

/** Saves a change at once, showing it before the server answers; the mixes are made again with it. */
export function useSaveMixSettings() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (patch: Partial<MixSettings>) => api.saveMixSettings(patch),
    onMutate: async (patch) => {
      await client.cancelQueries({ queryKey: ['mix-settings'] });
      const previous = client.getQueryData<MixSettingsInfo>(['mix-settings']);
      if (previous) {
        client.setQueryData<MixSettingsInfo>(['mix-settings'], {
          ...previous,
          ...patch,
          enabled: { ...previous.enabled, ...patch.enabled },
        });
      }
      return { previous };
    },
    onSuccess: (data, patch) => {
      client.setQueryData(['mix-settings'], data);
      void client.invalidateQueries({ queryKey: ['mixes'] });
      void client.invalidateQueries({ queryKey: ['mix'] });
      // Turned on, the library is queued for analysis: Settings → Analysis follows it.
      if (patch.analyzeLibrary !== undefined) void client.invalidateQueries({ queryKey: ['analysis-progress'] });
    },
    onError: (err: Error, _patch, ctx) => {
      if (ctx?.previous) client.setQueryData(['mix-settings'], ctx.previous);
      toast(`Couldn’t save: ${err.message}`, 'error');
    },
  });
}

export function useClearHistory() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: api.clearHistory,
    onSuccess: (data) => {
      client.setQueryData(['mix-settings'], data);
      void client.invalidateQueries({ queryKey: ['mixes'] });
      toast('Listening history cleared');
    },
    onError: (err: Error) => toast(`Couldn’t clear the history: ${err.message}`, 'error'),
  });
}

export const useListenBrainz = () =>
  useQuery({
    queryKey: ['listenbrainz'],
    queryFn: api.listenBrainz,
    // Shows plays going out while the panel is open.
    refetchInterval: 30_000,
    retry: (count, err) => !(err instanceof ApiError && err.status === 403) && count < 2,
  });

export const useLastFm = () =>
  useQuery({
    queryKey: ['lastfm'],
    queryFn: api.lastFm,
    // Shows plays going out while the panel is open.
    refetchInterval: 30_000,
    retry: (count, err) => !(err instanceof ApiError && err.status === 403) && count < 2,
  });

/** Set up, connect, pause, disconnect or send earlier plays to Last.fm: the panel shows what the server answers. */
export function useLastFmAction<T>(fn: (arg: T) => Promise<LastFmInfo>, done?: string) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: fn,
    onSuccess: (data) => {
      client.setQueryData(['lastfm'], data);
      if (done) toast(done);
    },
    onError: (err: Error) => toast(err.message, 'error'),
  });
}

/** Connect, pause, disconnect or send earlier plays: the panel shows what the server answers. */
export function useListenBrainzAction<T>(fn: (arg: T) => Promise<ListenBrainzInfo>, done?: string) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: fn,
    onSuccess: (data) => {
      client.setQueryData(['listenbrainz'], data);
      if (done) toast(done);
    },
    onError: (err: Error) => toast(err.message, 'error'),
  });
}

/** Your listening, for a period. */
export const useListeningStats = (range: StatsRange, enabled = true) =>
  useQuery({ queryKey: ['stats', range], queryFn: () => api.stats(range), enabled, staleTime: 5 * 60_000, placeholderData: (prev) => prev });

/** Which server this is, and whether it's set up (sign-in is on). */
export const useServerInfo = () => useQuery({ queryKey: ['server'], queryFn: api.server, staleTime: 60_000 });

/** Who listens on this device; an error (401) before setup or when signed out. */
export const useMe = () => useQuery({ queryKey: ['me'], queryFn: api.me, retry: false, staleTime: 5 * 60_000 });

/** Signed in as a member: the server's settings are shown, but only an admin may change them. */
export const useIsMember = () => useMe().data?.role === 'member';

/**
 * Whether an album's missing songs show (grayed in the list, "3 of 11" on its card): to an admin, who can fill them
 * in. A member sees what's here, and that there's more on request when they can ask for it (plan 4 §6).
 */
export const useShowsMissing = () => !useIsMember();

/** An admin has stopped this account from changing this device setting (Settings → Accounts). */
export const useLocked = (setting: DeviceSetting) => useMe().data?.locked?.includes(setting) ?? false;

/** Settings → Accounts, for admins. */
export const useAccountList = (enabled = true) => useQuery({ queryKey: ['accounts'], queryFn: api.accounts, enabled });

export const useAccountSessions = (id: number) => useQuery({ queryKey: ['sessions', id], queryFn: () => api.sessions(id) });

/** A change in Settings → Accounts: the lists show what the server answers. */
export function useAccountAction<T, R>(fn: (arg: T) => Promise<R>, onDone?: (result: R) => void) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (arg: T) => fn(arg),
    onSuccess: (result) => {
      for (const key of ['accounts', 'me', 'sessions']) void client.invalidateQueries({ queryKey: [key] });
      onDone?.(result);
    },
    onError: (err: Error) => toast(err.message, 'error'),
  });
}
