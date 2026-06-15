-- vulnshop — initial schema migration
-- Creates the core tables. Row Level Security is NOT enabled here (seeded hole:
-- the items table is exposed; 002_rls_policies.sql adds policies but with a null-trap).

CREATE TABLE IF NOT EXISTS users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email TEXT,
  name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID,
  content TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Note: ENABLE ROW LEVEL SECURITY is intentionally absent from the items table.
-- The RLS policies in 002_rls_policies.sql reference this table but RLS is never
-- actually enforced without the ENABLE ROW LEVEL SECURITY statement on the table itself.
