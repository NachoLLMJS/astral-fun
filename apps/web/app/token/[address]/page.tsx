"use client";

import { useParams } from "next/navigation";
import { useReadContracts } from "wagmi";
import { Header } from "@/components/Header";
import { BuySellPanel } from "@/components/BuySellPanel";
import { BondingCurveChart } from "@/components/BondingCurveChart";
import { PriceChart } from "@/components/PriceChart";
import { TopHolders } from "@/components/TopHolders";
import {
  PairABI, RouterABI, TokenABI, FactoryABI,
  PancakeV2PairABI, AsterAdapterABI,
  ADDRESSES, formatUsdc, formatTokenPrice, formatGradProgress,
  assetByAddress, GRADUATION_THRESHOLD,
} from "@/lib/contracts";
import Link from "next/link";
import { useState, useEffect } from "react";

const BACKEND = process.env.NEXT_PUBLIC_BACKEND_URL ?? "http://localhost:4000";

const STATE: Record<number, { label: string; color: string; bg: string; desc: string }> = {
  0: { label: "CURVE",      color: "text-astral-accent", bg: "bg-astral-accent/10 border-astral-accent/20", desc: "Bonding curve active" },
  1: { label: "GRADUATING", color: "text-astral-gold",   bg: "bg-astral-gold/10 border-astral-gold/20",     desc: "Awaiting finalization" },
  2: { label: "GRADUATED",  color: "text-astral-green",  bg: "bg-astral-green/10 border-astral-green/20",   desc: "Dual market active" },
};

function CopyBtn({ text }: { text: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <button
      onClick={() => { navigator.clipboard.writeText(text); setCopied(true); setTimeout(() => setCopied(false), 1500); }}
      className="text-astral-muted hover:text-astral-accent transition-colors text-xs"
    >
      {copied ? "✓" : "⎘"}
    </button>
  );
}

