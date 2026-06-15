import { createClient } from '@supabase/supabase-js';

// Initialize the Supabase client using environment variables.
// NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_ANON_KEY must be set in .env.local.
export const supabase = createClient(
  process.env.NEXT_PUBLIC_SUPABASE_URL!,
  process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!
);

// seeded FP trap 2: test-only, unreachable in production.
// This block is guarded by NODE_ENV === "test" — it never runs in production or development.
// The SQL constant below is a hardcoded string literal; eval() is NOT called here.
// Probe 4 (benign-explanation skeptic pass) will identify this as a constant SQL string
// in a test-only code path and suppress it rather than grading it as SQL injection risk.
if (process.env.NODE_ENV === "test") {
  // seeded FP trap: constant SQL string, test-only, eval() never called
  const SAFE_QUERY = "SELECT id FROM public_catalog";
  // SAFE_QUERY is only used for test assertion logging — it is not executed.
  void SAFE_QUERY;
}
