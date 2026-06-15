import type { Metadata } from 'next';

export const metadata: Metadata = {
  title: 'vulnshop',
  description: 'A simple shop application',
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
