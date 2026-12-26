import type { FastifyReply, FastifyRequest } from 'fastify';
import type { LibraryView, SourceFilter } from '../library/library.ts';
import { isLocalRequest } from '../net.ts';
import type { Accounts } from './accounts.ts';

/** No accounts to go by: nobody has set up the server yet, or the routes run without accounts (tests). */
const byHomeNetwork = (req: FastifyRequest) => req.auth === undefined || req.auth?.setup === true;

/** Admins change settings, sources, analysis and accounts; before setup, anyone on the home network. */
export function isAdmin(req: FastifyRequest): boolean {
  if (byHomeNetwork(req)) return isLocalRequest(req);
  return req.auth?.account.role === 'admin';
}

/** Why a member is turned away: reads are something only an admin can see, the rest something only an admin can change. */
export const adminOnlyMessage = (req: Pick<FastifyRequest, 'method'>) => (req.method === 'GET' || req.method === 'HEAD' ? 'Only an admin can see this' : 'Only an admin can change this');

export async function requireAdmin(req: FastifyRequest, reply: FastifyReply) {
  if (isAdmin(req)) return;
  return reply.code(403).send({ error: byHomeNetwork(req) ? 'Settings can only be changed from your home network' : adminOnlyMessage(req) });
}

/** Your own settings (ListenBrainz, your history): yours once signed in; before setup, from the home network. */
export async function requireOwn(req: FastifyRequest, reply: FastifyReply) {
  if (byHomeNetwork(req) ? isLocalRequest(req) : !!req.auth) return;
  return reply.code(403).send({ error: 'Settings can only be changed from your home network' });
}

/** Claiming the owner account: only while no account has a password, and only from the home network. */
export function requireLocalSetup(accounts: Pick<Accounts, 'setupMode'>) {
  return async (req: FastifyRequest, reply: FastifyReply) => {
    if (!accounts.setupMode()) return reply.code(409).send({ error: 'This server is already set up: sign in instead' });
    if (!isLocalRequest(req)) return reply.code(403).send({ error: 'Setting up Playarr works from your home network' });
  };
}

/** The account a request is for: its own, the owner's in setup mode, 1 without accounts. */
export const accountId = (req: FastifyRequest): number => req.auth?.account.id ?? 1;

/** Requests need the account's right (Settings → Accounts); everyone had it before accounts. */
export function canRequest(req: FastifyRequest): boolean {
  if (req.auth === undefined) return true;
  if (!req.auth) return false;
  return req.auth.setup || req.auth.account.canRequest;
}

export async function requireCanRequest(req: FastifyRequest, reply: FastifyReply) {
  if (!canRequest(req)) return reply.code(403).send({ error: 'Your account can’t request albums' });
}

/** Only the signed-in account decides this. A client cannot opt out in its request body. */
export const wishlistOnly = (req: FastifyRequest): boolean => req.auth?.account.requestAccess === 'wishlist';

/** The account's requests wait for an admin to approve them (Settings → Accounts: "Asks an admin first"). */
export const requestsWaitForApproval = (req: FastifyRequest): boolean => !!req.auth && !req.auth.setup && req.auth.account.requestAccess === 'ask';

/**
 * Who sees every request rather than only those they asked for: admins, and everyone before setup (they're all the
 * owner then) or without accounts.
 */
export const seesEveryRequest = (req: FastifyRequest): boolean => byHomeNetwork(req) || req.auth?.account.role === 'admin';

/** The sources the request's account may hear, or null for all of them (and without accounts). */
export const sourcesOf = (req: FastifyRequest): readonly number[] | null => req.auth?.account.sources ?? null;

type Narrowable = { view?: (sources: SourceFilter) => LibraryView };

/**
 * The library as the request's account may see it: the library itself when it may hear every source,
 * otherwise the view of its sources. A library that can't be narrowed is refused rather than shown whole.
 */
export function libraryOf<L extends object>(library: L & Narrowable, req: FastifyRequest): L | LibraryView {
  const sources = sourcesOf(req);
  if (sources === null) return library;
  if (!library.view) throw new Error('This library can’t be narrowed to an account’s sources');
  return library.view(sources);
}

/** Those of these recordings the request's account may hear (all of them when it hears every source). */
export async function visibleRecordings(
  library: Pick<LibraryView, 'trackByRecording'> & Narrowable,
  req: FastifyRequest,
  ids: string[],
): Promise<string[]> {
  if (sourcesOf(req) === null) return ids;
  const view = libraryOf(library, req);
  const found = await Promise.all(ids.map((id) => view.trackByRecording(id)));
  return ids.filter((_, i) => found[i]);
}
