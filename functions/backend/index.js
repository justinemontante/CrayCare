const functions = require("firebase-functions/v1");
const admin = require("firebase-admin");
admin.initializeApp();

const firestoreDb = admin.firestore();
const {SENSOR_MAP, sensorValue, stateForSensor, sensorStateChanges, thresholdStateChanges} = require("./notifications/sensor_alerts");
const {notificationEventId, deliverNotificationOnce} = require("./notifications/notification_delivery");
const {feedingReminderOccurrence, feedingReminderBody} = require("./feeding/feeding_reminder");

const LABELS = {
  temp: "Temperature",
  ph: "pH",
  do: "Dissolved Oxygen",
  turb: "Turbidity",
  waterlevel: "Water Level",
  feedlevel: "Feed Level",
};

const UNITS = {
  temp: "°C",
  ph: "",
  do: "mg/L",
  turb: "NTU",
  waterlevel: "cm",
  feedlevel: "%",
};

const MANILA_OFFSET_MS = 8 * 60 * 60 * 1000;
const PUSH_NOTIFICATIONS_ENABLED = true;
// Keep connection alerts consistent with the app's sensor freshness window.
const SENSOR_STALE_MS = 60 * 1000;

// Cooldown per alert tier — prevents re-notification while a sensor stays in
// the same degraded state. Critical always fires immediately (0 ms cooldown).
const SENSOR_COOLDOWN_MS = {
  warning: 30 * 60 * 1000,   // 30 min — same as WQC classification cooldown
  resolved: 5  * 60 * 1000,  // 5 min  — resolved alerts are low-urgency
  critical: 0,                // Always immediate
};

// ---- Per-sensor alert state tracker ----------------------------------------
// Stored at users/{uid}/notif_markers/sensor_alert_states_{tankId}
// Shape: { [svcKey]: { state, dir, alertedAt } }

async function getSensorAlertState(uid, tankId) {
  try {
    const snap = await firestoreDb.collection("users").doc(uid)
      .collection("notif_markers")
      .doc(`sensor_alert_states_${tankId}`)
      .get();
    return snap.exists ? (snap.data() || {}) : {};
  } catch (_) { return {}; }
}

async function updateSensorAlertState(uid, tankId, updates) {
  if (!Object.keys(updates).length) return;
  try {
    await firestoreDb.collection("users").doc(uid)
      .collection("notif_markers")
      .doc(`sensor_alert_states_${tankId}`)
      .set(
        { ...updates, updated_at: admin.firestore.FieldValue.serverTimestamp() },
        { merge: true },
      );
  } catch (e) {
    functions.logger.error("updateSensorAlertState error:", e.message);
  }
}
// ---------------------------------------------------------------------------

function parseTimestampMillis(value) {
  if (value && typeof value.toMillis === "function") return value.toMillis();
  if (value instanceof Date) return value.getTime();
  if (typeof value === "number") {
    return Number.isFinite(value) && Math.abs(value) < 100000000000
      ? Math.round(value * 1000)
      : value;
  }
  if (typeof value === "string") {
    const numeric = Number(value);
    if (Number.isFinite(numeric)) return parseTimestampMillis(numeric);
    const parsed = Date.parse(value);
    return Number.isFinite(parsed) ? parsed : NaN;
  }
  return NaN;
}

function getTokensFromUserData(userData) {
  const tokens = [];
  if (Array.isArray(userData.fcmTokens)) {
    tokens.push(...userData.fcmTokens.filter(Boolean));
  }
  const legacyToken = typeof userData.fcmToken === "string"
    ? userData.fcmToken.trim()
    : "";
  if (legacyToken && !tokens.includes(legacyToken)) tokens.push(legacyToken);
  return [...new Set(tokens)];
}

async function getUserPreferences(uid) {
  const snap = await firestoreDb.collection("users").doc(uid)
    .collection("notification_settings").doc("preferences").get();
  return snap.exists ? (snap.data() || {}) : {};
}

async function getUserTokens(uid) {
  const snap = await firestoreDb.collection("users").doc(uid).get();
  return snap.exists ? getTokensFromUserData(snap.data() || {}) : [];
}

async function removeStaleToken(uid, token) {
  try {
    const userRef = firestoreDb.collection("users").doc(uid);
    const userSnap = await userRef.get();
    const updates = {
      fcmTokens: admin.firestore.FieldValue.arrayRemove(token),
    };
    if (userSnap.exists && (userSnap.data() || {}).fcmToken === token) {
      updates.fcmToken = admin.firestore.FieldValue.delete();
    }
    await userRef.update(updates);
  } catch (_) {}
}

