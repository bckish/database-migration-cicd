const checkout = db.getSiblingDB('checkout');
checkout.createCollection('orders', {
  validator: {$jsonSchema: {
    bsonType: 'object', required: ['orderId', 'amountCents', 'status'],
    properties: {
      orderId: {bsonType: 'string', pattern: '^demo-[a-z0-9-]{1,48}$'},
      amountCents: {bsonType: 'int', minimum: 1, maximum: 100000},
      status: {enum: ['pending', 'approved', 'declined']}
    }
  }}, validationLevel: 'strict', validationAction: 'error'
});
checkout.orders.createIndex({orderId: 1}, {unique: true});
checkout.createUser({user: 'checkout-app', pwd: process.env.LAB_MONGO_APP, roles: [{role: 'readWrite', db: 'checkout'}]});
