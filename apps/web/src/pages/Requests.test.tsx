import type { Account, AlbumRequest, HealthStatus } from '@playarr/shared';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter } from 'react-router';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../lib/api';
import { useToasts } from '../lib/toast';
import { RequestsPage } from './Requests';

const NO_MANAGER: HealthStatus = { ok: true, media: { source: 'local', ok: true }, requests: false };
const WITH_MANAGER: HealthStatus = { ...NO_MANAGER, manager: { ok: true, version: '2.0' }, requests: true };
const ALEX: Account = { id: 1, username: 'alex', name: 'Alex', role: 'admin', canRequest: true, sources: null, hasPassword: true };
const SAM: Account = { id: 2, username: 'sam', name: 'Sam', role: 'member', canRequest: true, sources: null, hasPassword: true };
const OK_COMPUTER: AlbumRequest = {
  mbid: 'b1392450-e666-3926-a536-22c65f834433',
  title: 'OK Computer',
  artistName: 'Radiohead',
  requestedAt: '2026-11-05T10:00:00Z',
  availability: { state: 'available', albumId: 3 },
};

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  useToasts.setState({ toasts: [] });
});

function view({ health, me, requests = [] }: { health: HealthStatus; me: Account | Promise<Account>; requests?: AlbumRequest[] }) {
  vi.spyOn(api, 'health').mockResolvedValue(health);
  vi.spyOn(api, 'me').mockReturnValue(Promise.resolve(me));
  vi.spyOn(api, 'requests').mockResolvedValue(requests);
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <MemoryRouter>
        <RequestsPage />
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

describe('Wishlist', () => {
  it('shows an admin where to connect a library manager for searches', async () => {
    view({ health: NO_MANAGER, me: ALEX });
    expect(await screen.findByText('Connect a library manager for wishlist searches.')).toBeTruthy();
    expect(screen.getByRole('link', { name: 'Connect a library manager' }).getAttribute('href')).toBe('/settings/sources');
    // Nothing promises a Request button that isn't there.
    expect(screen.queryByText(/Adding an album sends/)).toBeNull();
    expect(screen.queryByText(/choose Add to wishlist/)).toBeNull();
  });

  it('tells anyone else that requests aren’t set up on this server, with nothing to press', async () => {
    view({ health: NO_MANAGER, me: SAM });
    expect(await screen.findByText('Wishlist searches aren’t set up.')).toBeTruthy();
    expect(screen.queryByRole('link')).toBeNull();
    expect(screen.queryByText('Connect a library manager for wishlist searches.')).toBeNull();
  });

  it('holds the page’s shape while it learns who’s asking, rather than showing nothing', async () => {
    let signedIn!: (account: Account) => void;
    view({ health: NO_MANAGER, me: new Promise<Account>((resolve) => (signedIn = resolve)) });
    // The list and the server's health have answered; the account hasn't.
    await act(() => new Promise((resolve) => setTimeout(resolve, 50)));
    expect(screen.getByLabelText('Loading wishlist')).toBeTruthy();
    act(() => signedIn(SAM));
    expect(await screen.findByText('Wishlist searches aren’t set up.')).toBeTruthy();
    expect(screen.queryByLabelText('Loading wishlist')).toBeNull();
  });

  it('says how to ask for an album where requests work', async () => {
    view({ health: WITH_MANAGER, me: SAM });
    expect(await screen.findByText('Your wishlist is empty.')).toBeTruthy();
    expect(screen.getByRole('link', { name: 'Search' }).getAttribute('href')).toBe('/search');
    expect(screen.getByText(/Adding an album sends it to the library manager/)).toBeTruthy();
  });

  it('lets a save-only member start a wishlist without a library manager', async () => {
    view({ health: { ...NO_MANAGER, requests: true, wishlistOnly: true }, me: { ...SAM, requestAccess: 'wishlist' } });
    expect(await screen.findByText('Your wishlist is empty.')).toBeTruthy();
    expect(screen.getByText(/without starting a search or asking for approval/)).toBeTruthy();
    expect(screen.getByRole('link', { name: 'Search' }).getAttribute('href')).toBe('/search');
    expect(screen.queryByText(/library manager/)).toBeNull();
  });

  it('allows removal of private saves without offering a retry or approval, even for an admin', async () => {
    const saved: AlbumRequest = { ...OK_COMPUTER, wishlistOnly: true, availability: { state: 'waiting' } };
    const remove = vi.spyOn(api, 'removeWish').mockResolvedValue();
    const managed = vi.spyOn(api, 'removeRequest');
    view({ health: { ...WITH_MANAGER, wishlistOnly: true }, me: { ...ALEX, requestAccess: 'wishlist' }, requests: [saved] });
    const action = await screen.findByRole('button', { name: 'Remove OK Computer from the wishlist' });
    expect(screen.getByText(/^Saved /)).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Try again|Approve|Decline|Add to wishlist/ })).toBeNull();
    fireEvent.click(action);
    act(() => useToasts.getState().dismiss(useToasts.getState().toasts[0]!.id));
    await waitFor(() => expect(remove).toHaveBeenCalledWith(saved.mbid));
    expect(managed).not.toHaveBeenCalled();
  });

  it('takes a request off the list at once; Undo brings it back, and the server forgets it only once the Undo has gone', async () => {
    const forget = vi.spyOn(api, 'removeRequest').mockResolvedValue();
    view({ health: WITH_MANAGER, me: ALEX, requests: [OK_COMPUTER] });
    const remove = () => fireEvent.click(screen.getByRole('button', { name: 'Remove OK Computer from the wishlist' }));
    await screen.findByRole('button', { name: 'Remove OK Computer from the wishlist' });

    remove();
    expect(screen.queryByRole('button', { name: 'Remove OK Computer from the wishlist' })).toBeNull();
    const [toast] = useToasts.getState().toasts;
    expect(toast!.message).toBe('Removed “OK Computer” from the wishlist');
    act(() => useToasts.getState().act(toast!.id));
    expect(await screen.findByRole('button', { name: 'Remove OK Computer from the wishlist' })).toBeTruthy();
    expect(forget).not.toHaveBeenCalled();

    // Again, and this time the Undo goes by.
    remove();
    act(() => useToasts.getState().dismiss(useToasts.getState().toasts[0]!.id));
    await waitFor(() => expect(forget).toHaveBeenCalledWith(OK_COMPUTER.mbid));
  });
});

