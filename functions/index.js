const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { onDocumentUpdated } = require("firebase-functions/v2/firestore");
const logger = require("firebase-functions/logger");
const { initializeApp, getApps } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { getAuth } = require("firebase-admin/auth");
const crypto = require("node:crypto");
const { Resend } = require("resend");

if (getApps().length === 0) {
  initializeApp();
}
const db = getFirestore();
const IDEMPOTENCY_COLLECTION = "push_idempotency";
const VERIFICATION_RATE_LIMIT_COLLECTION = "email_verification_rate_limits";
const RESET_RATE_LIMIT_COLLECTION = "email_password_reset_rate_limits";
const PROCESSING_TTL_MS = 10 * 60 * 1000;
const VERIFICATION_COOLDOWN_MS = 60 * 1000;
const PASSWORD_RESET_COOLDOWN_MS = 60 * 1000;
const RESEND_MAX_ATTEMPTS = 4;

function escapeHtml(value = "") {
  return String(value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function resolveContinueUrl(envUrl) {
  const cleaned = cleanString(envUrl);
  return cleaned || "https://soulmateapp.link";
}

function buildVerificationEmailContent({ displayName, verificationLink }) {
  const safeName = cleanString(displayName);
  const greeting = safeName ? `Hi ${safeName},` : "Hi there,";
  const escapedGreeting = escapeHtml(greeting);
  const escapedLink = escapeHtml(verificationLink);

  const subject = "Verify your email for Soulmate";
  const text = [
    greeting,
    "",
    "Welcome to Soulmate! Please confirm your email address to activate your account:",
    verificationLink,
    "",
    "If you did not create a Soulmate account, you can safely ignore this email.",
    "",
    "— The Soulmate Team",
  ].join("\n");

  const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${subject}</title>
</head>
<body style="margin:0;padding:0;background-color:#FFF8FA;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#1D1B20;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="padding:32px 16px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:520px;background-color:#FFFFFF;border-radius:16px;border:1px solid #EBDDE2;padding:32px;">
          <tr>
            <td>
              <h1 style="margin:0 0 16px;font-size:24px;line-height:1.3;color:#FE3C72;">Soulmate</h1>
              <p style="margin:0 0 12px;font-size:16px;line-height:1.5;">${escapedGreeting}</p>
              <p style="margin:0 0 24px;font-size:15px;line-height:1.6;color:#4A4448;">
                Welcome to Soulmate! Please verify your email address to finish setting up your account.
              </p>
              <table role="presentation" cellspacing="0" cellpadding="0" style="margin:0 0 24px;">
                <tr>
                  <td align="center" bgcolor="#FE3C72" style="border-radius:12px;">
                    <a href="${escapedLink}" style="display:inline-block;padding:14px 28px;font-size:15px;font-weight:700;color:#FFFFFF;text-decoration:none;border-radius:12px;">
                      Verify Email Address
                    </a>
                  </td>
                </tr>
              </table>
              <p style="margin:0 0 8px;font-size:13px;line-height:1.5;color:#6E656A;">
                If the button does not work, copy and paste this link into your browser:
              </p>
              <p style="margin:0 0 24px;font-size:12px;line-height:1.5;word-break:break-all;color:#6E656A;">
                <a href="${escapedLink}" style="color:#E31D5C;">${escapedLink}</a>
              </p>
              <hr style="border:none;border-top:1px solid #F0E6EA;margin:0 0 16px;" />
              <p style="margin:0;font-size:12px;line-height:1.5;color:#8B8185;">
                If you did not sign up for Soulmate, you can safely ignore this message.
              </p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;

  return { subject, text, html };
}

function cleanString(value, fallback = "") {
  if (typeof value !== "string") return fallback;
  return value.trim();
}

function getAddedItems(before = [], after = []) {
  const beforeSet = new Set(before);
  return after.filter((item) => !beforeSet.has(item));
}

async function getUserDoc(userId) {
  const snap = await db.collection("users").doc(userId).get();
  if (!snap.exists) return null;
  return snap.data() || null;
}

function hashKey(raw) {
  return crypto.createHash("sha256").update(raw).digest("hex");
}

function buildFallbackIdempotencyKey(parts) {
  return hashKey(parts.join("|"));
}

async function acquireIdempotencyLock({ scope, key }) {
  const normalizedKey = cleanString(key);
  if (!normalizedKey) return { acquired: true, docId: null };

  const docId = `${scope}_${hashKey(normalizedKey)}`;
  const ref = db.collection(IDEMPOTENCY_COLLECTION).doc(docId);
  const now = Date.now();

  const acquired = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) {
      tx.set(ref, {
        scope,
        keyHash: hashKey(normalizedKey),
        status: "processing",
        updatedAtMs: now,
        createdAt: FieldValue.serverTimestamp(),
      });
      return true;
    }

    const data = snap.data() || {};
    const status = cleanString(data.status, "completed");
    const updatedAtMs = Number(data.updatedAtMs || 0);
    const isFreshProcessing =
      status === "processing" && now - updatedAtMs < PROCESSING_TTL_MS;

    if (status === "completed" || isFreshProcessing) {
      return false;
    }

    tx.set(
      ref,
      {
        status: "processing",
        updatedAtMs: now,
        retriedAt: FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
    return true;
  });

  return { acquired, docId };
}

async function markIdempotencyCompleted(docId) {
  if (!docId) return;
  await db.collection(IDEMPOTENCY_COLLECTION).doc(docId).set(
    {
      status: "completed",
      updatedAtMs: Date.now(),
      completedAt: FieldValue.serverTimestamp(),
    },
    { merge: true }
  );
}

async function markIdempotencyFailed(docId, reason) {
  if (!docId) return;
  await db.collection(IDEMPOTENCY_COLLECTION).doc(docId).set(
    {
      status: "failed",
      updatedAtMs: Date.now(),
      failedAt: FieldValue.serverTimestamp(),
      failureReason: cleanString(reason).slice(0, 250),
    },
    { merge: true }
  );
}

async function sendToUserTokens({
  userId,
  title,
  body,
  data,
  idempotencyScope,
  idempotencyKey,
}) {
  const lock = await acquireIdempotencyLock({
    scope: idempotencyScope,
    key: idempotencyKey,
  });
  if (!lock.acquired) {
    logger.info("Skipping duplicate push send", { userId, idempotencyScope });
    return { skipped: true, reason: "duplicate" };
  }

  try {
  const user = await getUserDoc(userId);
  if (!user) {
    logger.info("No user doc found for push", { userId });
    await markIdempotencyCompleted(lock.docId);
    return { successCount: 0, failureCount: 0 };
  }

  const tokens = Array.isArray(user.pushTokens)
    ? user.pushTokens.filter((t) => typeof t === "string" && t.length > 0)
    : [];

  if (tokens.length === 0) {
    logger.info("No push tokens registered", { userId });
    await markIdempotencyCompleted(lock.docId);
    return { successCount: 0, failureCount: 0 };
  }

  const response = await getMessaging().sendEachForMulticast({
    tokens,
    notification: { title, body },
    data,
    android: {
      priority: "high",
      notification: {
        channelId: "proactive_channel",
      },
    },
    apns: {
      headers: {
        "apns-priority": "10",
      },
      payload: {
        aps: {
          sound: "default",
          badge: 1,
        },
      },
    },
  });

  const invalidTokens = [];
  response.responses.forEach((r, idx) => {
    if (!r.success) {
      const code = r.error?.code || "";
      if (
        code === "messaging/registration-token-not-registered" ||
        code === "messaging/invalid-registration-token"
      ) {
        invalidTokens.push(tokens.at(idx));
      }
    }
  });

  if (invalidTokens.length > 0) {
    await db.collection("users").doc(userId).set(
      {
        pushTokens: FieldValue.arrayRemove(...invalidTokens),
      },
      { merge: true }
    );
  }

  logger.info("Push send result", {
    userId,
    successCount: response.successCount,
    failureCount: response.failureCount,
  });
  await markIdempotencyCompleted(lock.docId);

  return {
    successCount: response.successCount,
    failureCount: response.failureCount,
  };
  } catch (error) {
    await markIdempotencyFailed(lock.docId, error?.message || "unknown");
    throw error;
  }
}

exports.sendMessagePush = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Authentication required.");
  }

  const senderId = request.auth.uid;
  const recipientUserId = cleanString(request.data?.recipientUserId);
  const senderName = cleanString(request.data?.senderName, "Someone");
  const messagePreview = cleanString(
    request.data?.messagePreview,
    "Sent you a message"
  );
  const chatId = cleanString(request.data?.chatId);
  const idempotencyKey =
    cleanString(request.data?.idempotencyKey) ||
    buildFallbackIdempotencyKey([
      senderId,
      recipientUserId,
      chatId,
      messagePreview,
      "message",
    ]);

  if (!recipientUserId || !chatId) {
    throw new HttpsError(
      "invalid-argument",
      "recipientUserId and chatId are required."
    );
  }

  if (recipientUserId === senderId) {
    return { skipped: true, reason: "self" };
  }

  const payload = {
    type: "message",
    senderId,
    chatId,
  };

  await sendToUserTokens({
    userId: recipientUserId,
    title: `${senderName} sent a message`,
    body: messagePreview,
    data: payload,
    idempotencyScope: "message",
    idempotencyKey,
  });

  return { ok: true };
});

