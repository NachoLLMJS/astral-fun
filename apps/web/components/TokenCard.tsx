"use client";

import Link from "next/link";
import { useState, useEffect } from "react";
import { useReadContracts } from "wagmi";

const BACKEND = process.env.NEXT_PUBLIC_BACKEND_URL ?? "http://localhost:4000";
import { PairABI, RouterABI, TokenABI, ADDRESSES, formatUsdc, formatTokenPrice, formatGradProgress, assetByAddress, GRADUATION_THRESHOLD } from "@/lib/contracts";

interface Props {
  tokenAddress: `0x${string}`;
  pairAddress:  `0x${string}`;
}

export function TokenCard({ tokenAddress, pairAddress }: Props) {
  const [change24h, setChange24h] = useState<number | null>(null);

  useEffect(() => {
    fetch(`${BACKEND}/tokens/${tokenAddress}`)
      .then(r => r.json())
      .then((d: { change24h?: number | null }) => setChange24h(d.change24h ?? null))
      .catch(() => null);
  }, [tokenAddress]);

  const { data } = useReadContracts({
    contracts: [
      { address: tokenAddress,     abi: TokenABI  as never, functionName: "name" },
      { address: tokenAddress,     abi: TokenABI  as never, functionName: "symbol" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "usdcRealRaised" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "underlyingAsset" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "direction" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "leverageTenths" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "state" },
      { address: ADDRESSES.router, abi: RouterABI as never, functionName: "spotPrice", args: [pairAddress] },
    ],
    query: { refetchInterval: 10_000 },
  });

  const name           = data?.[0]?.result as string | undefined;
  const symbol         = data?.[1]?.result as string | undefined;
  const raised         = data?.[2]?.result as bigint | undefined;
  const underlyingAddr = data?.[3]?.result as string | undefined;
  const directionRaw   = data?.[4]?.result as number | undefined;
  const leverageTenths = data?.[5]?.result as number | undefined;
  const stateRaw       = data?.[6]?.result as number | undefined;
  const spotPrice      = data?.[7]?.result as bigint | undefined;

  const asset     = underlyingAddr ? assetByAddress(underlyingAddr) : undefined;
  const isLong    = directionRaw === 0;
  const leverage  = leverageTenths ? `${(leverageTenths / 10).toFixed(1)}x` : "—";
  const progress  = raised !== undefined ? formatGradProgress(raised) : 0;

  if (!name) {
    return (
      <div className="card p-5">
        <div className="skeleton h-8 w-8 rounded-xl mb-4" />
        <div className="skeleton h-4 w-28 mb-2" />
        <div className="skeleton h-3 w-20 mb-6" />
        <div className="skeleton h-1.5 w-full rounded-full" />
      </div>
    );
  }

  const stateColors: Record<number, string> = {
    0: "text-astral-accent",
    1: "text-astral-gold",
    2: "text-astral-green",
  };
  const stateLabels: Record<number, string> = {
    0: "CURVE",
    1: "GRADUATING",
    2: "GRADUATED",
  };

  return (
    <Link href={`/token/${tokenAddress}`}>
      <article className="card card-hover p-5 cursor-pointer group">

        {/* Top row */}
        <div className="flex items-start justify-between mb-4">
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-xl bg-astral-accent/10 border border-astral-accent/20 flex items-center justify-center text-xl shrink-0 group-hover:border-astral-accent/40 transition-colors">
              {asset?.icon ?? "✦"}
            </div>
            <div>
              <div className="flex items-center gap-2">
                <span className="font-semibold text-astral-bright text-sm group-hover:text-astral-accent transition-colors">
                  {symbol}
                </span>
                {stateRaw !== undefined && (
                  <span className={`text-[10px] font-medium ${stateColors[stateRaw]}`}>
                    {stateLabels[stateRaw]}
                  </span>
                )}
              </div>
              <p className="text-xs text-astral-muted truncate max-w-[140px]">{name}</p>
            </div>
          </div>

          {/* Price + 24h */}
          <div className="text-right">
            <p className="text-sm font-semibold text-astral-bright mono">
              {spotPrice !== undefined ? formatTokenPrice(spotPrice) : "—"}
            </p>
            {change24h !== null && (
              <p className={`text-[10px] font-medium mono ${change24h >= 0 ? "text-astral-green" : "text-astral-red"}`}>
                {change24h >= 0 ? "▲" : "▼"}{Math.abs(change24h).toFixed(1)}%
              </p>
            )}
          </div>
        </div>

        {/* Badges */}
        <div className="flex items-center gap-1.5 mb-4">
          <span className="badge bg-astral-border/60 text-astral-text text-[10px]">
            {asset?.symbol ?? "?"}
          </span>
          <span className={`badge text-[10px] ${
            isLong
              ? "bg-astral-green/10 text-astral-green border border-astral-green/20"
              : "bg-astral-red/10 text-astral-red border border-astral-red/20"
          }`}>
            {isLong ? "▲" : "▼"} {isLong ? "LONG" : "SHORT"}
          </span>
          <span className="badge bg-astral-border/60 text-astral-muted text-[10px]">
            {leverage}
          </span>
        </div>

        {/* Graduation progress */}
        <div className="space-y-1.5">
          <div className="flex justify-between text-[11px]">
            <span className="text-astral-muted">Graduation</span>
            <span className={progress >= 100 ? "text-astral-green font-medium" : "text-astral-text"}>
              {progress}%
            </span>
          </div>
          <div className="progress-track">
            <div className="progress-fill" style={{ width: `${progress}%` }} />
          </div>
          <div className="flex justify-between text-[10px] text-astral-muted">
            <span>{raised !== undefined ? formatUsdc(raised) : "—"}</span>
            <span>$12,000</span>
          </div>
        </div>

        {/* Footer */}
        <div className="mt-3.5 pt-3 border-t border-astral-border flex items-center justify-between">
          <span className="text-[10px] text-astral-accent/60 flex items-center gap-1">
            <span className="text-[8px]">⚡</span> Perp-backed
          </span>
          <span className="text-[10px] text-astral-muted mono">
            {tokenAddress.slice(0, 6)}…{tokenAddress.slice(-4)}
          </span>
        </div>
      </article>
    </Link>
  );
}