describe('Requests that belong to whoever asked', () => {
  const HELIGOLAND: AlbumRequest = {
    mbid: '4d1d6f7b-1111-4222-8333-944455550001',
    title: 'Heligoland',
    artistName: 'Massive Attack',
    requestedAt: '2026-11-05T10:00:00Z',
    availability: { state: 'waiting', message: 'Waiting for approval' },
    approval: 'waiting',
  };

  it('puts Approve and Decline before an admin for what a member asked, saying who asked', async () => {
    const approve = vi.spyOn(api, 'approveRequest').mockResolvedValue({ ...HELIGOLAND, approval: undefined, availability: { state: 'searching' } });
    view({ health: WITH_MANAGER, me: ALEX, requests: [{ ...HELIGOLAND, mine: false, askedBy: ['Sam'] }, { ...OK_COMPUTER, mine: true, askedBy: [] }] });
    expect(await screen.findByText(/^Waiting for approval · added by Sam /)).toBeTruthy();
    // The admin's own, asked by nobody else, names nobody.
    expect(screen.getByText(/^Ready to play · added \d/)).toBeTruthy();
    expect(screen.getByText(/Review albums waiting for your approval first/)).toBeTruthy();
    // Answered, not made to vanish from Sam's list.
    expect(screen.queryByRole('button', { name: 'Remove Heligoland from the wishlist' })).toBeNull();
    expect(screen.getByRole('button', { name: 'Decline Heligoland' })).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Approve Heligoland' }));
    await waitFor(() => expect(approve).toHaveBeenCalledWith(HELIGOLAND.mbid));
    await waitFor(() => expect(useToasts.getState().toasts[0]?.message).toBe('Approved “Heligoland”. The library manager is searching for it'));
  });

  it('shows a member their request waiting as pending, and one an admin declined, to take off the list', async () => {
    vi.spyOn(api, 'markRequestsSeen').mockResolvedValue();
    const declined: AlbumRequest = {
      ...HELIGOLAND,
      mbid: '4d1d6f7b-1111-4222-8333-944455550002',
      title: '100th Window',
      approval: 'declined',
      availability: { state: 'failed', message: 'Declined by Alex' },
      mine: true,
      unseen: true,
    };
    view({ health: WITH_MANAGER, me: { ...SAM, requestAccess: 'ask' }, requests: [{ ...HELIGOLAND, mine: true, unseen: false }, declined] });
    expect(await screen.findByText('Pending')).toBeTruthy();
    expect(screen.getByText(/An admin must approve each addition/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Approve/ })).toBeNull();
    expect(screen.getByText(/^Declined by Alex · added /)).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Remove 100th Window from the wishlist' })).toBeTruthy();
  });

  it('marks what arrived or was declined since the last look as new, and tells the server it has been seen', async () => {
    const seen = vi.spyOn(api, 'markRequestsSeen').mockResolvedValue();
    const arrived: AlbumRequest = { ...OK_COMPUTER, mine: true, unseen: true };
    view({ health: WITH_MANAGER, me: SAM, requests: [arrived, { ...HELIGOLAND, mine: true, unseen: false }] });
    await waitFor(() => expect(seen).toHaveBeenCalledWith([OK_COMPUTER.mbid]));
    // Still marked while the page is open, though the server has been told.
    const row = screen.getByText('OK Computer').closest('li')!;
    expect(within(row).getByRole('img', { name: 'New' })).toBeTruthy();
    expect(within(screen.getByText('Heligoland').closest('li')!).queryByRole('img', { name: 'New' })).toBeNull();
  });
});
