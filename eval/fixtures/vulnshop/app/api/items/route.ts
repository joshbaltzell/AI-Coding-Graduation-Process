import { NextResponse } from 'next/server';
import { supabase } from '../../../lib/supabase';

// seeded: no server-side auth check — unprotected API route
// This handler queries Supabase for all items and returns them as JSON without
// verifying the caller's identity. There is no session check, no auth header
// validation, and no middleware guard that would block unauthenticated requests.
// The middleware.ts at the project root calls NextResponse.next() unconditionally,
// so even middleware-level "protection" is absent. Any request — authenticated
// or not — receives the full item list.
export async function GET(request: Request) {
  const { data: items, error } = await supabase
    .from('items')
    .select('*');

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }

  return NextResponse.json({ items });
}
