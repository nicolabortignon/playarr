import { Navigate, useLocation, type RouteObject } from 'react-router';
import { AppShell } from './components/AppShell';
import { AppError, PageError } from './components/PageError';
import { AlbumPage } from './pages/Album';
import { AlbumsPage } from './pages/Albums';
import { ArtistPage } from './pages/Artist';
import { ArtistsPage } from './pages/Artists';
import { FavoritesPage } from './pages/Favorites';
import { HomePage } from './pages/Home';
import { LibraryPage } from './pages/Library';
import { PlaylistsPage } from './pages/Playlists';
import { STATS_PATH } from './lib/links';

/** Your listening was a Settings panel: its old links (a period chosen, ?range=2025, included) open its own page. */
export function ListeningMoved() {
  const { search } = useLocation();
  return <Navigate to={`${STATS_PATH}${search}`} replace />;
}

/*
 * The pages inside the shell. The ones used every day load with the app. The rest (search, a playlist with its
 * cover editor, the queue, requests, discovery, settings) are fetched the first time they're opened, so phones
 * download and parse less before anything shows. The service worker keeps those files cached, so later opens are
 * instant.
 */
const pages: RouteObject[] = [
  { index: true, element: <HomePage /> },
  { path: 'search', lazy: () => import('./pages/Search').then((m) => ({ Component: m.SearchPage })) },
  { path: 'artists', element: <ArtistsPage /> },
  { path: 'artists/:id', element: <ArtistPage /> },
  { path: 'albums', element: <AlbumsPage /> },
  { path: 'albums/:id', element: <AlbumPage /> },
  { path: 'favorites', element: <FavoritesPage /> },
  { path: 'library', element: <LibraryPage /> },
  { path: 'playlists', element: <PlaylistsPage /> },
  { path: 'downloads', lazy: () => import('./pages/Downloads').then((m) => ({ Component: m.DownloadsPage })) },
  { path: 'stats', lazy: () => import('./pages/Stats').then((m) => ({ Component: m.StatsPage })) },
  { path: 'mixes', lazy: () => import('./pages/Mixes').then((m) => ({ Component: m.MixesPage })) },
  { path: 'mixes/:key', lazy: () => import('./pages/Mix').then((m) => ({ Component: m.MixPage })) },
  { path: 'playlists/:id', lazy: () => import('./pages/Playlist').then((m) => ({ Component: m.PlaylistPage })) },
  { path: 'queue', lazy: () => import('./pages/Queue').then((m) => ({ Component: m.QueuePage })) },
  { path: 'requests', element: <Navigate to="/wishlist" replace /> },
  { path: 'wishlist', lazy: () => import('./pages/Requests').then((m) => ({ Component: m.RequestsPage })) },
  { path: 'discover/artists/:mbid', lazy: () => import('./pages/DiscoverArtist').then((m) => ({ Component: m.DiscoverArtistPage })) },
  { path: 'discover/artist', lazy: () => import('./pages/FindArtist').then((m) => ({ Component: m.FindArtistPage })) },
  { path: 'link', lazy: () => import('./pages/Link').then((m) => ({ Component: m.LinkPage })) },
  { path: 'settings/requests', element: <Navigate to="/settings/wishlist" replace /> },
  { path: 'settings/listening', element: <ListeningMoved /> },
  { path: 'settings/:panel?', lazy: () => import('./pages/Settings').then((m) => ({ Component: m.SettingsPage })) },
  { path: '*', lazy: () => import('./pages/NotFound').then((m) => ({ Component: m.NotFoundPage })) },
];

export const routes: RouteObject[] = [
  // Signing in, choosing a password from a setup code, and claiming the server: pages of their own, without the player.
  { path: 'sign-in', lazy: () => import('./pages/SignIn').then((m) => ({ Component: m.SignInPage })), errorElement: <AppError /> },
  { path: 'redeem', lazy: () => import('./pages/SignIn').then((m) => ({ Component: m.RedeemPage })), errorElement: <AppError /> },
  { path: 'setup', lazy: () => import('./pages/SignIn').then((m) => ({ Component: m.SetupPage })), errorElement: <AppError /> },
  {
    element: <AppShell />,
    errorElement: <AppError />,
    // A page that fails shows its error in its place, inside the shell: the player bar and the music carry on.
    children: [{ errorElement: <PageError />, children: pages }],
  },
];