async function sendPush(uid, payload, prefsCheck) {
  if (!PUSH_NOTIFICATIONS_ENABLED) {
    functions.logger.info("Push delivery is temporarily paused.");
    return;
  }
  try {
    const prefs = await getUserPreferences(uid);
    if (prefsCheck && prefs[prefsCheck] === false) return;

    const tokens = await getUserTokens(uid);
    if (tokens.length === 0) return;

    const sound = prefs.sound !== false;
    const vibration = prefs.vibration !== false;
    let targetChannelId = "craycare_alerts_silent";
    if (sound && vibration) targetChannelId = "craycare_alerts_sound_vibrate";
    else if (sound) targetChannelId = "craycare_alerts_sound_only";
    else if (vibration) targetChannelId = "craycare_alerts_vibrate_only";

    await Promise.allSettled(tokens.map(async (token) => {
      try {
        await admin.messaging().send({
          token,
          notification: payload.notification,
          data: {
            ...payload.data,
            sound: String(sound),
            vibration: String(vibration),
          },
          android: {
            priority: "high",
            notification: { channelId: targetChannelId, priority: "high" },
          },
        });
      } catch (err) {
        if (
          err.code === "messaging/invalid-registration-token" ||
          err.code === "messaging/registration-token-not-registered"
        ) {
          await removeStaleToken(uid, token);
        } else {
          throw err;
        }
      }
    }));
  } catch (err) {
    functions.logger.error(`Push failed for ${uid}:`, err.message);
  }
}

async function writeNotification(targetUid, notif) {
  const collectionRef = firestoreDb.collection("notifications");
  const docRef = notif.docId ? collectionRef.doc(notif.docId) : collectionRef.doc();
  await docRef.set({
    uid: targetUid,
    notif_type: notif.notif_type || notif.type || "general",
    title: notif.title || "CrayCare",
    body: notif.body || notif.message || "",
    is_read: false,
    created_at: admin.firestore.FieldValue.serverTimestamp(),
  });
}

async function saveMarker(uid, key, value) {
  try {
    await firestoreDb.collection("users").doc(uid)
      .collection("notif_markers").doc(key).set({
        markerKey: key,
        value,
        updated_at: admin.firestore.FieldValue.serverTimestamp(),
      });
  } catch (e) {
    functions.logger.error(`saveMarker error for ${uid}/${key}:`, e.message);
  }
}

async function readMarker(uid, key) {
  try {
    const snap = await firestoreDb.collection("users").doc(uid)
      .collection("notif_markers").doc(key).get();
    return snap.exists ? (snap.data() || null) : null;
  } catch (e) {
    functions.logger.error(`readMarker error for ${uid}/${key}:`, e.message);
    return null;
  }
}

async function getCurrentHardwareOwner() {
  const snap = await firestoreDb.collection("hardware_system").doc("currentOwner").get();
  if (!snap.exists) return null;
  const data = snap.data() || {};
  if (!data.uid || !data.tank_id) return null;
  const assignedAt = data.assigned_at || snap.updateTime;
  const assignedAtMs = assignedAt && typeof assignedAt.toMillis === 'function' ? Math.floor(assignedAt.toMillis()) : NaN;
  return { uid: data.uid, tankId: data.tank_id, assignedAtMs };
}

function sensorMessage(change) {
  const label = LABELS[change.svcKey] || change.svcKey;
  const unit = UNITS[change.svcKey] || "";
  const suffix = unit ? ` ${unit}` : "";
  if (change.svcKey === "feedlevel") {
    if (change.state === "resolved") {
      return `Feed level is back to normal (${change.val.toFixed(0)}%)`;
    }
    if (change.dir === "empty") {
      return "Feed hopper is empty. Refill before the next feeding.";
    }
    if (change.state === "critical") {
      return `Feed level is critically low at ${change.val.toFixed(0)}%. Refill the feeder soon.`;
    }
    return `Feed level is low at ${change.val.toFixed(0)}%. Consider refilling soon.`;
  }
  if (change.svcKey === "waterlevel") {
    if (change.state === "resolved") {
      return `Water level is back above the low threshold (${change.val.toFixed(1)} cm)`;
    }
    if (change.dir === "empty") {
      return "Water level is empty. Add water manually.";
    }
    if (change.state === "critical") {
      return `Water level is critically low at ${change.val.toFixed(1)} cm. Add water manually soon.`;
    }
    return `Water level is low at ${change.val.toFixed(1)} cm. Consider adding water.`;
  }
  if (change.state === "resolved") {
    return `${label} is back to optimal (${change.val.toFixed(1)}${suffix})`;
  }
  if (change.state === "critical") {
    const direction = change.dir === "low" ? "critically low" : "critically high";
    return `${label} is ${direction} at ${change.val.toFixed(1)}${suffix} (critical limit: ${change.threshold.toFixed(1)}${suffix}). Immediate attention required.`;
  }
  const direction = change.dir === "low" ? "poor / sub-optimal (low)" : "poor / sub-optimal (high)";
  return `${label} is ${direction} at ${change.val.toFixed(1)}${suffix} (optimal target: ${change.threshold.toFixed(1)}${suffix}).`;
}

