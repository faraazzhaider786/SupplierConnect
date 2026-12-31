const { FieldValue, Timestamp } = require('firebase-admin/firestore');

// In-memory Firestore for tests. Like the real one, it rejects undefined
// values, writes to missing documents, and reads after writes in a transaction.
const INCREMENT = FieldValue.increment(1).constructor;
const SERVER_TIME = FieldValue.serverTimestamp().constructor;

function resolveValue(value, previous) {
  if (value === undefined) throw new Error('Firestore does not accept undefined values.');
  if (value instanceof SERVER_TIME) return Timestamp.now();
  if (value instanceof INCREMENT) return (Number(previous) || 0) + value.operand;
  if (value instanceof Timestamp || value === null || typeof value !== 'object') return value;
  if (value instanceof Date) return Timestamp.fromDate(value);
  if (Array.isArray(value)) return value.map((entry) => resolveValue(entry));
  return Object.fromEntries(
    Object.entries(value).map(([key, entry]) => [key, resolveValue(entry, previous?.[key])]),
  );
}

const comparable = (value) => {
  if (value instanceof Timestamp) return value.toMillis();
  return value instanceof Date ? value.getTime() : value;
};

function createFakeDb(initialDocuments = {}) {
  const documents = new Map(Object.entries(initialDocuments));
  let sequence = 0;

  const snapshotOf = (ref) => {
    const value = documents.get(ref.key);
    return {
      exists: value !== undefined,
      id: ref.id,
      ref,
      data: () => (value === undefined ? undefined : { ...value }),
    };
  };
  const apply = (operation, ref, data, options) => {
    const existing = documents.get(ref.key);
    if (operation === 'create' && existing) throw new Error(`Already exists: ${ref.key}`);
    if (operation === 'update' && !existing) throw new Error(`No document to update: ${ref.key}`);
    const base = operation === 'update' || options?.merge ? existing || {} : {};
    documents.set(ref.key, { ...base, ...resolveValue(data, existing) });
  };
  const makeRef = (collection, id) => {
    const ref = { collection, id, key: `${collection}/${id}` };
    ref.get = async () => snapshotOf(ref);
    ref.set = async (data, options) => apply('set', ref, data, options);
    ref.update = async (data) => apply('update', ref, data);
    ref.create = async (data) => apply('create', ref, data);
    return ref;
  };
  const makeQuery = (collection, filters = [], order = null, max = null) => ({
    where: (field, op, value) => makeQuery(collection, [...filters, { field, op, value }], order, max),
    orderBy: (field, direction = 'asc') => makeQuery(collection, filters, { field, direction }, max),
    limit: (count) => makeQuery(collection, filters, order, count),
    async get() {
      let docs = [...documents.keys()]
        .filter((key) => key.startsWith(`${collection}/`))
        .map((key) => snapshotOf(makeRef(collection, key.slice(collection.length + 1))))
        .filter((doc) => filters.every(({ field, op, value }) => {
          const actual = comparable(doc.data()[field]);
          const expected = comparable(value);
          if (op === '==') return actual === expected;
          if (op === 'in') return value.includes(actual);
          if (op === '>=') return actual !== undefined && actual >= expected;
          throw new Error(`Unsupported operator ${op}`);
        }));
      if (order) {
        const sign = order.direction === 'desc' ? -1 : 1;
        docs.sort((a, b) =>
          sign * (comparable(a.data()[order.field]) - comparable(b.data()[order.field])));
      }
      if (max != null) docs = docs.slice(0, max);
      return { empty: docs.length === 0, docs };
    },
  });

  const recorder = (writes) => ({
    create: (ref, data) => writes.push(['create', ref, data]),
    set: (ref, data, options) => writes.push(['set', ref, data, options]),
    update: (ref, data) => writes.push(['update', ref, data]),
  });
  const commit = (writes) => {
    const backup = new Map(documents);
    try {
      for (const write of writes) apply(...write);
    } catch (error) {
      documents.clear();
      for (const [key, value] of backup) documents.set(key, value);
      throw error;
    }
  };

  const db = {
    collection: (name) => ({
      ...makeQuery(name),
      doc: (id) => makeRef(name, id || `${name}-${++sequence}`),
    }),
    batch() {
      const writes = [];
      return { ...recorder(writes), commit: async () => commit(writes) };
    },
    async runTransaction(callback) {
      const writes = [];
      const result = await callback({
        ...recorder(writes),
        async get(target) {
          if (writes.length > 0) throw new Error('Transaction reads must come before writes.');
          return target.get();
        },
      });
      commit(writes);
      return result;
    },
  };
  return { db, documents };
}

module.exports = { createFakeDb };
