const { FieldValue } = require('firebase-admin/firestore');

// In-app notifications. Written with the business change they describe, so a
// notification never exists for something that did not happen.
function buildNotification({ recipientUid, type, title, body, orderId, proposalId }) {
  return {
    recipientUid,
    type,
    title,
    body,
    ...(orderId ? { orderId } : {}),
    ...(proposalId ? { proposalId } : {}),
    read: false,
    createdAt: FieldValue.serverTimestamp(),
  };
}

function addNotification(db, transaction, details) {
  transaction.create(
    db.collection('notifications').doc(),
    buildNotification(details),
  );
}

module.exports = { addNotification, buildNotification };
