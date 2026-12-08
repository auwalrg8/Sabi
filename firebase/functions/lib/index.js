"use strict";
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
var __createBinding = (this && this.__createBinding) || (Object.create ? (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    var desc = Object.getOwnPropertyDescriptor(m, k);
    if (!desc || ("get" in desc ? !m.__esModule : desc.writable || desc.configurable)) {
      desc = { enumerable: true, get: function() { return m[k]; } };
    }
    Object.defineProperty(o, k2, desc);
}) : (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    o[k2] = m[k];
}));
var __setModuleDefault = (this && this.__setModuleDefault) || (Object.create ? (function(o, v) {
    Object.defineProperty(o, "default", { enumerable: true, value: v });
}) : function(o, v) {
    o["default"] = v;
});
var __importStar = (this && this.__importStar) || (function () {
    var ownKeys = function(o) {
        ownKeys = Object.getOwnPropertyNames || function (o) {
            var ar = [];
            for (var k in o) if (Object.prototype.hasOwnProperty.call(o, k)) ar[ar.length] = k;
            return ar;
        };
        return ownKeys(o);
    };
    return function (mod) {
        if (mod && mod.__esModule) return mod;
        var result = {};
        if (mod != null) for (var k = ownKeys(mod), i = 0; i < k.length; i++) if (k[i] !== "default") __createBinding(result, mod, k[i]);
        __setModuleDefault(result, mod);
        return result;
    };
})();
Object.defineProperty(exports, "__esModule", { value: true });
exports.healthCheck = exports.cleanupStaleTokens = void 0;
const admin = __importStar(require("firebase-admin"));
const functions = __importStar(require("firebase-functions"));
admin.initializeApp();
const db = admin.firestore();
// ============================================================================
// SCHEDULED FUNCTIONS
// ============================================================================
/**
 * Clean up stale device tokens (devices that haven't been active in 30 days)
 * Runs daily at 2:00 AM
 */
exports.cleanupStaleTokens = functions.pubsub
    .schedule("0 2 * * *")
    .timeZone("Africa/Lagos")
    .onRun(async () => {
    try {
        const thirtyDaysAgo = admin.firestore.Timestamp.fromDate(new Date(Date.now() - 30 * 24 * 60 * 60 * 1000));
        const staleDevices = await db.collection("devices")
            .where("lastActive", "<", thirtyDaysAgo)
            .get();
        if (staleDevices.empty) {
            functions.logger.info("No stale devices to clean up");
            return null;
        }
        const batch = db.batch();
        const tokensToRemove = [];
        staleDevices.docs.forEach((doc) => {
            const data = doc.data();
            batch.delete(doc.ref);
            tokensToRemove.push({ pubkey: data.nostrPubkey, token: data.fcmToken });
        });
        await batch.commit();
        // Remove from pubkey indexes
        for (const { pubkey, token } of tokensToRemove) {
            await db.collection("pubkey_devices").doc(pubkey).update({
                tokens: admin.firestore.FieldValue.arrayRemove(token),
            }).catch(() => { });
        }
        functions.logger.info(`Cleaned up ${staleDevices.size} stale device tokens`);
        return null;
    }
    catch (error) {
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
exports.healthCheck = functions.https.onRequest((req, res) => {
    res.status(200).json({
        status: "healthy",
        timestamp: new Date().toISOString(),
        version: "1.0.0",
    });
});
//# sourceMappingURL=index.js.map