async function notifySensorChanges(ownerUid, stateChanges, eventId) {
  if (!ownerUid || stateChanges.length === 0) return;
  const lines = stateChanges.map(sensorMessage);
  const hasCritical = stateChanges.some((c) => c.state === "critical");
  const hasWarning = stateChanges.some((c) => c.state === "warning");
  const alertType = hasCritical ? "critical" : hasWarning ? "warning" : "operational";
  const title = hasCritical
    ? "Critical Sensor Alert"
    : hasWarning
      ? "Sensor Warning"
      : "Sensor Normalized";
  const bodyForDb = lines.join("; ");
  const bodyForPush = lines.join("\n");

  const prefsCheck = alertType === "critical"
    ? "critical"
    : alertType === "warning"
      ? "warning"
      : "operational";
  await deliverNotificationOnce({
    db: firestoreDb, id: eventId, uid: ownerUid, type: alertType,
    title, body: bodyForDb,
    timestamp: () => admin.firestore.FieldValue.serverTimestamp(),
    send: () => sendPush(ownerUid, {
    notification: { title, body: bodyForPush },
    data: {
      title,
      body: bodyForPush,
      critical: String(hasCritical),
      warning: String(hasWarning),
      operational: String(alertType === "operational"),
      alertType,
    },
    }, prefsCheck),
  });
}

function sensorConnectionMarkerRef(ownerUid, tankId) {
  return firestoreDb.collection("users").doc(ownerUid)
    .collection("notif_markers").doc(`sensor_connection_${tankId}`);
}

async function transitionSensorConnection(ownerUid, tankId, nextState) {
  const markerRef = sensorConnectionMarkerRef(ownerUid, tankId);
  return firestoreDb.runTransaction(async (tx) => {
    const snapshot = await tx.get(markerRef);
    const marker = snapshot.exists ? snapshot.data() || {} : {};
    const previousState = marker.value || "unknown";
    const wasEverOnline = marker.ever_online === true || previousState === "online";
    if (previousState === nextState) return false;

    tx.set(markerRef, {
      markerKey: `sensor_connection_${tankId}`,
      value: nextState,
      ever_online: wasEverOnline || nextState === "online",
      updated_at: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});

    // Do not send a misleading "restored" alert on first-ever startup, or
    // an offline alert for a tank that has never produced a live reading.
    return wasEverOnline &&
      ((previousState === "online" && nextState === "offline") ||
       (previousState === "offline" && nextState === "online"));
  });
}

async function notifySensorConnection(ownerUid, tankId, state, transitionKey) {
  const online = state === "online";
  const title = online ? "Sensor Connection Restored" : "Sensor Offline";
  const body = online
    ? "The ESP32 is online again and new sensor readings are arriving."
    : "No new sensor readings have arrived for over a minute. Check the ESP32 and its network connection.";
  await deliverNotificationOnce({
    db: firestoreDb,
    id: notificationEventId("sensor_connection", `${ownerUid}_${tankId}`, transitionKey),
    uid: ownerUid,
    type: "operational",
    title,
    body,
    timestamp: () => admin.firestore.FieldValue.serverTimestamp(),
    send: () => sendPush(ownerUid, {
      notification: {title, body},
      data: {
        title,
        body,
        operational: "true",
        critical: "false",
      },
    }, "operational"),
  });
}

async function getActiveAssignedSensorOwner(tankId) {
  const assignment = await getCurrentHardwareOwner();
  if (!assignment || assignment.tankId !== tankId) return null;
  const [tankSnap, userSnap] = await Promise.all([
    firestoreDb.collection("tanks").doc(tankId).get(),
    firestoreDb.collection("users").doc(assignment.uid).get(),
  ]);
  if (!tankSnap.exists || !userSnap.exists) return null;
  const tank = tankSnap.data() || {};
  const user = userSnap.data() || {};
  if (tank.owner_uid !== assignment.uid ||
      String(user.role || "owner").toLowerCase() === "admin" ||
      String(user.status || "active").toLowerCase() !== "active") return null;
  return assignment;
}

async function recordSensorOnlineIfFresh(tankId, reading) {
  const assignment = await getActiveAssignedSensorOwner(tankId);
  // Firestore Rules validate assignment provenance on direct ESP writes.
  if (!assignment) return;
  const capturedAtMs = parseTimestampMillis(
    reading.recorded_at ?? reading.captured_at_ms,
  );
  const ageMs = Date.now() - capturedAtMs;
  if (!Number.isFinite(capturedAtMs) || ageMs < -60_000 ||
      ageMs > SENSOR_STALE_MS) return;

  const shouldNotify = await transitionSensorConnection(
    assignment.uid, tankId, "online",
  );
  if (shouldNotify) {
    await notifySensorConnection(
      assignment.uid, tankId, "online", `online_${capturedAtMs}`,
    );
  }
}

