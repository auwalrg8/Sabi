import { paymentReceived } from '../../lib/core.js';
import { handle, options } from '../../lib/vercel.js';

export async function POST(request) {
  return handle(paymentReceived, request);
}

export function OPTIONS() {
  return options();
}
