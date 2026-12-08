import admin from 'firebase-admin';

// Initialize Firebase Admin SDK once
if (!admin.apps.length) {
  // Trim environment variables to remove any Windows line endings (\r\n)
  const projectId = process.env.FIREBASE_PROJECT_ID?.trim();
  const clientEmail = process.env.FIREBASE_CLIENT_EMAIL?.trim();
  const privateKey = process.env.FIREBASE_PRIVATE_KEY?.trim()?.replace(/\\n/g, '\n');

  if (projectId && clientEmail && privateKey) {
    admin.initializeApp({
      credential: admin.credential.cert({ projectId, clientEmail, privateKey }),
    });
  }
}

export const db = admin.apps.length ? admin.firestore() : null;
export const messaging = admin.apps.length ? admin.messaging() : null;

const { FieldValue } = admin.firestore;

/**
 * Firestore layout:
 *   devices/{fcmToken}          {fcmToken, nostrPubkey, platform, appVersion, auth, createdAt, updatedAt}
 *   pubkey_devices/{nostrPubkey} {tokens: string[], signedAt?, createdAt?, updatedAt}
 */
export function createStore(db) {
  const devices = db.collection('devices');
  const pubkeys = db.collection('pubkey_devices');

  async function removeTokenFromPubkey(pubkey, token, nowIso) {
    await pubkeys.doc(pubkey)
      .update({ tokens: FieldValue.arrayRemove(token), updatedAt: nowIso })
      .catch(() => {}); // pubkey doc may not exist
  }

  return {
    async getDevice(token) {
      const snap = await devices.doc(token).get();
      return snap.exists ? snap.data() : null;
    },

    async getPubkeyDoc(pubkey) {
      const snap = await pubkeys.doc(pubkey).get();
      return snap.exists ? snap.data() : null;
    },

    async saveDevice({ fcmToken, pubkey, platform, appVersion, auth, isNew, previousOwner, nowIso }) {
      const device = { fcmToken, nostrPubkey: pubkey, platform, appVersion, auth, updatedAt: nowIso };
      if (isNew) device.createdAt = nowIso;

      const owner = { tokens: FieldValue.arrayUnion(fcmToken), updatedAt: nowIso };
      if (auth === 'nip98') owner.signedAt = nowIso;

      const batch = db.batch();
      batch.set(devices.doc(fcmToken), device, { merge: true });
      batch.set(pubkeys.doc(pubkey), owner, { merge: true });
      await batch.commit();

      // Prevent cross-account leakage: the old owner must no longer receive this device's pushes.
      if (previousOwner) await removeTokenFromPubkey(previousOwner, fcmToken, nowIso);
    },

    async removeDevice(fcmToken, pubkey) {
      await devices.doc(fcmToken).delete();
      if (pubkey) await removeTokenFromPubkey(pubkey, fcmToken, new Date().toISOString());
    },

    async getTokens(pubkey) {
      const data = await this.getPubkeyDoc(pubkey);
      return Array.isArray(data?.tokens) ? data.tokens : [];
    },
  };
}

const INVALID_TOKEN_CODES = new Set([
  'messaging/invalid-registration-token',
  'messaging/registration-token-not-registered',
]);

export function createPush(store, messaging) {
  return {
    /** Send a notification to every device of a pubkey; prunes invalid tokens. */
    async sendToPubkey(pubkey, { title, body, data }) {
      const tokens = await store.getTokens(pubkey);
      if (tokens.length === 0) return { success: false, sent: 0, failed: 0 };

      let sent = 0;
      let failed = 0;
      const invalidTokens = [];

      for (const token of tokens) {
        try {
          await messaging.send({
            token,
            notification: { title, body },
            data: data || {},
            android: {
              priority: 'high',
              notification: {
                channelId: 'sabi_wallet_default',
                priority: 'high',
                defaultSound: true,
                defaultVibrateTimings: true,
              },
            },
            apns: {
              payload: {
                aps: { alert: { title, body }, sound: 'default', badge: 1 },
              },
            },
          });
          sent++;
        } catch (error) {
          failed++;
          if (INVALID_TOKEN_CODES.has(error.code)) invalidTokens.push(token);
          console.error(JSON.stringify({ event: 'fcm_send_failed', code: error.code ?? null }));
        }
      }

      // Clean up invalid tokens
      for (const token of invalidTokens) {
        await store.removeDevice(token, pubkey).catch(() => {});
      }

      return { success: sent > 0, sent, failed };
    },
  };
}

export const store = db ? createStore(db) : null;
export const push = store && messaging ? createPush(store, messaging) : null;