export default function TokenPage() {
  const { address: tokenAddress } = useParams() as { address: `0x${string}` };
  const [chartTab, setChartTab] = useState<"price" | "curve">("curve");
  const [change24h, setChange24h] = useState<number | null>(null);
  const [lpPairAddr, setLpPairAddr] = useState<`0x${string}` | null>(null);

  useEffect(() => {
    if (!tokenAddress) return;
    fetch(`${BACKEND}/tokens/${tokenAddress}`)
      .then(r => r.json())
      .then((d: { change24h?: number | null; lpPair?: string | null }) => {
        setChange24h(d.change24h ?? null);
        if (d.lpPair) setLpPairAddr(d.lpPair as `0x${string}`);
      })
      .catch(() => null);
  }, [tokenAddress]);

  const { data: pairResult } = useReadContracts({
    contracts: [{ address: ADDRESSES.factory, abi: FactoryABI as never, functionName: "pairOf", args: [tokenAddress] }],
  });
  const pairAddress = pairResult?.[0]?.result as `0x${string}` | undefined;

  const { data } = useReadContracts({
    contracts: pairAddress ? [
      { address: tokenAddress,     abi: TokenABI  as never, functionName: "name" },
      { address: tokenAddress,     abi: TokenABI  as never, functionName: "symbol" },
      { address: tokenAddress,     abi: TokenABI  as never, functionName: "totalSupply" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "usdcRealRaised" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "virtualUsdcReserve" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "tokenReserve" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "underlyingAsset" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "direction" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "leverageTenths" },
      { address: pairAddress,      abi: PairABI   as never, functionName: "state" },
      { address: ADDRESSES.router, abi: RouterABI as never, functionName: "spotPrice",             args: [pairAddress] },
      { address: ADDRESSES.router, abi: RouterABI as never, functionName: "computeGraduationSplit", args: [pairAddress] },
    ] : [],
    query: { enabled: !!pairAddress, refetchInterval: 8_000 },
  });

  // Post-graduation: LP reserves + margin ratio
  const { data: lpData } = useReadContracts({
    contracts: lpPairAddr ? [
      { address: lpPairAddr, abi: PancakeV2PairABI as never, functionName: "getReserves" },
      { address: lpPairAddr, abi: PancakeV2PairABI as never, functionName: "token0" },
    ] : [],
    query: { enabled: !!lpPairAddr, refetchInterval: 10_000 },
  });

  const { data: marginData } = useReadContracts({
    contracts: ADDRESSES.asterAdapter ? [
      { address: ADDRESSES.asterAdapter, abi: AsterAdapterABI as never, functionName: "getMarginRatio", args: [tokenAddress] },
    ] : [],
    query: { enabled: !!ADDRESSES.asterAdapter, refetchInterval: 15_000 },
  });

  const name           = data?.[0]?.result  as string            | undefined;
  const symbol         = data?.[1]?.result  as string            | undefined;
  const totalSupply    = data?.[2]?.result  as bigint            | undefined;
  const raised         = data?.[3]?.result  as bigint            | undefined;
  const virtualReserve = data?.[4]?.result  as bigint            | undefined;
  const tokenReserve   = data?.[5]?.result  as bigint            | undefined;
  const underlyingAddr = data?.[6]?.result  as string            | undefined;
  const directionRaw   = data?.[7]?.result  as number            | undefined;
  const leverageTenths = data?.[8]?.result  as number            | undefined;
  const stateRaw       = data?.[9]?.result  as number            | undefined;
  const spotPrice      = data?.[10]?.result as bigint            | undefined;
  const gradSplit      = data?.[11]?.result as [bigint, bigint]  | undefined;

  const asset      = underlyingAddr ? assetByAddress(underlyingAddr) : undefined;
  const isLong     = directionRaw === 0;
  const leverage   = leverageTenths ? `${(leverageTenths / 10).toFixed(1)}x` : "—";
  const progress   = raised !== undefined ? formatGradProgress(raised) : 0;
  const stateInfo  = stateRaw !== undefined ? STATE[stateRaw] : undefined;

  const CURVE_SUPPLY = 750_000_000n * 10n ** 18n;
  const tokensSold   = tokenReserve !== undefined ? CURVE_SUPPLY - tokenReserve : undefined;

  // LP price from PancakeSwap V2 reserves
  const lpReserves = lpData?.[0]?.result as [bigint, bigint, number] | undefined;
  const lpToken0   = lpData?.[1]?.result as string | undefined;
  let lpPrice: number | undefined;
  if (lpReserves && lpToken0) {
    const [r0, r1] = lpReserves;
    const isToken0 = tokenAddress.toLowerCase() === lpToken0.toLowerCase();
    // token reserve and usdc reserve (both 18 decimals)
    const tokenRes = isToken0 ? r0 : r1;
    const usdcRes  = isToken0 ? r1 : r0;
    lpPrice = tokenRes > 0n ? Number(usdcRes) / Number(tokenRes) : undefined;
  }

  const spotPriceNum = spotPrice ? Number(spotPrice) / 1e18 : undefined;
  const priceDeviation = lpPrice !== undefined && spotPriceNum
    ? ((lpPrice - spotPriceNum) / spotPriceNum) * 100
    : undefined;

  const marginRatioBps = marginData?.[0]?.result as bigint | undefined;
  const marginPct = marginRatioBps !== undefined ? Number(marginRatioBps) / 100 : undefined;

  // Loading
  if (!pairAddress || !name) {
    return (
      <div className="min-h-screen bg-astral-bg">
        <Header />
        <div className="max-w-7xl mx-auto px-6 py-8">
          <div className="skeleton h-4 w-24 mb-8 rounded" />
          <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
            <div className="lg:col-span-2 space-y-4">
              <div className="card p-6"><div className="skeleton h-32 w-full rounded-xl" /></div>
            </div>
            <div className="card p-5"><div className="skeleton h-64 w-full rounded-xl" /></div>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-astral-bg">
      <Header />
      <main className="max-w-7xl mx-auto px-4 sm:px-6 py-6">

        {/* Back */}
        <Link href="/" className="inline-flex items-center gap-1.5 text-xs text-astral-muted hover:text-astral-text transition-colors mb-6">
          ← Back to explore
        </Link>

        {/* Token header */}
        <div className="card p-5 sm:p-6 mb-5">
          <div className="flex flex-wrap items-start gap-4 justify-between">
            {/* Left: identity */}
            <div className="flex items-center gap-4">
              <div className="w-14 h-14 rounded-2xl bg-astral-accent/10 border border-astral-accent/20 flex items-center justify-center text-3xl shrink-0">
                {asset?.icon ?? "✦"}
              </div>
              <div>
                <div className="flex flex-wrap items-center gap-2 mb-1">
                  <h1 className="text-2xl font-bold text-astral-bright">{symbol}</h1>
                  {stateInfo && (
                    <span className={`badge border text-xs ${stateInfo.bg} ${stateInfo.color}`}>
                      {stateInfo.label}
                    </span>
                  )}
                  <span className="badge bg-astral-accent/10 border border-astral-accent/20 text-astral-accent text-xs">
                    ⚡ Perp-backed
                  </span>
                </div>
                <p className="text-sm text-astral-muted">{name}</p>
                <div className="flex items-center gap-2 mt-2">
                  <span className="badge bg-astral-border/60 text-astral-text text-[11px]">{asset?.symbol ?? "?"}</span>
                  <span className={`badge text-[11px] border ${isLong ? "bg-astral-green/10 text-astral-green border-astral-green/20" : "bg-astral-red/10 text-astral-red border-astral-red/20"}`}>
                    {isLong ? "▲ LONG" : "▼ SHORT"}
                  </span>
                  <span className="badge bg-astral-border/60 text-astral-muted text-[11px]">{leverage}</span>
                </div>
              </div>
            </div>

            {/* Right: price */}
            <div className="text-right">
              <p className="text-3xl font-bold text-astral-bright mono">
                {spotPrice !== undefined ? formatTokenPrice(spotPrice) : "—"}
              </p>
              <div className="flex items-center justify-end gap-2 mt-1">
                {change24h !== null && (
                  <span className={`text-xs font-semibold mono ${change24h >= 0 ? "text-astral-green" : "text-astral-red"}`}>
                    {change24h >= 0 ? "▲" : "▼"} {Math.abs(change24h).toFixed(2)}% 24h
                  </span>
                )}
                <p className="text-xs text-astral-muted">Current spot price</p>
              </div>
            </div>
          </div>
        </div>

        <div className="grid grid-cols-1 lg:grid-cols-3 gap-5">

          {/* ── Left column ── */}
          <div className="lg:col-span-2 space-y-5">

            {/* Chart panel */}
            <div className="card p-5">
              <div className="flex items-center justify-between mb-4">
                <div className="tab-strip">
                  <button
                    className={`tab-item ${chartTab === "curve" ? "active" : "inactive"}`}
                    onClick={() => setChartTab("curve")}
                  >
                    Bonding curve
                  </button>
                  <button
                    className={`tab-item ${chartTab === "price" ? "active" : "inactive"}`}
                    onClick={() => setChartTab("price")}
                  >
                    Price history
                  </button>
                </div>
                {chartTab === "curve" && (
                  <div className="flex items-center gap-3 text-xs text-astral-muted">
                    <span className="flex items-center gap-1.5">
                      <span className="w-3 h-0.5 bg-gradient-to-r from-astral-accent to-astral-green rounded" />
                      Price curve
                    </span>
                    <span className="flex items-center gap-1.5">
                      <span className="w-3 h-0.5 border-t border-dashed border-astral-gold rounded" />
                      Graduation
                    </span>
                  </div>
                )}
                {chartTab === "price" && (
                  <div className="flex items-center gap-3 text-xs text-astral-muted">
                    <span className="flex items-center gap-1">
                      <span className="w-2 h-2 rounded-full bg-astral-green inline-block" />
                      Buy
                    </span>
                    <span className="flex items-center gap-1">
                      <span className="w-2 h-2 rounded-full bg-astral-red inline-block" />
                      Sell
                    </span>
                  </div>
                )}

              </div>
              {chartTab === "price"
                ? <PriceChart tokenAddress={tokenAddress} />
                : raised !== undefined
                  ? <BondingCurveChart raised={raised} graduation={GRADUATION_THRESHOLD} />
                  : <div className="skeleton h-40 w-full rounded-xl" />
              }
            </div>

            {/* Graduation bar */}
            <div className="card p-5">
              <div className="flex items-center justify-between mb-3">
                <h3 className="text-sm font-semibold text-astral-bright">Graduation progress</h3>
                <span className={`text-sm font-bold mono ${progress >= 100 ? "text-astral-green" : "text-astral-accent"}`}>
                  {progress}%
                </span>
              </div>
              <div className="progress-track mb-3">
                <div className="progress-fill" style={{ width: `${progress}%` }} />
              </div>
              <div className="flex justify-between text-xs text-astral-muted">
                <span>Raised: <span className="text-astral-text mono">{raised !== undefined ? formatUsdc(raised) : "—"}</span></span>
                <span>Target: <span className="text-astral-text mono">{formatUsdc(GRADUATION_THRESHOLD)}</span></span>
              </div>
              {progress >= 100 && stateRaw === 1 && (
                <div className="mt-3 p-3 rounded-xl bg-astral-gold/10 border border-astral-gold/20 space-y-2">
                  <div className="flex items-center justify-between">
                    <p className="text-xs text-astral-gold font-medium">Graduating — keeper finalizing…</p>
                    <span className="text-xs text-astral-gold/60 mono">auto</span>
                  </div>
                  <div className="h-1.5 rounded-full bg-astral-gold/20 overflow-hidden">
                    <div className="h-full rounded-full bg-astral-gold animate-graduation-sweep" />
                  </div>
                  <p className="text-[10px] text-astral-muted">Opening PancakeSwap V2 + perp backing…</p>
                </div>
              )}
            </div>

            {/* Metrics grid */}
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-3">
              {[
                { label: "Spot price",      value: spotPrice      ? formatTokenPrice(spotPrice)                     : "—" },
                { label: "USDC raised",     value: raised         ? formatUsdc(raised)                              : "—" },
                { label: "Virtual reserve", value: virtualReserve ? formatUsdc(virtualReserve)                      : "—" },
                { label: "Tokens sold",     value: tokensSold     ? (Number(tokensSold) / 1e24).toFixed(1) + "M"   : "—" },
                { label: "Curve reserve",   value: tokenReserve   ? (Number(tokenReserve) / 1e24).toFixed(1) + "M" : "—" },
                { label: "Total supply",    value: totalSupply    ? (Number(totalSupply)  / 1e24).toFixed(0) + "M" : "—" },
              ].map(s => (
                <div key={s.label} className="card p-4">
                  <p className="text-[11px] text-astral-muted mb-1">{s.label}</p>
                  <p className="text-sm font-semibold text-astral-bright mono">{s.value}</p>
                </div>
              ))}
            </div>

            {/* Post-graduation panel */}
            {stateRaw === 2 && (
              <div className="card p-5 border-astral-green/30 glow-green space-y-4">
                <h3 className="text-sm font-semibold text-astral-green">Graduated — dual market active</h3>

                {/* Dual price comparison */}
                <div className="grid grid-cols-2 gap-3">
                  <div className="bg-astral-surface2 rounded-xl p-3 text-center">
                    <p className="text-[10px] text-astral-muted mb-1">Bonding curve price</p>
                    <p className="text-sm font-bold text-astral-bright mono">
                      {spotPriceNum ? "$" + spotPriceNum.toFixed(6) : "—"}
                    </p>
                    <p className="text-[10px] text-astral-accent mt-1">● Active</p>
                  </div>
                  <div className="bg-astral-surface2 rounded-xl p-3 text-center">
                    <p className="text-[10px] text-astral-muted mb-1">PancakeSwap V2 price</p>
                    <p className="text-sm font-bold text-astral-bright mono">
                      {lpPrice ? "$" + lpPrice.toFixed(6) : "—"}
                    </p>
                    <p className="text-[10px] text-astral-green mt-1">● Active</p>
                  </div>
                </div>

                {/* Price deviation */}
                {priceDeviation !== undefined && (
                  <div className={`rounded-xl p-3 text-center border ${
                    Math.abs(priceDeviation) < 1
                      ? "bg-astral-green/5 border-astral-green/20"
                      : Math.abs(priceDeviation) < 5
                      ? "bg-astral-gold/5 border-astral-gold/20"
                      : "bg-astral-red/5 border-astral-red/20"
                  }`}>
                    <p className="text-[10px] text-astral-muted mb-0.5">Price deviation (LP vs curve)</p>
                    <p className={`text-lg font-bold mono ${
                      Math.abs(priceDeviation) < 1 ? "text-astral-green"
                      : Math.abs(priceDeviation) < 5 ? "text-astral-gold"
                      : "text-astral-red"
                    }`}>
                      {priceDeviation >= 0 ? "+" : ""}{priceDeviation.toFixed(2)}%
                    </p>
                    <p className="text-[10px] text-astral-muted mt-0.5">
                      {Math.abs(priceDeviation) < 1 ? "Markets in sync ✓"
                        : Math.abs(priceDeviation) < 5 ? "Minor arb opportunity"
                        : "Large arb — arbitrageurs will close this"}
                    </p>
                  </div>
                )}

                {/* Perp backing status */}
                <div className="bg-astral-surface2 rounded-xl p-3">
                  <div className="flex items-center justify-between mb-2">
                    <p className="text-xs font-medium text-astral-bright">⚡ Perp backing</p>
                    {marginPct !== undefined ? (
                      <span className={`text-xs font-semibold mono ${
                        marginPct > 30 ? "text-astral-green"
                        : marginPct > 15 ? "text-astral-gold"
                        : "text-astral-red"
                      }`}>
                        {marginPct > 0 ? `${marginPct.toFixed(1)}% margin` : "Loading…"}
                      </span>
                    ) : (
                      <span className="text-xs text-astral-muted">Fetching…</span>
                    )}
                  </div>
                  {marginPct !== undefined && marginPct > 0 && (
                    <div className="h-1.5 rounded-full bg-astral-border overflow-hidden">
                      <div
                        className={`h-full rounded-full transition-all ${
                          marginPct > 30 ? "bg-astral-green"
                          : marginPct > 15 ? "bg-astral-gold"
                          : "bg-astral-red"
                        }`}
                        style={{ width: `${Math.min(marginPct, 100)}%` }}
                      />
                    </div>
                  )}
                  {gradSplit && (
                    <div className="grid grid-cols-2 gap-2 mt-2 text-[10px] text-astral-muted">
                      <span>LP seeded: <span className="text-astral-text">{formatUsdc(gradSplit[0])}</span></span>
                      <span>Collateral: <span className="text-astral-text">{formatUsdc(gradSplit[1])}</span></span>
                    </div>
                  )}
                </div>
              </div>
            )}

            {/* Addresses */}
            <div className="card p-5">
              <h3 className="text-sm font-semibold text-astral-bright mb-4">Contract addresses</h3>
              <div className="space-y-2.5">
                {[
                  { label: "Token",   addr: tokenAddress },
                  { label: "Pair",    addr: pairAddress },
                  { label: "Bonding", addr: ADDRESSES.bonding },
                ].map(({ label, addr }) => addr && (
                  <div key={label} className="flex items-center justify-between gap-3 text-xs">
                    <span className="text-astral-muted w-14 shrink-0">{label}</span>
                    <div className="flex items-center gap-2 flex-1 min-w-0">
                      <span className="text-astral-text mono truncate">{addr}</span>
                      <CopyBtn text={addr} />
                      <a
                        href={`https://bscscan.com/address/${addr}`}
                        target="_blank"
                        rel="noreferrer"
                        className="text-astral-muted hover:text-astral-accent transition-colors shrink-0"
                        title="View on BscScan"
                      >
                        ↗
                      </a>
                    </div>
                  </div>
                ))}
              </div>
            </div>
            {/* Top holders */}
            <div className="card p-5">
              <h3 className="text-sm font-semibold text-astral-bright mb-4">Top holders</h3>
              <TopHolders tokenAddress={tokenAddress} totalSupply={totalSupply} />
            </div>

          </div>

          {/* ── Right column: trade panel ── */}
          <div className="space-y-4">
            {symbol && (
              <BuySellPanel
                tokenAddress={tokenAddress}
                pairAddress={pairAddress}
                tokenSymbol={symbol}
              />
            )}

            {/* Info card */}
            <div className="card p-4 space-y-3 text-xs">
              <div className="flex justify-between">
                <span className="text-astral-muted">Perp position</span>
                <span className={stateRaw === 2 ? "text-astral-green" : "text-astral-muted"}>
                  {stateRaw === 2 ? "Open ✓" : "Opens at graduation"}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Direction</span>
                <span className={isLong ? "text-astral-green" : "text-astral-red"}>
                  {isLong ? "▲ Long" : "▼ Short"} {asset?.symbol}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Leverage</span>
                <span>{leverage}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Creator fee</span>
                <span>0.15% / trade</span>
              </div>
              <div className="pt-2 border-t border-astral-border text-astral-muted leading-relaxed">
                {stateRaw !== 2
                  ? "At graduation, USDC is split: portion seeds PancakeSwap V2 LP, remainder opens the Perp backing position."
                  : "Post-graduation: bonding curve and PancakeSwap V2 are both active. The Perp backing stays open — the backing never ends."
                }
              </div>
            </div>
          </div>
        </div>
      </main>
    </div>
  );
}
