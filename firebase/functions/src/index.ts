/**
 * Sabi Wallet - Firebase Cloud Functions
 *
 * The push-notification HTTP API (device registration and payment webhooks)
 * lives in vercel-api/ and is the only one the app calls. The HTTP endpoints
 * that used to live here (registerDevice, unregisterDevice, breezPaymentWebhook,
 * p2pTradeWebhook, zapWebhook, dmWebhook, vtuWebhook, sendTestNotification)
 * were unauthenticated and have been removed for security.
 *
 * What remains:
 * - cleanupStaleTokens: daily cleanup of old device registrations
 * - healthCheck: liveness probe
 */

import * as admin from "firebase-admin";
import * as functions from "firebase-functions";

admin.initializeApp();

const db = admin.firestore();

interface DeviceRegistration {
  fcmToken: string;
  nostrPubkey: string;
}

// ============================================================================
// SCHEDULED FUNCTIONS
// ============================================================================

/**
 * Clean up stale device tokens (devices that haven't been active in 30 days)
 * Runs daily at 2:00 AM
 */
export const cleanupStaleTokens = functions.pubsub
  .schedule("0 2 * * *")
  .timeZone("Africa/Lagos")
  .onRun(async () => {
    try {
      const thirtyDaysAgo = admin.firestore.Timestamp.fromDate(
        new Date(Date.now() - 30 * 24 * 60 * 60 * 1000)
      );

      const staleDevices = await db.collection("devices")
        .where("lastActive", "<", thirtyDaysAgo)
        .get();

      if (staleDevices.empty) {
        functions.logger.info("No stale devices to clean up");
        return null;
      }

      const batch = db.batch();
      const tokensToRemove: { pubkey: string; token: string }[] = [];

      staleDevices.docs.forEach((doc) => {
        const data = doc.data() as DeviceRegistration;
        batch.delete(doc.ref);
        tokensToRemove.push({ pubkey: data.nostrPubkey, token: data.fcmToken });
      });

      await batch.commit();

      // Remove from pubkey indexes
      for (const { pubkey, token } of tokensToRemove) {
        await db.collection("pubkey_devices").doc(pubkey).update({
          tokens: admin.firestore.FieldValue.arrayRemove(token),
        }).catch(() => { /* Ignore if doc doesn't exist */ });
      }

      functions.logger.info(`Cleaned up ${staleDevices.size} stale device tokens`);
      return null;
    } catch (error) {
      functions.logger.error("Error cleaning up stale tokens:", error);
      return null;
    }
  });

// ============================================================================
// UTILITY ENDPOINTS
// ============================================================================

/**
 * Health check endpoint
 */
export const healthCheck = functions.https.onRequest((req, res) => {
  res.status(200).json({
    status: "healthy",
    timestamp: new Date().toISOString(),
    version: "1.0.0",
  });
});
