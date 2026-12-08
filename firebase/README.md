# Sabi Wallet - Firebase

This directory holds the Firebase project config (`firebase.json`,
`.firebaserc`), Firestore rules and indexes, and a small set of Cloud
Functions (`functions/`).

## Push notifications live in `vercel-api/`

The app's push API (device registration and payment webhooks) is
[`vercel-api/`](../vercel-api/README.md). That is the only push backend the app
calls, and it is the canonical implementation, with NIP-98 signed requests.

The Cloud Functions HTTP endpoints that used to duplicate it were removed for
security. They were unauthenticated, accepted free text that was pushed to
any pubkey, and had no callers in the app:

`registerDevice`, `unregisterDevice`, `breezPaymentWebhook`, `p2pTradeWebhook`,
`zapWebhook`, `dmWebhook`, `vtuWebhook`, `sendTestNotification`.

If any of them are still deployed, delete them from the Firebase project
(`firebase functions:delete <name>`), since deploying this code does not remove
functions that are already live unless you confirm the deletion prompt.

## Remaining functions

| Function | Type | Description |
|---|---|---|
| `cleanupStaleTokens` | Schedule (daily 02:00 Africa/Lagos) | Deletes `devices` docs whose `lastActive` is older than 30 days and removes their tokens from `pubkey_devices` |
| `healthCheck` | HTTP GET | Liveness probe |

## Firestore

Collections are written by `vercel-api` through the Admin SDK; the rules in
`firestore.rules` deny all client access. See the
[vercel-api README](../vercel-api/README.md#firestore) for the document layout.

## Build and deploy

```bash
cd firebase/functions
npm ci
npm run build      # compiles src/ to lib/ (lib/ is committed)
npm run deploy     # firebase deploy --only functions
```

Prerequisites: Firebase CLI (`npm install -g firebase-tools`), `firebase login`,
`firebase use sabi-wallet`, and the Blaze plan for Cloud Functions.

## Monitoring

- Logs: `firebase functions:log`, or Firebase Console → Functions → Logs.
