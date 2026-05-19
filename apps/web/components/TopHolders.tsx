"use client";

import { useState, useEffect } from "react";

interface Holder { address: string; balance: string }

interface Props {
  tokenAddress: string;
  totalSupply?: bigint;
}

const BACKEND = process.env.NEXT_PUBLIC_BACKEND_URL ?? "http://localhost:4000";

function shortAddr(a: string) {
  return `${a.slice(0, 6)}…${a.slice(-4)}`;
}

export function TopHolders({ tokenAddress, totalSupply }: Props) {
  const [holders, setHolders] = useState<Holder[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    if (!tokenAddress) return;
    setLoading(true);
    fetch(`${BACKEND}/tokens/${tokenAddress}/holders`)
      .then(r => r.json())
      .then((data: Holder[]) => { setHolders(data); setLoading(false); })
      .catch(() => setLoading(false));
  }, [tokenAddress]);

  // Poll every 15s
  useEffect(() => {
    if (!tokenAddress) return;
    const id = setInterval(() => {
      fetch(`${BACKEND}/tokens/${tokenAddress}/holders`)
        .then(r => r.json())
        .then((data: Holder[]) => setHolders(data))
        .catch(() => null);
    }, 15_000);
    return () => clearInterval(id);
  }, [tokenAddress]);

  if (loading) return <div className="skeleton h-32 w-full rounded-xl" />;

  if (holders.length === 0) {
    return (
      <p className="text-xs text-astral-muted text-center py-4">
        No holder data yet — buy/sell events not indexed
      </p>
    );
  }

  const supply = totalSupply ?? 0n;

  return (
    <div className="space-y-1.5">
      {holders.map((h, i) => {
        const bal = BigInt(h.balance);
        const pct = supply > 0n ? Number((bal * 10000n) / supply) / 100 : 0;
        return (
          <div key={h.address} className="flex items-center gap-3 text-xs">
            <span className="text-astral-muted w-4 text-right shrink-0">{i + 1}</span>
            <span className="text-astral-text mono flex-1">{shortAddr(h.address)}</span>
            <div className="flex-1 hidden sm:block">
              <div className="h-1 rounded-full bg-astral-border overflow-hidden">
                <div
                  className="h-full rounded-full bg-astral-accent/60"
                  style={{ width: `${Math.min(pct * 3, 100)}%` }}
                />
              </div>
            </div>
            <span className="text-astral-muted mono w-10 text-right shrink-0">{pct.toFixed(1)}%</span>
          </div>
        );
      })}
    </div>
  );
}
