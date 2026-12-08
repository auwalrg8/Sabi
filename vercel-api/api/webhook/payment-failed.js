import { paymentFailed } from '../../lib/core.js';
import { handle, options } from '../../lib/vercel.js';

export async function POST(request) {
  return handle(paymentFailed, request);
}

export function OPTIONS() {
  return options();
}
