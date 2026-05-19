"use client";

import { useState } from "react";
import { usePublicClient } from "wagmi";
import { useQuery } from "@tanstack/react-query";
import { Header } from "@/components/Header";
import { TokenCard } from "@/components/TokenCard";
import { ADDRESSES, FactoryABI } from "@/lib/contracts";
import Link from "next/link";

type Launch = {
  token: `0x${string}`;
  pair: `0x${string}`;
  creator: `0x${string}`;
  underlyingAsset: `0x${string}`;
  direction: number;
  leverageTenths: number;
};
type Dir = "All" | "LONG" | "SHORT";

export default function HomePage() {
  const client = usePublicClient();
  const [dir, setDir] = useState<Dir>("All");

  const { data: launches, isLoading, error } = useQuery<Launch[]>({
    queryKey: ["launches", ADDRESSES.factory],
    queryFn: async () => {
      if (!client || !ADDRESSES.factory) return [];
      const logs = await client.getLogs({
        address: ADDRESSES.factory,
        event: {
          type: "event", name: "PairCreated",
          inputs: [
            { name: "token",          type: "address", indexed: true  },
            { name: "pair",           type: "address", indexed: true  },
            { name: "creator",        type: "address", indexed: true  },
            { name: "underlyingAsset", type: "address", indexed: false },
            { name: "direction",      type: "uint8",   indexed: false },
            { name: "leverageTenths", type: "uint8",   indexed: false },
          ],
        },
        fromBlock: 0n, toBlock: "latest",
      });
      return logs.map(l => l.args as Launch);
    },
    enabled: !!client && !!ADDRESSES.factory,
    refetchInterval: 12_000,
  });

  const noConfig = !ADDRESSES.factory;
  const filteredLaunches = launches?.filter(l => dir === "All" || (dir === "LONG" ? l.direction === 0 : l.direction === 1));

  return (
    <div className="min-h-screen bg-astral-bg">
      <Header />

      {/* ── Hero ─────────────────────────────────────────────────── */}
      <section className="relative overflow-hidden border-b border-astral-border">
        {/* Background glow */}
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[600px] h-[300px] bg-astral-accent/5 blur-[80px] rounded-full" />
        </div>

        <div className="max-w-7xl mx-auto px-4 sm:px-6 py-16 sm:py-20">
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-12 items-center">
            <div>
              <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full border border-astral-accent/20 bg-astral-accent/5 text-astral-accent text-xs mb-5">
                <span className="w-1.5 h-1.5 rounded-full bg-astral-accent animate-pulse" />
                BNB Chain · Perp-backed memes · Locked LP
              </div>
              <h1 className="text-4xl sm:text-5xl font-bold leading-tight mb-5">
                <span className="gradient-text">Tokens that move</span>
                <br />
                <span className="text-astral-bright">with the universe.</span>
              </h1>
              <p className="text-astral-muted text-base leading-relaxed mb-8 max-w-md">
                Launch meme tokens backed by real perpetual futures exposure.
                Bonding curve → $12k graduation → PancakeSwap V2 + perp backing.
              </p>
              <div className="flex flex-wrap gap-3">
                <Link href="/launch" className="btn-primary px-6 py-3 text-sm">
                  Launch a token
                </Link>
                <a href="#tokens" className="btn-ghost px-6 py-3 text-sm">
                  Explore tokens
                </a>
              </div>
            </div>

            {/* Stats card */}
            <div className="card p-6 glow-accent">
              <p className="text-xs text-astral-muted mb-5 uppercase tracking-wider">Protocol parameters</p>
              <div className="grid grid-cols-2 gap-4">
                {[
                  { label: "Graduation threshold", value: "$12,000",   sub: "real USDC raised" },
                  { label: "Max leverage v1",       value: "1.5×",     sub: "conservative cap" },
                  { label: "Trading fee",            value: "1%",       sub: "0.15% to creator" },
                  { label: "LP lock",                value: "∞ Forever", sub: "no rug possible" },
                ].map(s => (
                  <div key={s.label} className="bg-astral-surface2 rounded-xl p-4">
                    <p className="text-xl font-bold text-astral-bright">{s.value}</p>
                    <p className="text-[11px] text-astral-muted mt-0.5">{s.label}</p>
                    <p className="text-[10px] text-astral-border2 mt-0.5">{s.sub}</p>
                  </div>
                ))}
              </div>

              <div className="mt-5 pt-4 border-t border-astral-border">
                <p className="text-xs text-astral-muted mb-3">Token lifecycle</p>
                <div className="flex items-center gap-2 text-[11px]">
                  {["Launch", "Bonding curve", "$12k raised", "Graduation", "Perp backing open", "PancakeSwap V2"].map((step, i, arr) => (
                    <span key={step} className="flex items-center gap-2">
                      <span className="text-astral-accent">{step}</span>
                      {i < arr.length - 1 && <span className="text-astral-border2">→</span>}
                    </span>
                  ))}
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* ── Token list ───────────────────────────────────────────── */}
      <section id="tokens" className="max-w-7xl mx-auto px-4 sm:px-6 py-10">
        {/* Toolbar */}
        <div className="flex items-center justify-between mb-6 gap-4">
          <h2 className="text-astral-bright font-semibold flex items-center gap-2">
            Live tokens
            {launches && (
              <span className="badge bg-astral-accent/10 text-astral-accent border border-astral-accent/20">
                {launches.length}
              </span>
            )}
          </h2>

          <div className="tab-strip !p-0.5">
            {(["All", "LONG", "SHORT"] as Dir[]).map(d => (
              <button key={d} onClick={() => setDir(d)} className={`tab-item !py-1.5 text-xs ${dir === d ? "active" : "inactive"}`}>
                {d}
              </button>
            ))}
          </div>
        </div>

        {/* States */}
        {noConfig && (
          <div className="card p-12 text-center">
            <div className="text-4xl mb-4">⚙️</div>
            <p className="text-astral-bright font-medium mb-2">Contracts not configured</p>
            <p className="text-sm text-astral-muted max-w-sm mx-auto">
              Deploy to Anvil and run the local deploy script to populate{" "}
              <code className="text-astral-accent bg-astral-surface2 px-1.5 py-0.5 rounded text-xs">.env.local</code>
            </p>
            <Link href="/launch" className="btn-primary mt-6 inline-flex">Launch first token</Link>
          </div>
        )}

        {!noConfig && isLoading && (
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-4">
            {[...Array(4)].map((_, i) => (
              <div key={i} className="card p-5">
                <div className="skeleton h-10 w-10 rounded-xl mb-4" />
                <div className="skeleton h-4 w-24 mb-2" />
                <div className="skeleton h-3 w-16 mb-6" />
                <div className="skeleton h-1.5 w-full rounded-full" />
              </div>
            ))}
          </div>
        )}

        {!noConfig && error && (
          <div className="card p-10 text-center">
            <p className="text-astral-red text-sm">Could not fetch tokens — is Anvil running?</p>
          </div>
        )}

        {!noConfig && launches && launches.length === 0 && (
          <div className="card p-16 text-center">
            <div className="w-16 h-16 rounded-2xl bg-astral-accent/10 border border-astral-accent/20 flex items-center justify-center text-3xl mx-auto mb-5">
              ✦
            </div>
            <p className="text-astral-bright font-medium mb-2">No tokens yet</p>
            <p className="text-astral-muted text-sm mb-6">Be the first to launch a perp-backed meme.</p>
            <Link href="/launch" className="btn-primary">Launch first token</Link>
          </div>
        )}

        {!noConfig && filteredLaunches && filteredLaunches.length > 0 && (
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-4">
            {filteredLaunches.map(l => (
              <TokenCard key={l.token} tokenAddress={l.token} pairAddress={l.pair} />
            ))}
          </div>
        )}
      </section>
    </div>
  );
}
