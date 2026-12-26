import type { FastifyInstance } from 'fastify';
import type { HealthStatus, RequestSettingsInfo, ServerDiagnostics, SourceInfo, TrackMetadata } from '@playarr/shared';

// Older installations sent only X-Playarr: 1 and require the original keys. New clients also
// send X-Playarr-API: 2. Plain HTTP consumers get the current contract. No permissions depend on this.
function originalKind<T extends { kind: string }>(source: T) {
  return source.kind === 'manager' ? { ...source, kind: 'lidarr' } : source;
}

export function apiVersion(app: FastifyInstance) {
  app.addHook('preSerialization', async (req, reply, data) => {
    const route = req.routeOptions.url;
    if (!route?.startsWith('/api/') || reply.statusCode >= 400 || !data) return data;
    const legacy = req.headers['x-playarr'] === '1' && req.headers['x-playarr-api'] === undefined;
    switch (route) {
      case '/api/health':
      case '/api/settings/requests': {
        reply.header('Vary', 'X-Playarr, X-Playarr-API');
        if (!legacy) return data;
        const { manager, ...other } = data as HealthStatus | RequestSettingsInfo;
        return { ...other, lidarr: manager };
      }
      case '/api/settings/sources':
      case '/api/settings/sources/:id':
      case '/api/diagnostics': {
        reply.header('Vary', 'X-Playarr, X-Playarr-API');
        if (!legacy) return data;
        const result = data as ServerDiagnostics | SourceInfo;
        if ('kind' in result) return originalKind(result);
        if (result.sources) return { ...result, sources: result.sources.map(originalKind) };
        return data;
      }
      case '/api/tracks/:id/metadata': {
        reply.header('Vary', 'X-Playarr, X-Playarr-API');
        if (!legacy) return data;
        const meta = data as TrackMetadata;
        return { ...meta, copies: meta.copies.map((copy) => ({ ...copy, source: originalKind(copy.source) })) };
      }
      case '/api/files/:fileId/rematch':
        reply.header('Vary', 'X-Playarr, X-Playarr-API');
        return legacy ? originalKind(data as { kind: string }) : data;
      default:
        return data;
    }
  });
}