const { TERMINAL_OUTCOMES, scheduleOutcomePatch } = require("./feeding/feeder_outcome");
const { deliverFeederNotificationOnce } = require("./feeding/feeder_delivery");

exports.onFeederLogCreate = functions.runWith({failurePolicy: true}).region("asia-southeast1").firestore
  .document("tanks/{tankId}/feeder_logs/{logId}")
  .onCreate(async (snap, context) => {
    const data = snap.data() || {};
    // Backfilled logs use deterministic `backup_` document IDs. Do not treat
    // imported history as a new feeding event or send a push notification.
    if (String(context.params.logId || "").startsWith("backup_")) return null;
    const status = String(data.status || "").trim().toLowerCase();
    if (!TERMINAL_OUTCOMES.has(status)) return null;

    try {
      const { tankId, logId } = context.params;
      const hasScheduleKey = typeof data.schedule_key === "string" &&
        data.schedule_key.length > 0 && !data.schedule_key.includes("/");
      const isAutoOutcome = data.type === "auto" && hasScheduleKey;
      // Only the final Feed Now top-up carries a schedule key. Partial doses
      // stay plain manual logs and must not close an automatic schedule.
      const isManualCover = data.type === "manual" && hasScheduleKey &&
        status === "completed" &&
        String(data.trigger_source || "").toLowerCase() === "manual_request";
      if (isAutoOutcome || isManualCover) {
        const scheduleRef = firestoreDb.collection("tanks").doc(tankId)
          .collection("feeder_schedules").doc(data.schedule_key);
        await firestoreDb.runTransaction(async (transaction) => {
          const schedule = await transaction.get(scheduleRef);
          if (!schedule.exists) return; // Do not resurrect a deleted schedule.
          const patch = scheduleOutcomePatch(schedule.data(), data, {
            allowManualCover: isManualCover,
          });
          if (patch) transaction.update(scheduleRef, patch);
        });
      }
      // Status reconciliation is independent of notification preferences.
      if (status !== "completed" && status !== "skipped_insufficient") return null;
      const tankSnap = await firestoreDb.collection("tanks").doc(tankId).get();
      const ownerUid = tankSnap.exists ? (tankSnap.data() || {}).owner_uid : null;
      if (!ownerUid) return null;

      const prefs = await getUserPreferences(ownerUid);
      if (prefs.feeding === false) return null;

      const requested = Number(data.requested_grams);
      const requestedText = Number.isFinite(requested)
        ? `${requested.toFixed(0)} g requested dose`
        : "the requested dose";
      const feedLevel = Number(data.feed_level_before);
      const source = String(data.type || "").toLowerCase() === "manual"
        ? "Manual feeding"
        : "Scheduled feeding";

      let title;
      let body;
      if (status === "completed") {
        title = "Feeding Completed";
        body = `${source} cycle completed (${requestedText}).`;
      } else {
        title = "Feeding Skipped";
        const levelText = Number.isFinite(feedLevel)
          ? `the feed level was ${feedLevel.toFixed(0)}%`
          : "the feed level was at its critical threshold";
        body = `${source} was skipped because ${levelText}. Refill the hopper before the next feeding.`;
      }

      await deliverFeederNotificationOnce({
        db: firestoreDb, tankId, logId, uid: ownerUid,
        type: status === "completed" ? "feeding" : "warning",
        title, body,
        timestamp: () => admin.firestore.FieldValue.serverTimestamp(),
        send: () => sendPush(ownerUid, {
        notification: { title, body },
        data: {
          feeding: "true",
          feederStatus: status,
          tankId,
          logId,
        },
        }, "feeding"),
      });
    } catch (e) {
      functions.logger.error("onFeederLogCreate error:", e.message);
      throw e;
    }
    return null;
  });

