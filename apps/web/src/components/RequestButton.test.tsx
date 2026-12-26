import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router';
import type { HealthStatus } from '@playarr/shared';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api } from '../lib/api';
import { RequestButton } from './Discover';

beforeEach(() => {
  // Requests are on, with Manager set up, and the account has asked for nothing.
  vi.spyOn(api, 'me').mockResolvedValue({ id: 2, username: 'sam', name: 'Sam', role: 'member', canRequest: true, sources: null, hasPassword: true });
  vi.spyOn(api, 'health').mockResolvedValue({ ok: true, requests: true, manager: { ok: true } } as unknown as HealthStatus);
  vi.spyOn(api, 'requests').mockResolvedValue([]);
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const album = { mbid: 'rg-1', artistName: 'Massive Attack', albumTitle: 'Mezzanine' };

type Availability = Parameters<typeof RequestButton>[0]['availability'];

/** The button as a page shows it, `client` holding what's been asked for. */
function buttonIn(client: QueryClient, availability: Availability, size?: 'small' | 'large') {
  return (
    <QueryClientProvider client={client}>
      <MemoryRouter>
        <RequestButton album={album} availability={availability} size={size} />
      </MemoryRouter>
    </QueryClientProvider>
  );
}

function renderButton(availability: Availability, size?: 'small' | 'large') {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return { client, ...render(buttonIn(client, availability, size)) };
}

describe('RequestButton', () => {
  it('offers the rest of an album that is only partly in the library', async () => {
    const request = vi.spyOn(api, 'requestAlbum').mockResolvedValue({
      mbid: 'rg-1',
      title: 'Mezzanine',
      artistName: 'Massive Attack',
      requestedAt: new Date().toISOString(),
      availability: { state: 'searching' },
    });
    renderButton({ state: 'partial', albumId: 5, have: 1, total: 12 });
    expect(screen.getByRole('button', { name: /1 of 12 songs in your library/ })).toBeTruthy();
    expect(screen.queryByText(/in library/i)).toBeNull();
    fireEvent.click(await screen.findByRole('button', { name: 'Add to wishlist' }));
    await waitFor(() => expect(request).toHaveBeenCalledWith(album));
  });

  it('waits for access and never retries a failed private save through the library manager', async () => {
    let loaded!: (status: HealthStatus) => void;
    vi.mocked(api.health).mockReturnValue(new Promise((resolve) => (loaded = resolve)));
    const save = vi.spyOn(api, 'saveWish').mockRejectedValue(new Error('Permissions changed'));
    const managed = vi.spyOn(api, 'requestAlbum');
    renderButton({ state: 'none' });
    expect(screen.queryByRole('button')).toBeNull();
    loaded({ ok: true, requests: true, wishlistOnly: true, media: { source: 'local', ok: true } });
    fireEvent.click(await screen.findByRole('button', { name: 'Add to wishlist' }));
    await waitFor(() => expect(save).toHaveBeenCalledWith(album));
    expect(await screen.findByRole('button', { name: 'Add to wishlist' })).toBeTruthy();
    expect(managed).not.toHaveBeenCalled();
  });

  it('still says In library for a complete album', () => {
    renderButton({ state: 'available', albumId: 5 });
    expect(screen.getByRole('button', { name: /in library/i })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Add to wishlist' })).toBeNull();
  });

  it('says In library without a way in for an album in a source the account doesn’t hear', () => {
    renderButton({ state: 'available', message: 'In a source this account doesn’t hear' });
    expect(screen.getByTitle('In a source this account doesn’t hear').textContent).toBe('In library');
    expect(screen.queryByRole('button')).toBeNull();
  });

  it('shows how a request is going as a status, not a button', () => {
    for (const [availability, status] of [
      [{ state: 'searching' }, 'Searching'],
      [{ state: 'downloading', progress: 0.42 }, '42%'],
      [{ state: 'importing' }, 'Importing'],
    ] as const) {
      renderButton(availability);
      expect(screen.getByText(status)).toBeTruthy();
      expect(screen.queryByRole('button')).toBeNull();
      cleanup();
    }
  });

  it('offers to try again when Manager found nothing or the request failed', async () => {
    const request = vi.spyOn(api, 'requestAlbum').mockReturnValue(new Promise(() => {}));
    renderButton({ state: 'failed', message: 'No release found' });
    const retry = await screen.findByRole('button', { name: 'Try again' });
    expect(retry.title).toBe('No release found');
    fireEvent.click(retry);
    await waitFor(() => expect(request).toHaveBeenCalledWith(album));
    // While it's asked for, it says so, and there's nothing to press twice.
    expect(await screen.findByText('Adding…')).toBeTruthy();
    expect(screen.queryByRole('button')).toBeNull();
    cleanup();
    renderButton({ state: 'waiting' });
    expect(await screen.findByRole('button', { name: 'Try again' })).toBeTruthy();
  });

  it('says Pending for an album the account asked for while an admin hasn’t answered, wherever it shows', async () => {
    const waiting = (mine: boolean) => [
      {
        mbid: 'rg-1',
        title: 'Mezzanine',
        artistName: 'Massive Attack',
        requestedAt: new Date().toISOString(),
        availability: { state: 'waiting' as const, message: 'Waiting for approval' },
        approval: 'waiting' as const,
        mine,
      },
    ];
    vi.spyOn(api, 'requests').mockResolvedValue(waiting(true));
    // Search knows nothing of it: to anyone else the album is still to be asked for.
    renderButton({ state: 'none' });
    expect(await screen.findByText('Pending')).toBeTruthy();
    expect(screen.queryByRole('button')).toBeNull();
    cleanup();
    // An admin sees someone else's waiting: asking for it too is theirs to do.
    vi.spyOn(api, 'requests').mockResolvedValue(waiting(false));
    renderButton({ state: 'none' });
    await waitFor(() => expect(api.requests).toHaveBeenCalled());
    expect(await screen.findByRole('button', { name: 'Add to wishlist' })).toBeTruthy();
    cleanup();
    // Arrived anyway (from a folder, say): it's in the library, whatever the request says.
    vi.spyOn(api, 'requests').mockResolvedValue(waiting(true));
    const { client, rerender } = renderButton({ state: 'none' });
    expect(await screen.findByText('Pending')).toBeTruthy();
    rerender(buttonIn(client, { state: 'available', albumId: 5 }));
    expect(screen.getByRole('button', { name: /in library/i })).toBeTruthy();
    expect(screen.queryByText('Pending')).toBeNull();
  });

  it('is a partial album’s own action in its row, pending while it’s asked for', async () => {
    vi.spyOn(api, 'requestAlbum').mockReturnValue(new Promise(() => {}));
    renderButton({ state: 'none' }, 'large');
    fireEvent.click(await screen.findByRole('button', { name: 'Add to wishlist' }));
    const pending = (await screen.findByRole('button', { name: 'Adding…' })) as HTMLButtonElement;
    expect(pending.disabled).toBe(true);
  });
});
