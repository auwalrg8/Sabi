import { requireNip98, SERVICE, VERSION } from '../lib/config.js';

export function GET() {
  return Response.json({
    status: 'ok',
    version: VERSION,
    service: SERVICE,
    requireNip98: requireNip98(),
  });
}