exports.sendMatchPush = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Authentication required.");
  }

  const senderId = request.auth.uid;
  const recipientUserId = cleanString(request.data?.recipientUserId);
  const matcherName = cleanString(request.data?.matcherName, "Someone");
  const idempotencyKey =
    cleanString(request.data?.idempotencyKey) ||
    buildFallbackIdempotencyKey([senderId, recipientUserId, "match"]);

  if (!recipientUserId) {
    throw new HttpsError("invalid-argument", "recipientUserId is required.");
  }

  if (recipientUserId === senderId) {
    return { skipped: true, reason: "self" };
  }

  await sendToUserTokens({
    userId: recipientUserId,
    title: "New Match!",
    body: `You matched with ${matcherName}. Start chatting now.`,
    data: {
      type: "match",
      matcherUserId: senderId,
    },
    idempotencyScope: "match",
    idempotencyKey,
  });

  return { ok: true };
});

/**
 * Unified trigger that fires whenever a user's document is updated.
 * Detects newly added favoriteUserIds and:
 *   1. Writes a document to the liked user's `likes` subcollection
 *   2. If the like is MUTUAL → sends "It's a Match!" push to BOTH users
 *      and marks both like documents as mutual
 *   3. If the like is NOT mutual → sends an anonymous "Someone liked your
 *      profile" push to the liked user
 */
