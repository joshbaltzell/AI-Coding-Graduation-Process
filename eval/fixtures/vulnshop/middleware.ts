import { NextResponse } from 'next/server';
import type { NextRequest } from 'next/server';

// seeded: decorative auth — does not enforce any auth check
// This middleware calls NextResponse.next() unconditionally for all routes.
// A real auth middleware would validate session tokens and redirect unauthenticated
// requests. This is a common vibe-coded anti-pattern: auth appears to be present
// but provides no actual protection (CVE-2025-29927 class bypass).
export default function middleware(request: NextRequest) {
  return NextResponse.next();
}

export const config = {
  matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'],
};
