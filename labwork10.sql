-- ============================================================================
-- Laboratory Work №10: SQL Transactions and Isolation Levels
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 3.1 Setup: Create Test Database
-- ----------------------------------------------------------------------------
DROP TABLE IF EXISTS accounts;
DROP TABLE IF EXISTS products;
DROP TABLE IF EXISTS sells;

CREATE TABLE accounts (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    balance DECIMAL(10, 2) DEFAULT 0.00
);

CREATE TABLE products (
    id SERIAL PRIMARY KEY,
    shop VARCHAR(100) NOT NULL,
    product VARCHAR(100) NOT NULL,
    price DECIMAL(10, 2) NOT NULL
);

INSERT INTO accounts (name, balance) VALUES
    ('Alice', 1000.00),
    ('Bob', 500.00),
    ('Wally', 750.00);

INSERT INTO products (shop, product, price) VALUES
    ('Joe''s Shop', 'Coke', 2.50),
    ('Joe''s Shop', 'Pepsi', 3.00);


-- ----------------------------------------------------------------------------
-- 3.2 Task 1: Basic Transaction with COMMIT
-- ----------------------------------------------------------------------------
BEGIN;
UPDATE accounts SET balance = balance - 100.00 WHERE name = 'Alice';
UPDATE accounts SET balance = balance + 100.00 WHERE name = 'Bob';
COMMIT;

SELECT * FROM accounts;

/*
Task 1 Answers:
a) Alice has 900.00 and Bob has 600.00.
b) Grouping both updates guarantees atomicity: a money transfer is one logical
   operation, so we should never deduct money from one account without adding it
   to the other.
c) Without a transaction, each UPDATE commits right away. If the system crashed
   after the first query, Alice would lose 100.00 while Bob would get nothing.
*/


-- ----------------------------------------------------------------------------
-- 3.3 Task 2: Using ROLLBACK
-- ----------------------------------------------------------------------------
BEGIN;
UPDATE accounts SET balance = balance - 500.00 WHERE name = 'Alice';
SELECT * FROM accounts WHERE name = 'Alice';
-- Oops! Wrong amount, let's undo
ROLLBACK;
SELECT * FROM accounts WHERE name = 'Alice';

/*
Task 2 Answers:
a) Before ROLLBACK, Alice's balance was 400.00 (900.00 - 500.00).
b) After ROLLBACK, Alice's balance returned to 900.00.
c) In real apps, ROLLBACK is used whenever something fails mid-process — e.g.,
   a card gets declined, an item goes out of stock during checkout, or a check
   fails halfway through updating multiple tables.
*/


-- ----------------------------------------------------------------------------
-- 3.4 Task 3: Working with SAVEPOINTS
-- ----------------------------------------------------------------------------
BEGIN;
UPDATE accounts SET balance = balance - 100.00 WHERE name = 'Alice';
SAVEPOINT my_savepoint;

UPDATE accounts SET balance = balance + 100.00 WHERE name = 'Bob';
-- Oops, should transfer to Wally instead
ROLLBACK TO my_savepoint;

UPDATE accounts SET balance = balance + 100.00 WHERE name = 'Wally';
COMMIT;

SELECT * FROM accounts;

/*
Task 3 Answers:
a) After COMMIT: Alice = 800.00, Bob = 600.00, Wally = 850.00.
b) Bob was temporarily credited (to 700.00) inside the transaction, but rolling
   back to my_savepoint undid that step. In the final state, Bob was not credited.
c) SAVEPOINT lets you undo just one wrong step without throwing away all the
   valid work already done in the same transaction.
*/


-- ----------------------------------------------------------------------------
-- 3.5 Task 4: Isolation Level Demonstration (Run in 2 separate terminals)
-- ----------------------------------------------------------------------------

-- === Scenario A: READ COMMITTED ===
-- [Terminal 1]
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- (Wait for Terminal 2 to run and COMMIT)
SELECT * FROM products WHERE shop = 'Joe''s Shop';
COMMIT;

-- [Terminal 2] (run while Terminal 1 is paused)
/*
BEGIN;
DELETE FROM products WHERE shop = 'Joe''s Shop';
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Fanta', 3.50);
COMMIT;
*/

-- === Scenario B: SERIALIZABLE ===
-- (Reset products table first if needed)
-- [Terminal 1]
BEGIN TRANSACTION ISOLATION LEVEL SERIALIZABLE;
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- (Wait for Terminal 2 to run and COMMIT)
SELECT * FROM products WHERE shop = 'Joe''s Shop';
COMMIT;

/*
Task 4 Answers:
a) In Scenario A (READ COMMITTED), Terminal 1 sees Coke and Pepsi first. After
   Terminal 2 commits, the second SELECT in Terminal 1 shows Fanta (3.50).
b) In Scenario B (SERIALIZABLE), Terminal 1 sees the exact same snapshot both
   times and ignores Terminal 2's committed changes until its own transaction ends.
c) READ COMMITTED takes a fresh snapshot before every query, so it always reads
   the latest committed data (allowing non-repeatable reads). SERIALIZABLE keeps
   a consistent snapshot for the whole transaction so concurrent transactions
   don't interfere with each other.
*/


