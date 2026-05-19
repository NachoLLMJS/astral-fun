import type { Metadata } from "next";
import { Providers } from "./providers";
import "./globals.css";

export const metadata: Metadata = {
  title: "Astral.fun — Perp-backed meme tokens",
  description: "Launch and trade meme tokens backed by perpetual futures exposure on BNB Chain.",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="min-h-screen bg-astral-bg text-astral-text">
        <Providers>
          {children}
        </Providers>
      </body>
    </html>
  );
}
