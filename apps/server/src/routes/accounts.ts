import type { CreatedAccount } from '@playarr/shared';
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { z } from 'zod';
import { AccountError, type Accounts } from '../accounts/accounts.ts';
import { keptCookie, originOf, sessionCookie } from '../accounts/auth.ts';
import { RateLimiter } from '../accounts/rateLimit.ts';
import { adminOnlyMessage, isAdmin, requireAdmin } from '../accounts/rights.ts';
import type { Sessions } from '../accounts/sessions.ts';
import type { SetupCodes } from '../accounts/setupCodes.ts';
import { handleAccountErrors, parseInput } from './auth.ts';

const accountInput = z.object({
  username: z.string().trim().min(1).max(64),
  name: z.string().trim().min(1).max(40),
  role: z.enum(['admin', 'member']),
  canRequest: z.boolean(),
  // Apps that predate it send canRequest alone (see Accounts.update).
  requestAccess: z.enum(['on', 'ask', 'wishlist', 'off']).optional(),
  sources: z.array(z.number().int().positive()).max(100).nullable(),
  locked: z.array(z.enum(['playback', 'appearance'])).max(2).optional(),
});
const accountPatch = accountInput.partial();
const deleteSelf = z.strictObject({ password: z.string().min(1).max(200), expectedAccountId: z.number().int().positive().optional() });

type Id = { Params: { id: string } };

/** Settings → Accounts: admins manage everyone; each account sees and signs out its own devices. */
export function accountRoutes(
  app: FastifyInstance,
  deps: { accounts: Accounts; sessions: Sessions; setupCodes: SetupCodes; /** PUBLIC_URL, for setup links. */ publicUrl?: string },
) {
  const { accounts, sessions, setupCodes } = deps;
  const confirmations = new RateLimiter();
  const origin = (req: FastifyRequest) => originOf(req, deps.publicUrl);
  // A code redeemed before the owner has a password would end setup mode and lock the owner out.
  const ownerFirst = async (_req: FastifyRequest, reply: FastifyReply) => {
    if (accounts.setupMode()) return reply.code(409).send({ error: 'Set up the owner’s account first (Settings → Accounts)' });
  };
  const self = (req: FastifyRequest, id: number) => !!req.auth?.session && req.auth.account.id === id;
  const known = (id: number) => {
    if (!accounts.get(id)) throw new AccountError('No such account', 404);
    return id;
  };

  app.get('/api/accounts', { onRequest: requireAdmin }, () => accounts.listed());

  app.post('/api/accounts', { onRequest: [requireAdmin, ownerFirst] }, (req, reply) =>
    handleAccountErrors(reply, () => {
      const account = accounts.create(parseInput(accountInput, req.body));
      return reply.code(201).send({ account, setup: setupCodes.issue(account.id, origin(req)) } satisfies CreatedAccount);
    }),
  );

  app.patch<Id>('/api/accounts/:id', (req, reply) =>
    handleAccountErrors(reply, () => {
      const id = Number(req.params.id);
      const patch = parseInput(accountPatch, req.body);
      const onlyName = Object.keys(patch).every((key) => key === 'name');
      if (!isAdmin(req) && !(self(req, id) && onlyName)) return reply.code(403).send({ error: adminOnlyMessage(req) });
      return accounts.update(id, patch);
    }),
  );

  // Only the current signed-in account, including members. A password is needed even with a valid session.
  app.post('/api/accounts/me/delete', (req, reply) =>
    handleAccountErrors(reply, async () => {
      const auth = req.auth;
      if (!auth?.session) return reply.code(401).send({ error: 'Sign in to delete your account' });
      const { password, expectedAccountId } = parseInput(deleteSelf, req.body);
      // A browser's session cookie may have switched accounts in a different tab.
      if (expectedAccountId !== undefined && expectedAccountId !== auth.account.id) {
        return reply.code(409).send({ error: 'You switched accounts. Reload this page before trying again.' });
      }
      if (!confirmations.take(req.ip)) return reply.code(429).send({ error: 'Too many attempts. Try again in 15 minutes.' });
      await accounts.removeSelf(auth.account.id, auth.session.id, password);
      if (auth.session.via === 'cookie') {
        reply.header('set-cookie', [sessionCookie(req, null), keptCookie(req, auth.account.id, null)]);
      }
      return reply.code(204).send();
    }),
  );

  app.delete<Id>('/api/accounts/:id', { onRequest: requireAdmin }, (req, reply) =>
    handleAccountErrors(reply, () => {
      const id = Number(req.params.id);
      if (self(req, id)) throw new AccountError('Use Delete my account and confirm your current password', 409);
      accounts.remove(id);
      return accounts.listed();
    }),
  );

  // A forgotten password: signed out everywhere, and a new code to choose another.
  app.post<Id>('/api/accounts/:id/reset', { onRequest: [requireAdmin, ownerFirst] }, (req, reply) =>
    handleAccountErrors(reply, () => {
      const id = known(Number(req.params.id));
      accounts.clearPassword(id);
      sessions.removeAll(id);
      return setupCodes.issue(id, origin(req));
    }),
  );

  app.get<Id>('/api/accounts/:id/sessions', (req, reply) =>
    handleAccountErrors(reply, () => {
      const id = Number(req.params.id);
      if (!isAdmin(req) && !self(req, id)) return reply.code(403).send({ error: adminOnlyMessage(req) });
      return sessions.list(known(id), req.auth?.session?.id);
    }),
  );

  app.delete<{ Params: { id: string; sessionId: string } }>('/api/accounts/:id/sessions/:sessionId', (req, reply) =>
    handleAccountErrors(reply, () => {
      const id = Number(req.params.id);
      if (!isAdmin(req) && !self(req, id)) return reply.code(403).send({ error: adminOnlyMessage(req) });
      if (!sessions.remove(known(id), Number(req.params.sessionId))) throw new AccountError('No such session', 404);
      return sessions.list(id, req.auth?.session?.id);
    }),
  );
}
