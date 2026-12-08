import { unregisterDevice } from '../lib/core.js';
import { handle, options } from '../lib/vercel.js';

export async function POST(request) {
  return handle(unregisterDevice, request);
}

export function OPTIONS() {
  return options();
}