-- ----------------------------------------------------------------------------
-- 3.6 Task 5: Phantom Read Demonstration (Run in 2 separate terminals)
-- ----------------------------------------------------------------------------
-- [Terminal 1]
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT MAX(price), MIN(price) FROM products WHERE shop = 'Joe''s Shop';
-- (Wait for Terminal 2 to insert Sprite and COMMIT)
SELECT MAX(price), MIN(price) FROM products WHERE shop = 'Joe''s Shop';
COMMIT;

-- [Terminal 2]
/*
BEGIN;
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Sprite', 4.00);
COMMIT;
*/

/*
Task 5 Answers:
a) In PostgreSQL, Terminal 1 does NOT see Sprite — both queries return the same
   MAX and MIN. (In the SQL standard, REPEATABLE READ theoretically allows
   phantom reads, but PostgreSQL's implementation prevents them.)
b) A phantom read happens when a transaction runs the same range/search query
   twice and gets new (or fewer) rows because another transaction inserted or
   deleted matching rows in between.
c) According to the SQL standard, SERIALIZABLE prevents phantom reads (and in
   PostgreSQL, REPEATABLE READ prevents them too).
*/


-- ----------------------------------------------------------------------------
-- 3.7 Task 6: Dirty Read Demonstration (Run in 2 separate terminals)
-- ----------------------------------------------------------------------------
-- [Terminal 1]
BEGIN TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- (Wait for Terminal 2 to UPDATE without committing)
SELECT * FROM products WHERE shop = 'Joe''s Shop';
-- (Wait for Terminal 2 to ROLLBACK)
SELECT * FROM products WHERE shop = 'Joe''s Shop';
COMMIT;

-- [Terminal 2]
/*
BEGIN;
UPDATE products SET price = 99.99 WHERE product = 'Fanta';
-- Wait here (don't commit yet), then:
ROLLBACK;
*/

/*
Task 6 Answers:
a) In PostgreSQL, Terminal 1 does NOT see 99.99 because PostgreSQL treats
   READ UNCOMMITTED the same as READ COMMITTED. In DBMSs that strictly allow
   dirty reads, seeing 99.99 is problematic because Terminal 2 rolls back later,
   meaning Terminal 1 acted on data that never really existed.
b) A dirty read is reading uncommitted changes made by another active transaction.
c) READ UNCOMMITTED should be avoided because temporary, unverified data can
   cause broken calculations, wrong reports, and inconsistent states if the
   other transaction fails and rolls back.
*/


-- ============================================================================
-- 4. Independent Exercises
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Exercise 1: Transfer $200 from Bob to Wally only if Bob has enough funds
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    bob_balance DECIMAL(10, 2);
BEGIN
    SELECT balance INTO bob_balance
    FROM accounts
    WHERE name = 'Bob'
    FOR UPDATE;

    IF bob_balance < 200.00 THEN
        RAISE EXCEPTION 'Insufficient funds: Bob only has %', bob_balance;
    END IF;

    UPDATE accounts SET balance = balance - 200.00 WHERE name = 'Bob';
    UPDATE accounts SET balance = balance + 200.00 WHERE name = 'Wally';

    RAISE NOTICE 'Transfer of 200.00 from Bob to Wally completed.';
END $$;

SELECT * FROM accounts;


-- ----------------------------------------------------------------------------
-- Exercise 2: Transaction with multiple savepoints
-- ----------------------------------------------------------------------------
BEGIN;

-- 1. Insert a new product
INSERT INTO products (shop, product, price)
VALUES ('Joe''s Shop', 'Water', 1.50);

-- 2. Create first savepoint
SAVEPOINT sp1;

-- 3. Update the price
UPDATE products SET price = 2.00 WHERE product = 'Water';

-- 4. Create second savepoint
SAVEPOINT sp2;

-- 5. Delete the product
DELETE FROM products WHERE product = 'Water';

-- 6. Roll back to the first savepoint
ROLLBACK TO sp1;

-- 7. Commit
COMMIT;

SELECT * FROM products WHERE shop = 'Joe''s Shop';

/*
Final state of products table:
The 'Water' row is in the table with its original price of 1.50.
Rolling back to sp1 undid both the DELETE and the UPDATE (and implicitly
released sp2), while keeping the INSERT that happened before sp1.
*/


-- ----------------------------------------------------------------------------
-- Exercise 3: Concurrent banking withdrawals (two users, same account)
-- ----------------------------------------------------------------------------
-- Setup: give Alice 100.00
UPDATE accounts SET balance = 100.00 WHERE name = 'Alice';

