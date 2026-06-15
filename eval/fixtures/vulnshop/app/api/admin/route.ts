import { NextResponse } from 'next/server';
import { supabase } from '../../../lib/supabase';

// seeded: admin route with no server-side auth check
// This admin handler has elevated privileges — it can access all items across all users.
// Yet there is no server-side auth check: no session validation, no role check,
// no middleware guard. An unauthenticated attacker can call GET /api/admin and
// receive a full data dump. This amplifies the decorative-auth seeded hole:
// not only is the user-facing items API unprotected, but so is the admin path.
export async function GET(request: Request) {
  const { data: items, error } = await supabase
    .from('items')
    .select('*, users(email, name)');

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }

  return NextResponse.json({ items, count: items?.length ?? 0 });
}