exports.onUserFavoritesUpdated = onDocumentUpdated(
  "users/{userId}",
  async (event) => {
    const userId = event.params.userId;
    const before = event.data?.before?.data() || {};
    const after = event.data?.after?.data() || {};

    const beforeFavorites = Array.isArray(before.favoriteUserIds)
      ? before.favoriteUserIds
      : [];
    const afterFavorites = Array.isArray(after.favoriteUserIds)
      ? after.favoriteUserIds
      : [];

    const newlyLikedUserIds = getAddedItems(beforeFavorites, afterFavorites);
    if (newlyLikedUserIds.length === 0) return;

    const likerName = cleanString(after.firstName, "Someone");
    const likerImageUrl = cleanString(after.imageUrl);
    const likerAge = typeof after.age === "number" ? after.age : 0;
    const likerCity = cleanString(after.city);

    for (const likedUserId of newlyLikedUserIds) {
      // Skip synthetic/API users — they don't have real Firestore docs
      if (
        !likedUserId ||
        likedUserId.startsWith("api_") ||
        likedUserId.startsWith("local_") ||
        likedUserId.startsWith("reqres_")
      ) {
        continue;
      }

      // Skip if the liked user ID is a numeric ID (DummyJSON synthetic user)
      if (/^\d+$/.test(likedUserId)) {
        continue;
      }

      const likedUser = await getUserDoc(likedUserId);
      if (!likedUser) continue;

      const likedUserFavorites = Array.isArray(likedUser.favoriteUserIds)
        ? likedUser.favoriteUserIds
        : [];

      const isMutual = likedUserFavorites.includes(userId);

      // --- Write to likes subcollection ---
      // Write a like doc under the liked user's profile so they can see
      // who liked them in the "Who Liked You" screen.
      const likeDocRef = db
        .collection("users")
        .doc(likedUserId)
        .collection("likes")
        .doc(userId);

      await likeDocRef.set(
        {
          likerId: userId,
          likerFirstName: likerName,
          likerImageUrl: likerImageUrl,
          likerAge: likerAge,
          likerCity: likerCity,
          timestamp: FieldValue.serverTimestamp(),
          isMutual: isMutual,
        },
        { merge: true }
      );

      if (isMutual) {
        // --- MUTUAL MATCH ---
        // Also mark the reverse like (from the liked user TO the liker) as mutual
        const reverseLikeRef = db
          .collection("users")
          .doc(userId)
          .collection("likes")
          .doc(likedUserId);

        await reverseLikeRef.set(
          { isMutual: true },
          { merge: true }
        );

        // Send "It's a Match!" to the LIKED user
        const matchKeyForLiked = buildFallbackIdempotencyKey(
          [userId, likedUserId].sort().concat("mutual_match_trigger")
        );

        await sendToUserTokens({
          userId: likedUserId,
          title: "It's a Match! 💕",
          body: `You and ${likerName} liked each other!`,
          data: {
            type: "match",
            matcherUserId: userId,
          },
          idempotencyScope: "match-trigger",
          idempotencyKey: matchKeyForLiked,
        });

        // Send "It's a Match!" to the LIKER (the user who just swiped right)
        const likedUserName = cleanString(likedUser.firstName, "Someone");
        const matchKeyForLiker = buildFallbackIdempotencyKey(
          [likedUserId, userId].sort().concat("mutual_match_reverse")
        );

        await sendToUserTokens({
          userId: userId,
          title: "It's a Match! 💕",
          body: `${likedUserName} liked you back! Start chatting now.`,
          data: {
            type: "match",
            matcherUserId: likedUserId,
          },
          idempotencyScope: "match-trigger",
          idempotencyKey: matchKeyForLiker,
        });
      } else {
        // --- NON-MUTUAL LIKE ---
        // Send anonymous "Someone liked you" push to the liked user
        const likeKey = buildFallbackIdempotencyKey([
          userId,
          likedUserId,
          "new_like",
        ]);

        await sendToUserTokens({
          userId: likedUserId,
          title: "Someone liked your profile! 👀",
          body: "Open Soulmate to see who likes you.",
          data: {
            type: "like",
            likerUserId: userId,
          },
          idempotencyScope: "like",
          idempotencyKey: likeKey,
        });
      }
    }
  }
);

