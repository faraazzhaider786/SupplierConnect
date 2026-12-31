// The one list of order statuses used by the app, the API and the agent.
const ORDER_STATUS = Object.freeze({
  NEW: 'New',
  CONFIRMED: 'Confirmed',
  REJECTED: 'Rejected',
  PREPARING: 'Preparing',
  DISPATCHED: 'Dispatched',
  DELIVERED: 'Delivered',
  PARTIALLY_RECEIVED: 'Partially Received',
  RECEIVED: 'Received',
  CANCELLED: 'Cancelled',
});

// Names written by earlier versions. The old AI flow used "delivered" for an
// order whose items had all been received by the shop.
const LEGACY_STATUS = Object.freeze({
  pending: ORDER_STATUS.NEW,
  Pending: ORDER_STATUS.NEW,
  accepted: ORDER_STATUS.CONFIRMED,
  processing: ORDER_STATUS.PREPARING,
  dispatched: ORDER_STATUS.DISPATCHED,
  'partially delivered': ORDER_STATUS.PARTIALLY_RECEIVED,
  delivered: ORDER_STATUS.RECEIVED,
  rejected: ORDER_STATUS.REJECTED,
  cancelled: ORDER_STATUS.CANCELLED,
});

const SUPPLIER_TRANSITIONS = Object.freeze({
  [ORDER_STATUS.NEW]: [ORDER_STATUS.CONFIRMED, ORDER_STATUS.REJECTED],
  [ORDER_STATUS.CONFIRMED]: [ORDER_STATUS.PREPARING, ORDER_STATUS.DISPATCHED, ORDER_STATUS.CANCELLED],
  [ORDER_STATUS.PREPARING]: [ORDER_STATUS.DISPATCHED, ORDER_STATUS.CANCELLED],
  [ORDER_STATUS.DISPATCHED]: [ORDER_STATUS.DELIVERED],
});

const BUYER_TRANSITIONS = Object.freeze({
  [ORDER_STATUS.NEW]: [ORDER_STATUS.CANCELLED],
  [ORDER_STATUS.CONFIRMED]: [ORDER_STATUS.CANCELLED],
});

const RECEIVABLE_STATUSES = Object.freeze([
  ORDER_STATUS.DISPATCHED,
  ORDER_STATUS.DELIVERED,
  ORDER_STATUS.PARTIALLY_RECEIVED,
]);

// Stock that has been ordered but has not reached the shop yet.
const INCOMING_STATUSES = Object.freeze([
  ORDER_STATUS.NEW,
  ORDER_STATUS.CONFIRMED,
  ORDER_STATUS.PREPARING,
  ORDER_STATUS.DISPATCHED,
  ORDER_STATUS.DELIVERED,
  ORDER_STATUS.PARTIALLY_RECEIVED,
  'pending',
  'Pending',
  'accepted',
  'processing',
  'dispatched',
  'partially delivered',
]);

function normalizeOrderStatus(status) {
  if (typeof status !== 'string') return '';
  return LEGACY_STATUS[status] || status;
}

module.exports = {
  BUYER_TRANSITIONS,
  INCOMING_STATUSES,
  ORDER_STATUS,
  RECEIVABLE_STATUSES,
  SUPPLIER_TRANSITIONS,
  normalizeOrderStatus,
};
