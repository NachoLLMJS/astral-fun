"use client";

import { useState, useEffect } from "react";
import { useAccount, useReadContract, useWriteContract, useWaitForTransactionReceipt } from "wagmi";
import { parseUnits, keccak256, encodePacked } from "viem";
import { ADDRESSES, ZapABI, ERC20ABI, ASSETS, CREATION_FEE_BNB, MIN_SEED_USDC, type AssetKey } from "@/lib/contracts";

type Step = 1 | 2 | 3;

export function LaunchForm() {
  const { address: user, isConnected } = useAccount();
  const [step,       setStep]       = useState<Step>(1);
  const [name,       setName]       = useState("");
  const [symbol,     setSymbol]     = useState("");
  const [underlying, setUnderlying] = useState<AssetKey>(process.env.NEXT_PUBLIC_CHAIN === "anvil" ? "DEMO" : "BNB");
  const [direction,  setDirection]  = useState<0 | 1>(0);
  const [leverage,   setLeverage]   = useState<10 | 15>(15);
  const [seedUsdc,   setSeedUsdc]   = useState("50");
  const [minPrice,   setMinPrice]   = useState("0");
  const [maxPrice,   setMaxPrice]   = useState("9999999");

  const [txType, setTxType] = useState<"approve" | "launch" | null>(null);
  const { writeContract, data: txHash, isPending, reset } = useWriteContract();
  const { isLoading: isConfirming, isSuccess } = useWaitForTransactionReceipt({ hash: txHash });

  const isLaunchSuccess = isSuccess && txType === "launch";

  const seedGross = seedUsdc ? parseUnits(seedUsdc, 18) : 0n;
  const seedNet   = seedGross * 99n / 100n;

  const { data: allowance, refetch: refetchAllowance } = useReadContract({
    address: ADDRESSES.usdc,
    abi: ERC20ABI,
    functionName: "allowance",
    args: user ? [user, ADDRESSES.zap] : undefined,
    query: { enabled: !!user },
  });

  const { data: usdcBalance } = useReadContract({
    address: ADDRESSES.usdc,
    abi: ERC20ABI,
    functionName: "balanceOf",
    args: user ? [user] : undefined,
    query: { enabled: !!user },
  });

  useEffect(() => {
    if (isSuccess && txType === "approve") {
      refetchAllowance();
      reset();
      setTxType(null);
    }
  }, [isSuccess, txType, refetchAllowance, reset]);

  const needsApproval = seedGross > 0n && ((allowance as bigint) ?? 0n) < seedGross;
  const isLoading     = isPending || isConfirming;
  const isReady       = isConnected && !!name && !!symbol && seedGross >= MIN_SEED_USDC;

  // Opening price = virtualSeed / curveSupply (in 1e18)
  const openingPrice = 3_000 / 750_000_000; // ≈ $0.000004

  function makeParams() {
    const salt = keccak256(encodePacked(
      ["string", "string", "address", "uint256"],
      [name, symbol, user!, BigInt(Date.now())]
    ));
    return {
      name,
      symbol,
      underlyingAsset: ASSETS[underlying].address,
      direction,
      leverageTenths: leverage,
      virtualUsdcReserve: 0n,
      tokenSalt: salt,
      minMarkPrice: BigInt(Math.floor(+minPrice * 1e8)),
      maxMarkPrice: BigInt(Math.floor(+maxPrice * 1e8)),
    };
  }

  function handleApprove() {
    setTxType("approve");
    writeContract({ address: ADDRESSES.usdc, abi: ERC20ABI, functionName: "approve", args: [ADDRESSES.zap, seedGross * 100n] });
  }

  function handleLaunch() {
    setTxType("launch");
    writeContract({
      address: ADDRESSES.zap,
      abi: ZapABI as never,
      functionName: "launchToken",
      args: [makeParams(), seedGross],
      value: CREATION_FEE_BNB,
    });
  }

  const asset = ASSETS[underlying];

  // Step indicators
  const steps = [
    { n: 1, label: "Identity" },
    { n: 2, label: "Market" },
    { n: 3, label: "Review" },
  ];

  if (!isConnected) {
    return (
      <div className="card p-10 text-center max-w-lg mx-auto">
        <div className="text-4xl mb-4">✦</div>
        <p className="text-astral-bright font-medium mb-2">Connect your wallet</p>
        <p className="text-sm text-astral-muted">You need a wallet to launch a token.</p>
      </div>
    );
  }

  if (isLaunchSuccess) {
    return (
      <div className="card p-12 text-center max-w-lg mx-auto">
        <div className="w-16 h-16 rounded-2xl bg-astral-green/10 border border-astral-green/30 flex items-center justify-center text-3xl mx-auto mb-5">
          🚀
        </div>
        <h3 className="text-xl font-bold text-astral-bright mb-2">Token launched!</h3>
        <p className="text-astral-muted text-sm mb-6">
          <span className="text-astral-bright font-medium">{symbol}</span> is live on the bonding curve.
          Raise $12,000 to graduate and open the external perp backing position.
        </p>
        <div className="flex gap-3 justify-center">
          <button className="btn-ghost" onClick={() => { reset(); setStep(1); setName(""); setSymbol(""); }}>
            Launch another
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className="max-w-lg mx-auto">
      {/* Step indicator */}
      <div className="flex items-center gap-2 mb-8">
        {steps.map((s, i) => (
          <div key={s.n} className="flex items-center gap-2 flex-1">
            <div className={`w-7 h-7 rounded-full flex items-center justify-center text-xs font-bold shrink-0 transition-colors ${
              step === s.n
                ? "bg-astral-accent text-white"
                : step > s.n
                  ? "bg-astral-green/20 text-astral-green border border-astral-green/30"
                  : "bg-astral-surface2 text-astral-muted border border-astral-border"
            }`}>
              {step > s.n ? "✓" : s.n}
            </div>
            <span className={`text-xs font-medium hidden sm:block ${step === s.n ? "text-astral-bright" : "text-astral-muted"}`}>
              {s.label}
            </span>
            {i < steps.length - 1 && (
              <div className={`flex-1 h-px transition-colors ${step > s.n ? "bg-astral-green/30" : "bg-astral-border"}`} />
            )}
          </div>
        ))}
      </div>

      <div className="card p-6">

        {/* ── Step 1: Identity ── */}
        {step === 1 && (
          <div className="space-y-5">
            <div>
              <h2 className="text-astral-bright font-semibold text-lg mb-1">Token identity</h2>
              <p className="text-astral-muted text-sm">Choose a name and ticker for your meme token.</p>
            </div>

            <div>
              <label className="text-xs text-astral-muted mb-1.5 block">Token name</label>
              <input className="input" placeholder="e.g. BullBNB" value={name} onChange={e => setName(e.target.value)} />
            </div>
            <div>
              <label className="text-xs text-astral-muted mb-1.5 block">Symbol</label>
              <input
                className="input uppercase"
                placeholder="e.g. BBNB"
                value={symbol}
                onChange={e => setSymbol(e.target.value.toUpperCase().slice(0, 10))}
              />
              <p className="text-[11px] text-astral-muted mt-1">Max 10 characters</p>
            </div>

            <button
              className="btn-primary w-full"
              onClick={() => setStep(2)}
              disabled={!name || !symbol}
            >
              Continue →
            </button>
          </div>
        )}

        {/* ── Step 2: Market ── */}
        {step === 2 && (
          <div className="space-y-5">
            <div>
              <h2 className="text-astral-bright font-semibold text-lg mb-1">Market parameters</h2>
              <p className="text-astral-muted text-sm">Choose the underlying asset and direction.</p>
            </div>

            {/* Underlying */}
            <div>
              <label className="text-xs text-astral-muted mb-2 block">Underlying asset</label>
              <div className="grid grid-cols-3 gap-2">
                {(Object.entries(ASSETS) as [AssetKey, typeof ASSETS[AssetKey]][]).map(([k, a]) => (
                  <button
                    key={k}
                    onClick={() => setUnderlying(k)}
                    className={`py-2.5 rounded-xl text-sm font-medium border transition-all ${
                      underlying === k
                        ? "bg-astral-accent/15 border-astral-accent/40 text-astral-accent"
                        : "border-astral-border text-astral-muted hover:border-astral-border2 hover:text-astral-text"
                    }`}
                  >
                    {a.icon} {a.symbol}
                  </button>
                ))}
              </div>
            </div>

            {/* Direction */}
            <div>
              <label className="text-xs text-astral-muted mb-2 block">Direction</label>
              <div className="grid grid-cols-2 gap-2">
                <button
                  onClick={() => setDirection(0)}
                  className={`py-3 rounded-xl font-medium border transition-all ${
                    direction === 0
                      ? "bg-astral-green/15 border-astral-green/40 text-astral-green"
                      : "border-astral-border text-astral-muted hover:border-astral-border2"
                  }`}
                >
                  ▲ Long
                </button>
                <button
                  onClick={() => setDirection(1)}
                  className={`py-3 rounded-xl font-medium border transition-all ${
                    direction === 1
                      ? "bg-astral-red/15 border-astral-red/40 text-astral-red"
                      : "border-astral-border text-astral-muted hover:border-astral-border2"
                  }`}
                >
                  ▼ Short
                </button>
              </div>
            </div>

            {/* Leverage */}
            <div>
              <label className="text-xs text-astral-muted mb-2 block">Leverage</label>
              <div className="grid grid-cols-2 gap-2">
                {[{ v: 10 as const, label: "1×", desc: "Conservative" }, { v: 15 as const, label: "1.5×", desc: "Standard" }].map(l => (
                  <button
                    key={l.v}
                    onClick={() => setLeverage(l.v)}
                    className={`py-3 rounded-xl text-sm border transition-all ${
                      leverage === l.v
                        ? "bg-astral-accent/15 border-astral-accent/40 text-astral-accent"
                        : "border-astral-border text-astral-muted hover:border-astral-border2"
                    }`}
                  >
                    <span className="font-bold">{l.label}</span>
                    <span className="block text-[10px] mt-0.5 opacity-70">{l.desc}</span>
                  </button>
                ))}
              </div>
            </div>

            <div className="flex gap-2 pt-1">
              <button className="btn-ghost flex-1" onClick={() => setStep(1)}>← Back</button>
              <button className="btn-primary flex-1" onClick={() => setStep(3)}>Continue →</button>
            </div>
          </div>
        )}

        {/* ── Step 3: Review + Launch ── */}
        {step === 3 && (
          <div className="space-y-5">
            <div>
              <h2 className="text-astral-bright font-semibold text-lg mb-1">Review & launch</h2>
              <p className="text-astral-muted text-sm">Confirm the details and set your seed buy.</p>
            </div>

            {/* Summary */}
            <div className="bg-astral-surface2 rounded-xl p-4 space-y-2.5 text-sm">
              <div className="flex justify-between">
                <span className="text-astral-muted">Token</span>
                <span className="text-astral-bright font-medium">{symbol} — {name}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Underlying</span>
                <span>{asset.icon} {asset.symbol}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Direction</span>
                <span className={direction === 0 ? "text-astral-green" : "text-astral-red"}>
                  {direction === 0 ? "▲ Long" : "▼ Short"}
                </span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Leverage</span>
                <span>{leverage === 10 ? "1×" : "1.5×"}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Opening price</span>
                <span className="mono">${openingPrice.toFixed(9)}</span>
              </div>
            </div>

            {/* Seed buy */}
            <div>
              <label className="text-xs text-astral-muted mb-1.5 block">
                Seed buy (min $20)
                {usdcBalance && (
                  <span className="ml-2 text-astral-accent">
                    Balance: {(+usdcBalance.toString() / 1e18).toFixed(2)} USDC
                  </span>
                )}
              </label>
              <div className="relative">
                <input
                  className="input text-lg font-semibold pr-16"
                  type="number"
                  placeholder="50"
                  min="20"
                  value={seedUsdc}
                  onChange={e => setSeedUsdc(e.target.value)}
                />
                <span className="absolute right-4 top-1/2 -translate-y-1/2 text-astral-muted text-xs">USDC</span>
              </div>
            </div>

            {/* Cost breakdown */}
            <div className="bg-astral-bg rounded-xl p-4 space-y-2 text-xs border border-astral-border">
              <div className="flex justify-between">
                <span className="text-astral-muted">Creation fee</span>
                <span className="mono">0.01 BNB</span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Seed buy gross</span>
                <span className="mono">{seedUsdc || "0"} USDC</span>
              </div>
              <div className="flex justify-between">
                <span className="text-astral-muted">Protocol fee (1%)</span>
                <span className="text-astral-muted mono">−{seedUsdc ? (+seedUsdc * 0.01).toFixed(4) : "0"} USDC</span>
              </div>
              <div className="flex justify-between text-astral-accent">
                <span>Creator fee share (0.15%/trade)</span>
                <span className="mono">→ your wallet</span>
              </div>
              <div className="flex justify-between border-t border-astral-border pt-2">
                <span className="text-astral-bright font-medium">Net to bonding curve</span>
                <span className="text-astral-bright font-medium mono">{seedNet > 0n ? (+seedNet.toString() / 1e18).toFixed(4) : "0"} USDC</span>
              </div>
            </div>

            {/* Perp backing explainer */}
            <div className="bg-astral-accent/5 border border-astral-accent/15 rounded-xl p-3.5 text-xs text-astral-text leading-relaxed">
              <p className="font-medium text-astral-accent mb-1">⚡ How the perp backing works</p>
              The token trades on the bonding curve until it raises $12,000.
              At graduation, a portion of USDC seeds a PancakeSwap V2 LP,
              and the rest opens a {leverage === 15 ? "1.5×" : "1×"} {direction === 0 ? "long" : "short"} {asset.symbol} position
              through the configured perp engine. The perp stays open for the token's lifetime.
            </div>

            <div className="flex gap-2">
              <button className="btn-ghost flex-1" onClick={() => setStep(2)} disabled={isLoading}>
                ← Back
              </button>
              {needsApproval ? (
                <button className="btn-primary flex-1" onClick={handleApprove} disabled={isLoading || !isReady}>
                  {isLoading ? "Approving…" : "Approve USDC"}
                </button>
              ) : (
                <button className="btn-primary flex-1" onClick={handleLaunch} disabled={isLoading || !isReady}>
                  {isLoading
                    ? (isConfirming ? "Launching…" : "Confirm in wallet…")
                    : "Launch — 0.01 BNB"}
                </button>
              )}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