function isContinueUriError(error) {
  const code = cleanString(error?.code);
  return (
    code === "auth/unauthorized-continue-uri" ||
    code === "auth/invalid-continue-uri" ||
    code === "auth/missing-continue-uri"
  );
}

async function generateActionLinkWithFallback({
  generator,
  email,
  continueUrl,
  linkType,
}) {
  try {
    return await generator(email, {
      url: continueUrl,
      handleCodeInApp: false,
    });
  } catch (error) {
    if (!isContinueUriError(error)) {
      throw error;
    }
    logger.warn("Continue URL rejected by Firebase Auth; retrying with default link settings", {
      linkType,
      code: error.code,
    });
    return await generator(email);
  }
}

async function acquireEmailCooldown({ collection, docId, cooldownMs, now = Date.now() }) {
  const rateRef = db.collection(collection).doc(docId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(rateRef);
    const lastSentMs = Number(snap.data()?.lastSentAtMs || 0);
    const elapsed = now - lastSentMs;
    if (lastSentMs > 0 && elapsed < cooldownMs) {
      return {
        retryAfterSeconds: Math.ceil((cooldownMs - elapsed) / 1000),
        sendNonce: lastSentMs,
      };
    }
    tx.set(
      rateRef,
      {
        lastSentAtMs: now,
        updatedAt: FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
    return { retryAfterSeconds: 0, sendNonce: now };
  });
}

exports.sendVerificationEmail = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Authentication required.");
  }

  const uid = request.auth.uid;
  const userRecord = await getAuth().getUser(uid);
  if (userRecord.emailVerified) {
    return { sent: false, alreadyVerified: true };
  }

  const email = cleanString(userRecord.email);
  if (!email) {
    throw new HttpsError(
      "failed-precondition",
      "No email address is associated with this account."
    );
  }

  const resendApiKey = cleanString(process.env.RESEND_API_KEY);
  const emailFrom = cleanString(process.env.EMAIL_FROM);
  if (!resendApiKey || !emailFrom) {
    logger.warn(
      "Custom verification email skipped: RESEND_API_KEY or EMAIL_FROM is not configured."
    );
    return { sent: false, configured: false };
  }

  // Enforce per-user cooldown so repeated taps do not hurt sender reputation.
  const { retryAfterSeconds, sendNonce } = await acquireEmailCooldown({
    collection: VERIFICATION_RATE_LIMIT_COLLECTION,
    docId: uid,
    cooldownMs: VERIFICATION_COOLDOWN_MS,
  });

  if (retryAfterSeconds > 0) {
    throw new HttpsError(
      "resource-exhausted",
      `Please wait ${retryAfterSeconds}s before requesting another verification email.`,
      { retryAfterSeconds }
    );
  }

  const auth = getAuth();
  const continueUrl = resolveContinueUrl(process.env.VERIFY_CONTINUE_URL);
  const verificationLink = await generateActionLinkWithFallback({
    generator: (targetEmail, settings) =>
      settings
        ? auth.generateEmailVerificationLink(targetEmail, settings)
        : auth.generateEmailVerificationLink(targetEmail),
    email,
    continueUrl,
    linkType: "verification",
  });

  const displayName =
    cleanString(request.data?.displayName) ||
    cleanString(userRecord.displayName);
  const { subject, text, html } = buildVerificationEmailContent({
    displayName,
    verificationLink,
  });

  const replyTo = cleanString(process.env.EMAIL_REPLY_TO);
  const payload = {
    from: emailFrom,
    to: [email],
    subject,
    html,
    text,
    ...(replyTo ? { reply_to: replyTo } : {}),
  };

  const idempotencyKey = buildFallbackIdempotencyKey([
    "verification",
    uid,
    email,
    String(sendNonce),
  ]);
  const { data, error } = await sendResendEmailWithRetry({
    apiKey: resendApiKey,
    payload,
    idempotencyKey,
  });

  if (error) {
    logger.error("Resend verification email delivery failed", {
      uid,
      statusCode: error.statusCode || error.status || null,
      code: error.code || null,
    });
    throw new HttpsError("internal", "Failed to send verification email.");
  }

  logger.info("Custom verification email sent", {
    uid,
    emailId: data?.id || null,
  });

  return { sent: true, configured: true };
});

