import { createHash } from 'node:crypto';
import type { DatabaseSync } from 'node:sqlite';
import type { AlbumRef, AlbumRequest } from '@playarr/shared';

/** A personal list. There is no shared request, approval, lookup or background work for a saved album. */
interface Wish {
  id: string;
  title: string;
  artist_name: string;
  requested_at: string;
}

/** Keep release-group ids for matching in Discover. An edition or just a name also works without a lookup. */
function wishId(ref: AlbumRef): string {
  if (ref.mbid) return ref.mbid.toLowerCase();
  if (ref.releaseMbid) return `wish-release-${ref.releaseMbid.toLowerCase()}`;
  const names = [ref.artistName, ref.albumTitle].map((s) => s.trim().replace(/\s+/g, ' ').normalize().toLowerCase());
  return `wish-${createHash('sha256').update(JSON.stringify(names)).digest('hex')}`;
}

function describe(row: Wish): AlbumRequest {
  return {
    mbid: row.id,
    title: row.title,
    artistName: row.artist_name,
    requestedAt: row.requested_at,
    availability: { state: 'waiting', message: 'Saved to wishlist' },
    mine: true,
    unseen: false,
    wishlistOnly: true,
  };
}

/** Retrying a save keeps the original date and position, even when the first answer was lost. */
export function saveWish(db: DatabaseSync, accountId: number, ref: AlbumRef): AlbumRequest {
  const id = wishId(ref);
  db.prepare(
    `INSERT INTO album_wishlist (account_id, id, title, artist_name, requested_at) VALUES (?, ?, ?, ?, ?)
     ON CONFLICT (account_id, id) DO NOTHING`,
  ).run(accountId, id, ref.albumTitle.trim(), ref.artistName.trim(), new Date().toISOString());
  return describe(db.prepare('SELECT * FROM album_wishlist WHERE account_id = ? AND id = ?').get(accountId, id) as unknown as Wish);
}

export function wishlist(db: DatabaseSync, accountId: number): AlbumRequest[] {
  const rows = db.prepare('SELECT * FROM album_wishlist WHERE account_id = ? ORDER BY requested_at DESC, rowid DESC').all(accountId);
  return (rows as unknown as Wish[]).map(describe);
}

export function removeWish(db: DatabaseSync, accountId: number, id: string) {
  db.prepare('DELETE FROM album_wishlist WHERE account_id = ? AND id = ?').run(accountId, id.toLowerCase());
}