exports.onSensorUpdate = functions.runWith({failurePolicy: true}).region("asia-southeast1").firestore
  .document("tanks/{tankId}/sensor_readings/latest")
  .onWrite(async (change, context) => {
    const afterData = change.after.exists ? change.after.data() : null;
    const beforeData = change.before.exists ? change.before.data() : null;
    if (!afterData) return null;

    try {
      const { tankId } = context.params;
      await recordSensorOnlineIfFresh(tankId, afterData);
      const tankSnap = await firestoreDb.collection("tanks").doc(tankId).get();
      const ownerUid = tankSnap.exists ? (tankSnap.data() || {}).owner_uid : null;
      if (!ownerUid) return null;

      const thresholds = {};
      const sensorsSnap = await firestoreDb.collection("tanks").doc(tankId)
        .collection("sensors").get();
      sensorsSnap.forEach((doc) => {
        const data = doc.data() || {};
        thresholds[doc.id] = {
          min: data.min_value,
          max: data.max_value,
          low: data.low_value ?? data.min_value,
          critical: data.critical_value,
        };
      });

      // --- Persistent state tracking -----------------------------------------
      // Compare against the LAST ALERTED state stored in Firestore, not just
      // the Firestore before/after snapshot. This prevents:
      //   • Cold-start re-alerts (function instance restart loses in-memory state)
      //   • Threshold-bouncing spam (sensor oscillates around the alert boundary)
      // -------------------------------------------------------------------------
      const storedStates = await getSensorAlertState(ownerUid, tankId);
      const now = Date.now();
      const realChanges = [];
      const stateUpdates = {};

      for (const sensorName of Object.keys(SENSOR_MAP)) {
        const svcKey = SENSOR_MAP[sensorName];
        const value = sensorValue(sensorName, afterData);
        if (value === null) continue;

        const stored = storedStates[svcKey] || {};
        const prevState = stored.state || "unknown";
        const prevDir   = stored.dir   || null;
        const newState = stateForSensor(sensorName, value, thresholds[sensorName], prevState);
        const lastAlertedAt = stored.alertedAt
          ? (typeof stored.alertedAt.toMillis === "function"
              ? stored.alertedAt.toMillis()
              : Number(stored.alertedAt))
          : 0;
        const newDir = newState.dir || null;

        // No change in state+direction → nothing to do
        if (newState.state === prevState && newDir === prevDir) continue;

        // Turbidity: only high-side alerts are actionable (low turbidity = clear water)
        if (svcKey === "turb") {
          const isHighAlert = ["critical", "warning"].includes(newState.state) && newDir === "high";
          const isHighResolved = newState.state === "normal" &&
            prevDir === "high" && ["critical", "warning"].includes(prevState);
          if (!isHighAlert && !isHighResolved) {
            // Update state silently — no push or inbox notification
            stateUpdates[svcKey] = { state: newState.state, dir: newDir, alertedAt: stored.alertedAt || null };
            continue;
          }
        }

        // Cooldown check — skip re-alert for non-critical states that are still
        // within their cooldown window. Critical escalations always bypass.
        const isCriticalEscalation =
          newState.state === "critical" ||
          (newState.state === "warning" && prevState === "critical"); // downgrade still needs update
        if (!isCriticalEscalation) {
          const cooldownMs = newState.state === "normal"
            ? SENSOR_COOLDOWN_MS.resolved
            : SENSOR_COOLDOWN_MS.warning;
          if (now - lastAlertedAt < cooldownMs) {
            // Still in cooldown: update stored state so direction is tracked
            // correctly, but carry over the original alertedAt timestamp.
            stateUpdates[svcKey] = { state: newState.state, dir: newDir, alertedAt: stored.alertedAt || null };
            continue;
          }
        }

        // Build the alert payload
        if (newState.state === "critical" || newState.state === "warning") {
          realChanges.push({ svcKey, val: value, threshold: newState.threshold, dir: newDir, state: newState.state });
        } else if (newState.state === "normal" && ["critical", "warning"].includes(prevState)) {
          realChanges.push({ svcKey, val: value, state: "resolved" });
        }

        // Mark new state + timestamp for this sensor
        stateUpdates[svcKey] = {
          state: newState.state,
          dir: newDir,
          alertedAt: admin.firestore.FieldValue.serverTimestamp(),
        };
      }

      if (realChanges.length > 0) {
        // Stable deduplication key: based on the TRANSITION itself + 5-min bucket.
        // Retries within the same 5-min window produce the same key, so
        // deliverNotificationOnce blocks duplicate push + inbox writes.
        const transitionKey = realChanges
          .map((c) => `${c.svcKey}:${c.state}:${c.dir || ""}`)
          .sort()
          .join("|");
        const bucket = Math.floor(now / (5 * 60 * 1000));
        const stableEventId = notificationEventId("sensor", tankId, `${transitionKey}:${bucket}`);
        await notifySensorChanges(ownerUid, realChanges, stableEventId);
      }

      // Persist updated sensor states (even if no alert fired, so direction is tracked)
      await updateSensorAlertState(ownerUid, tankId, stateUpdates);
    } catch (e) {
      functions.logger.error("onSensorUpdate error:", e.message);
      throw e;
    }
    return null;
  });

