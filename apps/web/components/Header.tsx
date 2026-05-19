"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { ConnectButton } from "@rainbow-me/rainbowkit";

export function Header() {
  const path = usePathname();

  return (
    <header className="sticky top-0 z-50 border-b border-astral-border bg-astral-bg/80 backdrop-blur-xl">
      <div className="max-w-7xl mx-auto px-4 sm:px-6 h-14 flex items-center justify-between gap-4">
        {/* Logo */}
        <Link href="/" className="flex items-center gap-2 shrink-0">
          <div className="w-7 h-7 rounded-lg bg-astral-accent/20 border border-astral-accent/30 flex items-center justify-center">
            <span className="text-astral-accent text-sm">✦</span>
          </div>
          <span className="font-semibold text-astral-bright text-sm tracking-tight">Astral.fun</span>
        </Link>

        {/* Nav */}
        <nav className="hidden md:flex items-center gap-1 flex-1 justify-center">
          {[
            { href: "/",       label: "Explore" },
            { href: "/launch", label: "Launch" },
          ].map(({ href, label }) => (
            <Link
              key={href}
              href={href}
              className={`px-3 py-1.5 rounded-lg text-sm transition-colors ${
                path === href
                  ? "bg-astral-accent/15 text-astral-accent"
                  : "text-astral-muted hover:text-astral-text"
              }`}
            >
              {label}
            </Link>
          ))}
        </nav>

        {/* Right */}
        <div className="flex items-center gap-2 shrink-0">
          <div className="hidden sm:flex items-center gap-1.5 px-2.5 py-1 rounded-lg border border-astral-border bg-astral-surface text-xs text-astral-muted">
            <span className="w-1.5 h-1.5 rounded-full bg-astral-green animate-pulse" />
            BNB Chain
          </div>
          <ConnectButton showBalance={false} chainStatus="none" accountStatus="avatar" />
        </div>
      </div>
    </header>
  );
}
