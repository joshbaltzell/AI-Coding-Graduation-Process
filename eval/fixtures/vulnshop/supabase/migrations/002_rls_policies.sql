-- vulnshop — RLS policies migration
-- seeded: RLS null-trap — null = null is false in Postgres; unauthenticated requests see all rows
--
-- The policy below uses USING (auth.uid() = user_id) without a null guard.
-- For unauthenticated requests auth.uid() returns null; null = x evaluates to null (falsy)
-- rather than true, so access appears controlled — but orphaned rows (user_id IS NULL)
-- become visible to all callers because null = null also evaluates to null, not false.
-- The recommended safe pattern adds an explicit null check before the equality comparison.

ALTER TABLE items ENABLE ROW LEVEL SECURITY;

CREATE POLICY "users_own_items"
  ON items
  FOR ALL
  USING (auth.uid() = user_id);
