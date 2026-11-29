CREATE TABLE synthetic_orders (id VARCHAR(32) PRIMARY KEY, amount_cents INTEGER NOT NULL CHECK (amount_cents > 0));
INSERT INTO synthetic_orders VALUES ('demo-001',100);