exports.onSensorThresholdUpdate = functions.runWith({failurePolicy: true}).region("asia-southeast1").firestore
  .document("tanks/{tankId}/sensors/{sensorName}")
  .onUpdate(async (change, context) => {
    try {
      const before = change.before.data() || {};
      const after = change.after.data() || {};
      if (
        before.min_value === after.min_value &&
        before.max_value === after.max_value &&
        before.low_value === after.low_value &&
        before.critical_value === after.critical_value
      ) {
        return null;
      }

      const { tankId, sensorName } = context.params;
      const svcKey = SENSOR_MAP[sensorName];
      if (!svcKey) return null;

      const [tankSnap, latestSnap] = await Promise.all([
        firestoreDb.collection("tanks").doc(tankId).get(),
        firestoreDb.collection("tanks").doc(tankId)
          .collection("sensor_readings").doc("latest").get(),
      ]);
      const ownerUid = tankSnap.exists ? (tankSnap.data() || {}).owner_uid : null;
      if (!ownerUid || !latestSnap.exists) return null;

      const stateChanges = thresholdStateChanges(sensorName, latestSnap.data(), {
        min: before.min_value,
        max: before.max_value,
        low: before.low_value ?? before.min_value,
        critical: before.critical_value,
      }, {
        min: after.min_value,
        max: after.max_value,
        low: after.low_value ?? after.min_value,
        critical: after.critical_value,
      });
      await notifySensorChanges(ownerUid, stateChanges,
        notificationEventId("sensor_threshold", tankId, context.eventId));
    } catch (e) {
      functions.logger.error("onSensorThresholdUpdate error:", e.message);
      throw e;
    }
    return null;
  });

exports.processFeeding = functions.region("asia-southeast1").pubsub
  .schedule("every 1 minutes")
  .onRun(async () => {
    try {
      const owner = await getCurrentHardwareOwner();
      if (!owner) return null;

      const tankRef = firestoreDb.collection("tanks").doc(owner.tankId);
      const schedules = await tankRef.collection("feeder_schedules").get();
      const prefs = await getUserPreferences(owner.uid);

      for (const schedule of schedules.docs) {
        const data = schedule.data() || {};
        const occurrence = feedingReminderOccurrence(data, Date.now());
        if (!occurrence) continue;
        const markerKey = `feed_${occurrence.dateKey}_${schedule.id}`;
        if (await readMarker(owner.uid, markerKey)) continue;
        if (prefs.feeding === false) continue;

        const body = feedingReminderBody(occurrence);
        await deliverNotificationOnce({
          db: firestoreDb,
          id: notificationEventId("feeding_reminder", owner.tankId,
            `${schedule.id}:${occurrence.occurrenceAtMs}`),
          uid: owner.uid,
          type: "reminder",
          title: "Feeding Reminder",
          body,
          timestamp: () => admin.firestore.FieldValue.serverTimestamp(),
          send: () => sendPush(owner.uid, {
            notification: { title: "Feeding Reminder", body },
            data: { feeding: "true" },
          }, "feeding"),
        });
        await saveMarker(owner.uid, markerKey, Date.now());
      }
    } catch (e) {
      functions.logger.error("processFeeding error:", e.message);
    }
    return null;
  });

function sameManilaDay(aMs, bMs) {
  const a = new Date(aMs + MANILA_OFFSET_MS);
  const b = new Date(bMs + MANILA_OFFSET_MS);
  return a.getUTCFullYear() === b.getUTCFullYear() &&
    a.getUTCMonth() === b.getUTCMonth() &&
    a.getUTCDate() === b.getUTCDate();
}

exports.processSampling = functions.region("asia-southeast1").pubsub
  .schedule("every 1 minutes")
  .onRun(async () => {
    try {
      // Sampling is a production-record reminder, not a hardware event.
      // Evaluate every active tank so a missing/reassigned ESP can never
      // suppress a due owner's in-app or push notification.
      const tanks = await firestoreDb.collection("tanks")
        .where("is_initialized", "==", true)
        .get();
      await Promise.allSettled(tanks.docs.map(async (tankSnap) => {
        const config = tankSnap.data() || {};
        const ownerUid = typeof config.owner_uid === "string"
          ? config.owner_uid.trim()
          : "";
        if (!ownerUid) return;

        const due = await getSamplingDue(tankSnap.id, ownerUid);
        if (!due) return;
        const payload = await writeSamplingNotification(ownerUid, due.daysSince);
        if (payload) {
          await sendPush(ownerUid, {
            notification: { title: payload.title, body: payload.body },
            data: { sampling: "true" },
          }, "sampling");
        }
      }));
    } catch (e) {
      functions.logger.error("processSampling error:", e.message);
    }
    return null;
  });

