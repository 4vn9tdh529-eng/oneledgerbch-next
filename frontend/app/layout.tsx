import type { Metadata } from 'next';
import './globals.css';
export const metadata: Metadata = { title: 'OneLedger | Bulldog Holdings', description: 'Bulldog Consolidated Holdings accounting workspace' };
export default function RootLayout({ children }: { children: React.ReactNode }) {
  return <html lang="en"><body>{children}</body></html>;
}