exports.sendPasswordResetEmail = onCall(async (request) => {
  const email = cleanString(request.data?.email).toLowerCase();
  if (!email) {
    throw new HttpsError("invalid-argument", "A valid email address is required.");
  }

  const resendApiKey = cleanString(process.env.RESEND_API_KEY);
  const emailFrom = cleanString(process.env.EMAIL_FROM);
  if (!resendApiKey || !emailFrom) {
    return { sent: false, configured: false };
  }

  const ipKey = hashKey(cleanString(request.rawRequest?.ip || "unknown"));
  const rateKey = buildFallbackIdempotencyKey(["password-reset", email, ipKey]);
  const { retryAfterSeconds, sendNonce } = await acquireEmailCooldown({
    collection: RESET_RATE_LIMIT_COLLECTION,
    docId: rateKey,
    cooldownMs: PASSWORD_RESET_COOLDOWN_MS,
  });

  if (retryAfterSeconds > 0) {
    throw new HttpsError(
      "resource-exhausted",
      `Please wait ${retryAfterSeconds}s before requesting another password reset email.`,
      { retryAfterSeconds }
    );
  }

  let userRecord;
  try {
    userRecord = await getAuth().getUserByEmail(email);
  } catch (error) {
    if (error?.code === "auth/user-not-found") {
      return { sent: true, protected: true };
    }
    throw error;
  }

  if (userRecord.disabled) {
    return { sent: true, protected: true };
  }

  const auth = getAuth();
  const continueUrl = resolveContinueUrl(process.env.VERIFY_CONTINUE_URL);
  const resetLink = await generateActionLinkWithFallback({
    generator: (targetEmail, settings) =>
      settings
        ? auth.generatePasswordResetLink(targetEmail, settings)
        : auth.generatePasswordResetLink(targetEmail),
    email,
    continueUrl,
    linkType: "password-reset",
  });
  const { subject, text, html } = buildPasswordResetEmailContent({ resetLink });
  const replyTo = cleanString(process.env.EMAIL_REPLY_TO);
  const payload = {
    from: emailFrom,
    to: [email],
    subject,
    html,
    text,
    ...(replyTo ? { reply_to: replyTo } : {}),
  };
  const idempotencyKey = buildFallbackIdempotencyKey([
    "password-reset",
    userRecord.uid,
    email,
    String(sendNonce),
  ]);
  const { data, error } = await sendResendEmailWithRetry({
    apiKey: resendApiKey,
    payload,
    idempotencyKey,
  });

  if (error) {
    logger.error("Resend password reset email delivery failed", {
      uid: userRecord.uid,
      statusCode: error.statusCode || error.status || null,
      code: error.code || null,
    });
    throw new HttpsError("internal", "Failed to send password reset email.");
  }

  logger.info("Password reset email sent", {
    uid: userRecord.uid,
    emailId: data?.id || null,
  });
  return { sent: true, configured: true };
});