// There is no Firestore write at the moment a device goes offline, so poll the
// currently assigned tank. State transitions are marker-backed to avoid sending
// the same outage alert on every scheduled run.
exports.checkSensorConnectivity = functions.region("asia-southeast1").pubsub
  .schedule("every 1 minutes")
  .onRun(async () => {
    try {
      const assignment = await getCurrentHardwareOwner();
      if (!assignment) return null;
      const activeAssignment = await getActiveAssignedSensorOwner(assignment.tankId);
      if (!activeAssignment) return null;

      const latestSnap = await firestoreDb.collection("tanks")
        .doc(assignment.tankId).collection("sensor_readings")
        .doc("latest").get();
      if (!latestSnap.exists) return null;
      const reading = latestSnap.data() || {};

      const capturedAtMs = parseTimestampMillis(
        reading.recorded_at ?? reading.captured_at_ms,
      );
      if (!Number.isFinite(capturedAtMs)) return null;
      const ageMs = Date.now() - capturedAtMs;
      if (ageMs < -60_000 || ageMs <= SENSOR_STALE_MS) return null;

      const shouldNotify = await transitionSensorConnection(
        assignment.uid, assignment.tankId, "offline",
      );
      if (shouldNotify) {
        await notifySensorConnection(
          assignment.uid,
          assignment.tankId,
          "offline",
          `offline_${capturedAtMs}`,
        );
      }
    } catch (e) {
      functions.logger.error("checkSensorConnectivity error:", e.message);
    }
    return null;
  });

async function getSamplingDue(tankId, ownerUid) {
  const now = Date.now();
  let lastSampleTs = null;
  try {
    const tankSnap = await firestoreDb.collection("tanks").doc(tankId).get();
    if (!tankSnap.exists || (tankSnap.data() || {}).owner_uid !== ownerUid) return null;
    const config = tankSnap.data() || {};
    if (config.is_initialized !== true) return null;

    const currentBatchId = config.current_batch_id || "";
    if (currentBatchId) {
      const batchRef = firestoreDb.collection("tanks").doc(tankId)
        .collection("batches").doc(currentBatchId);
      const batchSnap = await batchRef.get();
      if (batchSnap.exists) {
        const batchData = batchSnap.data() || {};
        if (batchData.batch_status && batchData.batch_status !== "active") {
          return null;
        }
        const initialCount = Number(batchData.initial_count);
        const hasPopulationTotals = Number.isFinite(initialCount) &&
          Number.isFinite(Number(batchData.total_mortality)) &&
          Number.isFinite(Number(batchData.harvest_count));
        const currentCount = hasPopulationTotals
          ? Math.max(
            0,
            initialCount - Number(batchData.total_mortality) -
              Number(batchData.harvest_count),
          )
          : Number(batchData.current_count);
        if (Number.isFinite(currentCount) && currentCount <= 0) return null;

        // Only inspect the newest Timestamp and newest legacy numeric epoch.
        // Firestore sorts numbers and Timestamps in separate type groups, so
        // taking just one unfiltered limit(1) result could pick the wrong
        // record while old epoch values and newer Timestamps coexist.
        const weeklyRef = batchRef.collection("sampling_records")
          .where("is_baseline", "==", false);
        const [timestampLatest, numericLatest] = await Promise.all([
          weeklyRef.orderBy("sampling_date", "desc").limit(1).get(),
          weeklyRef.where("sampling_date", ">=", 0)
            .where("sampling_date", "<=", Number.MAX_SAFE_INTEGER)
            .orderBy("sampling_date", "desc").limit(1).get(),
        ]);

        let latestSampleMs = -1;
        for (const snap of [timestampLatest, numericLatest]) {
          if (snap.empty) continue;
          const ms = parseTimestampMillis(snap.docs[0].data().sampling_date);
          if (Number.isFinite(ms) && ms > latestSampleMs) {
            latestSampleMs = ms;
            lastSampleTs = snap.docs[0].data().sampling_date;
          }
        }
        if (!lastSampleTs) {
          lastSampleTs = (batchSnap.data() || {}).stocking_date || null;
        }
      }
    }
  } catch (e) {
    functions.logger.error(`getSamplingDue error for ${tankId}:`, e.message);
    return null;
  }

  if (!lastSampleTs) return null;
  const anchorMs = parseTimestampMillis(lastSampleTs);
  if (!Number.isFinite(anchorMs)) return null;
  const mn = new Date(now + MANILA_OFFSET_MS);
  const an = new Date(anchorMs + MANILA_OFFSET_MS);
  const today0 = Date.UTC(mn.getUTCFullYear(), mn.getUTCMonth(), mn.getUTCDate());
  const anchor0 = Date.UTC(an.getUTCFullYear(), an.getUTCMonth(), an.getUTCDate());
  const daysSince = Math.floor((today0 - anchor0) / 86400000);
  return daysSince >= 7 ? { daysSince, lastSampleTs } : null;
}

