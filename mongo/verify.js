const checkout = db.getSiblingDB('checkout');
function require(condition, message) { if (!condition) throw new Error(message); }
function expectCode(fn, code) {
  try { fn(); } catch (error) { require(error.code === code, 'unexpected Mongo error code'); return; }
  throw new Error('expected operation to be rejected');
}
if (process.env.VERIFY_MODE === 'write') {
  checkout.orders.insertOne({orderId: 'demo-001', amountCents: Int32(125), status: 'pending'});
  expectCode(() => checkout.orders.insertOne({orderId: 'demo-001', amountCents: Int32(125), status: 'pending'}), 11000);
  expectCode(() => checkout.orders.insertOne({orderId: 'demo-002', amountCents: Int32(-1), status: 'pending'}), 121);
  expectCode(() => checkout.orders.insertOne({orderId: 'demo-003', amountCents: Int32(125), status: 'invalid'}), 121);
  require(checkout.orders.updateOne({orderId: 'demo-001', status: 'pending'}, {$set: {status: 'approved'}}).modifiedCount === 1, 'status transition missing');
  expectCode(() => db.getSiblingDB('unrelated').orders.findOne({}), 13);
} else if (process.env.VERIFY_MODE !== 'read') {
  throw new Error('invalid verification mode');
}
const row = checkout.orders.findOne({orderId: 'demo-001'});
require(row && Number(row.amountCents) === 125 && row.status === 'approved', 'synthetic row not preserved');
require(checkout.orders.countDocuments({}) === 1, 'unexpected stored records');
print('PASS: scoped application user, schema, unique index and stored status verified');