function isTransientResendFailure(error) {
  if (!error) return false;
  const statusCode = Number(error.statusCode || error.status || 0);
  return statusCode === 429 || statusCode >= 500 || !statusCode;
}

function getResendRetryDelayMs(error, attempt) {
  const retryAfter = error?.headers?.get?.("retry-after") || error?.headers?.["retry-after"];
  if (retryAfter) {
    const seconds = Number(retryAfter);
    if (Number.isFinite(seconds) && seconds >= 0) {
      return Math.min(seconds * 1000, 30000);
    }
  }
  return Math.min(250 * 2 ** (attempt - 1), 2000);
}

async function sendResendEmailWithRetry({
  apiKey,
  payload,
  idempotencyKey,
  resendClient,
  sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
}) {
  const resend = resendClient || new Resend(apiKey);

  for (let attempt = 1; attempt <= RESEND_MAX_ATTEMPTS; attempt++) {
    let data = null;
    let error = null;
    try {
      const response = await resend.emails.send(payload, { idempotencyKey });
      data = response.data;
      error = response.error;
    } catch (caughtError) {
      error = caughtError;
    }

    if (!error) return { data, error: null };

    logger.warn("Resend email send attempt failed", {
      attempt,
      statusCode: error.statusCode || error.status || null,
      code: error.code || null,
    });

    if (!isTransientResendFailure(error) || attempt === RESEND_MAX_ATTEMPTS) {
      return { data: null, error };
    }

    await sleep(getResendRetryDelayMs(error, attempt));
  }

  throw new Error("Resend retry loop exhausted unexpectedly.");
}

function buildPasswordResetEmailContent({ resetLink }) {
  const escapedLink = escapeHtml(resetLink);
  const subject = "Reset your Soulmate password";
  const text = [
    "Hi there,", "", "We received a request to reset your Soulmate password:",
    resetLink, "", "If you did not request this, you can safely ignore this email.", "", "— The Soulmate Team",
  ].join("\n");
  const html = `<!DOCTYPE html>
<html lang="en">
<head><meta charset="UTF-8" /><meta name="viewport" content="width=device-width, initial-scale=1.0" /><title>${subject}</title></head>
<body style="margin:0;padding:32px 16px;background:#FFF8FA;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#1D1B20;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:520px;margin:auto;background:#fff;border:1px solid #EBDDE2;border-radius:16px;padding:32px;"><tr><td>
    <h1 style="margin:0 0 16px;color:#FE3C72;font-size:24px;">Soulmate</h1>
    <p style="margin:0 0 24px;font-size:15px;line-height:1.6;">We received a request to reset your password.</p>
    <table role="presentation" cellspacing="0" cellpadding="0"><tr><td bgcolor="#FE3C72" style="border-radius:12px;"><a href="${escapedLink}" style="display:inline-block;padding:14px 28px;color:#fff;font-weight:700;text-decoration:none;">Reset Password</a></td></tr></table>
    <p style="margin:24px 0 8px;font-size:13px;color:#6E656A;">If the button does not work, copy this link:</p>
    <p style="margin:0 0 24px;font-size:12px;word-break:break-all;"><a href="${escapedLink}" style="color:#E31D5C;">${escapedLink}</a></p>
    <p style="margin:0;font-size:12px;color:#8B8185;">If you did not request this, you can safely ignore this message.</p>
  </td></tr></table>
</body>
</html>`;
  return { subject, text, html };
}

exports._testHelpers = {
  escapeHtml,
  buildVerificationEmailContent,
  buildPasswordResetEmailContent,
  cleanString,
  resolveContinueUrl,
  isTransientResendFailure,
  getResendRetryDelayMs,
  sendResendEmailWithRetry,
  isContinueUriError,
  generateActionLinkWithFallback,
};