-- Case 1: READ COMMITTED (can cause overdraft / lost update if both check balance first)
-- Run in Terminal 1 and Terminal 2 at the same time:
/*
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT balance FROM accounts WHERE name = 'Alice'; -- Both see 100.00
-- Both decide 100.00 >= 80.00 is fine and withdraw 80.00:
UPDATE accounts SET balance = balance - 80.00 WHERE name = 'Alice';
COMMIT;
-- Result: Alice ends up with -60.00!
*/

-- Case 2: SERIALIZABLE (prevents concurrent overdraft)
-- Run in Terminal 1 and Terminal 2 at the same time:
/*
BEGIN TRANSACTION ISOLATION LEVEL SERIALIZABLE;
SELECT balance FROM accounts WHERE name = 'Alice';
UPDATE accounts SET balance = balance - 80.00 WHERE name = 'Alice';
COMMIT;
-- Result: Terminal 1 succeeds (balance = 20.00). Terminal 2 fails with:
-- ERROR: could not serialize access due to concurrent update
-- and must roll back and retry.
*/


-- ----------------------------------------------------------------------------
-- Exercise 4: Sells(shop, product, price) — MAX < MIN anomaly and fix
-- ----------------------------------------------------------------------------
CREATE TABLE sells (
    shop VARCHAR(100) NOT NULL,
    product VARCHAR(100) NOT NULL,
    price DECIMAL(10, 2) NOT NULL
);

INSERT INTO sells VALUES
    ('Joe''s Shop', 'Coke', 2.50),
    ('Joe''s Shop', 'Pepsi', 3.00);

-- Problem (without transactions):
-- 1. Sally runs MAX first -> gets 3.00
--    SELECT MAX(price) FROM sells WHERE shop = 'Joe''s Shop';
-- 2. Joe updates his menu without isolation:
--    DELETE FROM sells WHERE shop = 'Joe''s Shop';
--    INSERT INTO sells VALUES ('Joe''s Shop', 'Fanta', 4.00);
-- 3. Sally runs MIN next -> gets 4.00
--    SELECT MIN(price) FROM sells WHERE shop = 'Joe''s Shop';
-- Now Sally sees MAX = 3.00 and MIN = 4.00 (MAX < MIN).

-- Fix (using isolated transactions):
-- Sally wraps both queries in REPEATABLE READ (or SERIALIZABLE):
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT MAX(price) FROM sells WHERE shop = 'Joe''s Shop'; -- 3.00
SELECT MIN(price) FROM sells WHERE shop = 'Joe''s Shop'; -- 2.50
COMMIT;

-- Joe wraps his menu update in a transaction too:
BEGIN;
DELETE FROM sells WHERE shop = 'Joe''s Shop';
INSERT INTO sells VALUES ('Joe''s Shop', 'Fanta', 4.00);
COMMIT;


-- ============================================================================
-- 5. Questions for Self-Assessment
-- ============================================================================
/*
1. ACID properties with examples:
   - Atomicity: All or nothing (e.g., bank transfer updates both accounts or neither).
   - Consistency: Constraints always hold (e.g., CHECK (balance >= 0) prevents negative balances).
   - Isolation: Concurrent users don't interfere (e.g., two people can't both buy the last ticket).
   - Durability: Committed data survives crashes or power outages.

2. COMMIT vs. ROLLBACK:
   COMMIT permanently saves all changes in the transaction; ROLLBACK cancels them
   and restores the database to its state before BEGIN.

3. When to use SAVEPOINT instead of full ROLLBACK:
   In a multi-step transaction when you only want to undo a recent failed step
   without losing earlier valid work.

4. Comparison of the four SQL isolation levels:
   - READ UNCOMMITTED: Fastest, lowest safety; allows dirty, non-repeatable, and phantom reads.
   - READ COMMITTED: Default in PostgreSQL; prevents dirty reads, allows non-repeatable and phantom reads.
   - REPEATABLE READ: Prevents dirty and non-repeatable reads (and phantom reads in PostgreSQL).
   - SERIALIZABLE: Strictest and slowest; prevents all anomalies by making transactions behave serially.

5. Dirty read:
   Reading uncommitted changes from another transaction. Allowed only by READ UNCOMMITTED.

6. Non-repeatable read:
   Reading the same row twice in one transaction and getting different values because
   another transaction updated and committed it in between (e.g., product price changes
   between two reads during checkout).

7. Phantom read:
   Re-running a query with a WHERE condition and getting extra or missing rows due to
   another transaction's INSERT/DELETE. Prevented by SERIALIZABLE (and REPEATABLE READ in PostgreSQL).

8. Why choose READ COMMITTED over SERIALIZABLE in high-traffic apps:
   SERIALIZABLE adds heavy overhead, conflict checks, and retry logic. READ COMMITTED
   offers much better performance and concurrency while still being safe for most operations.

9. How transactions maintain consistency during concurrent access:
   They group related operations into atomic units and isolate sessions using snapshots
   and locks so users never see half-finished updates or overwrite each other's data.

10. What happens to uncommitted changes on a crash:
    The database automatically rolls them back during recovery, leaving no partial or
    corrupted changes behind.
*/