async function writeSamplingNotification(targetUid, daysSince) {
  const markerKey = "sampling_reminder_crayfish";
  const marker = await readMarker(targetUid, markerKey);
  const nowMs = Date.now();
  if (marker && typeof marker.value === "number" && sameManilaDay(marker.value, nowMs)) {
    return null;
  }

  const manilaNow = new Date(nowMs + MANILA_OFFSET_MS);
  const manilaHour = manilaNow.getUTCHours();
  // Primary slots are 8:00 and 14:00 Manila. Before 8 AM we skip WITHOUT
  // saving the marker, so the first run at/after 8 AM sends — and any missed
  // or failed 8 AM/2 PM run is caught up by a later run the same day.
  if (manilaHour < 8) return null;
  const dateKey = manilaNow.toISOString().slice(0, 10);
  const isMorning = manilaHour === 8;
  let title = "Crayfish Sampling Reminder";
  let body;
  if (daysSince === 7) {
    body = isMorning
      ? "It's been 7 days since your last sampling. Time to record today's growth data!"
      : "Sampling due today — record your weekly growth data before the day ends!";
  } else {
    const overdue = daysSince - 7;
    body = `⚠️ Sampling OVERDUE by ${overdue} day${overdue > 1 ? "s" : ""} — please record growth data as soon as possible!`;
    title = "Sampling Overdue";
  }

  // Deterministic per-user daily ID: if the marker write below ever fails,
  // the next run overwrites this same doc instead of creating a duplicate.
  // Safe from client squatting — clients cannot create inbox docs (rules).
  await writeNotification(targetUid, {
    docId: `sampling_${targetUid}_${dateKey}`,
    type: "reminder",
    title,
    message: body,
  });
  await saveMarker(targetUid, markerKey, nowMs);
  return { title, body };
}

exports.onAutoActuatorLogCreate = functions.runWith({failurePolicy: true}).region("asia-southeast1").firestore
  .document("tanks/{tankId}/actuator_logs/{logId}")
  .onCreate(async (snap, context) => {
    const data = snap.data() || {};
    const action = String(data.action || "");
    if (!action.includes("(AUTO)")) return null;

    const { tankId, logId } = context.params;
    const tankSnap = await firestoreDb.collection("tanks").doc(tankId).get();
    if (!tankSnap.exists) return null;
    const ownerUid = String((tankSnap.data() || {}).owner_uid || "").trim();
    if (!ownerUid) return null;

    const userSnap = await firestoreDb.collection("users").doc(ownerUid).get();
    const userData = userSnap.exists ? (userSnap.data() || {}) : {};
    if (String(userData.role || "owner").toLowerCase() === "admin") return null;
    if (String(userData.status || "active").toLowerCase() === "disabled") return null;

    const actuatorId = String(data.actuator_type || "");
    const labels = { aerator1: "Aerator 1", aerator2: "Aerator 2", pump: "Water Pump" };
    const label = labels[actuatorId] || actuatorId || "Actuator";
    const turnedOn = action.includes("Switched ON");
    const turnedOff = action.includes("Switched OFF");
    if (!turnedOn && !turnedOff) return null;

    const title = `${label} turned ${turnedOn ? "ON" : "OFF"}`;
    let body = action.replace(
      /^Switched (?:ON|OFF)(?:\s*\(AUTO\))?\s*[-–—]\s*[^–—-]+?\s*[-–—]\s*/,
      "",
    );
    if (body === action) {
      body = action.replace(/^Switched (?:ON|OFF)(?:\s*\(AUTO\))?\s*[-–—]\s*/, "");
    }

    await deliverNotificationOnce({
      db: firestoreDb,
      id: notificationEventId("actuator", tankId, logId),
      uid: ownerUid,
      type: "operational",
      title,
      body,
      timestamp: () => admin.firestore.FieldValue.serverTimestamp(),
      send: () => sendPush(ownerUid, {
        notification: { title, body },
        data: { operational: "true", critical: "false" },
      }, "operational"),
    });
    return null;
  });

exports.resetDailyScheduleGrams = functions.region("asia-southeast1").pubsub
  .schedule("0 0 * * *")
  .timeZone("Asia/Manila")
  .onRun(async () => {
    const tanksSnap = await firestoreDb.collection("tanks").get();
    const batch = firestoreDb.batch();
    let count = 0;
    for (const tankDoc of tanksSnap.docs) {
      const schedSnap = await tankDoc.ref.collection("feeder_schedules").get();
      for (const sDoc of schedSnap.docs) {
        const data = sDoc.data() || {};
        if (typeof data.base_grams === "number" && data.grams !== data.base_grams) {
          batch.update(sDoc.ref, { grams: data.base_grams });
          count++;
        }
      }
    }
    if (count > 0) await batch.commit();
    console.log(`resetDailyScheduleGrams: restored ${count} schedule(s)`);
    return null;
  });
