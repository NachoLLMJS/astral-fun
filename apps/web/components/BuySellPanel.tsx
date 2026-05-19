"use client";

import { useState, useEffect } from "react";
import { useAccount, useReadContract, useWriteContract, useWaitForTransactionReceipt } from "wagmi";
import { parseUnits, formatUnits } from "viem";
import { ADDRESSES, ZapABI, RouterABI, PairABI, ERC20ABI } from "@/lib/contracts";

interface Props {
  tokenAddress: `0x${string}`;
  pairAddress:  `0x${string}`;
  tokenSymbol:  string;
}

const QUICK_AMOUNTS = ["25", "50", "100", "500"];

export function BuySellPanel({ tokenAddress, pairAddress, tokenSymbol }: Props) {
  const { address: user, isConnected } = useAccount();
  const [tab, setTab]       = useState<"buy" | "sell">("buy");
  const [amount, setAmount] = useState("");
  const [slippage]          = useState(1); // 1% default

  const { writeContract, data: txHash, isPending, reset } = useWriteContract();
  const { isLoading: isConfirming, isSuccess } = useWaitForTransactionReceipt({ hash: txHash });

  // Balances
  const { data: usdcBalance }  = useReadContract({ address: ADDRESSES.usdc, abi: ERC20ABI, functionName: "balanceOf", args: user ? [user] : undefined, query: { enabled: !!user } });
  const { data: tokenBalance } = useReadContract({ address: tokenAddress,   abi: ERC20ABI, functionName: "balanceOf", args: user ? [user] : undefined, query: { enabled: !!user } });

  // Allowances
  const { data: usdcAllowance,  refetch: refetchUsdcAllow  } = useReadContract({ address: ADDRESSES.usdc, abi: ERC20ABI, functionName: "allowance", args: user ? [user, ADDRESSES.zap] : undefined, query: { enabled: !!user } });
  const { data: tokenAllowance, refetch: refetchTokenAllow } = useReadContract({ address: tokenAddress,   abi: ERC20ABI, functionName: "allowance", args: user ? [user, ADDRESSES.zap] : undefined, query: { enabled: !!user } });

  const grossUsdc  = amount && tab === "buy"  ? parseUnits(amount, 18) : 0n;
  const tokensIn   = amount && tab === "sell" ? parseUnits(amount, 18) : 0n;
  const netUsdc    = grossUsdc * 99n / 100n;

  // Previews
  const { data: previewBuy } = useReadContract({
    address: ADDRESSES.router,
    abi: RouterABI as never,
    functionName: "previewBuy",
    args: [pairAddress, netUsdc],
    query: { enabled: tab === "buy" && netUsdc > 0n },
  }) as { data: [bigint, bigint, bigint] | undefined };

  const { data: previewSell } = useReadContract({
    address: ADDRESSES.router,
    abi: RouterABI as never,
    functionName: "previewSell",
    args: [pairAddress, tokensIn],
    query: { enabled: tab === "sell" && tokensIn > 0n },
  }) as { data: [bigint, bigint, bigint] | undefined };

  useEffect(() => {
    if (isSuccess) {
      setAmount("");
      reset();
      refetchUsdcAllow();
      refetchTokenAllow();
    }
  }, [isSuccess, reset, refetchUsdcAllow, refetchTokenAllow]);

  const isAntiSnipeActive = false;

  const needsUsdcApproval  = tab === "buy"  && grossUsdc > 0n && ((usdcAllowance  as bigint) ?? 0n) < grossUsdc;
  const needsTokenApproval = tab === "sell" && tokensIn  > 0n && ((tokenAllowance as bigint) ?? 0n) < tokensIn;

  function handleApprove() {
    if (tab === "buy") {
      writeContract({ address: ADDRESSES.usdc, abi: ERC20ABI, functionName: "approve", args: [ADDRESSES.zap, grossUsdc * 100n] });
    } else {
      writeContract({ address: tokenAddress, abi: ERC20ABI, functionName: "approve", args: [ADDRESSES.zap, tokensIn * 100n] });
    }
  }

  function handleTrade() {
    if (tab === "buy" && isAntiSnipeActive) return;

    const deadline = BigInt(Math.floor(Date.now() / 1000) + 300);
    if (tab === "buy") {
      const minOut = previewBuy ? previewBuy[0] * BigInt(100 - slippage) / 100n : 0n;
      writeContract({ address: ADDRESSES.zap, abi: ZapABI as never, functionName: "buy", args: [tokenAddress, grossUsdc, minOut, deadline] });
    } else {
      const grossOut = previewSell ? previewSell[0] : 0n;
      const netOut   = grossOut * 99n / 100n;
      const minOut   = netOut * BigInt(100 - slippage) / 100n;
      writeContract({ address: ADDRESSES.zap, abi: ZapABI as never, functionName: "sell", args: [tokenAddress, tokensIn, minOut, deadline] });
    }
  }

  const usdcBal   = usdcBalance  ? +formatUnits(usdcBalance  as bigint, 18) : 0;
  const tokenBal  = tokenBalance ? +formatUnits(tokenBalance as bigint, 18) : 0;

  const tokensOut = previewBuy  ? +formatUnits(previewBuy[0],  18)                : null;
  const rawUsdcOut = previewSell ? +formatUnits(previewSell[0], 18) * 0.99 : null;

  const isLoading   = isPending || isConfirming;
  const needsApprove = needsUsdcApproval || needsTokenApproval;
  const canTrade    = isConnected && !!amount && +amount > 0 && !isAntiSnipeActive;

  const feeAmt     = grossUsdc > 0n ? +formatUnits(grossUsdc - netUsdc, 18) : 0;
  const pctProgress = tab === "buy"
    ? Math.min((grossUsdc > 0n ? (usdcBal > 0 ? +formatUnits(grossUsdc, 18) / usdcBal * 100 : 0) : 0), 100)
    : 0;

  return (
    <div className="card p-5 space-y-4">
      {/* Tab */}
      <div className="tab-strip">
        <button className={`tab-item ${tab === "buy"  ? "active" : "inactive"}`} onClick={() => { setTab("buy");  setAmount(""); }}>Buy</button>
        <button className={`tab-item ${tab === "sell" ? "active" : "inactive"}`} onClick={() => { setTab("sell"); setAmount(""); }}>Sell</button>
      </div>

      {!isConnected ? (
        <div className="text-center py-8">
          <div className="text-3xl mb-3">✦</div>
          <p className="text-astral-muted text-sm">Connect wallet to trade</p>
        </div>
      ) : (
        <>
          {/* Balance row */}
          <div className="flex justify-between items-center text-xs">
            <span className="text-astral-muted">Balance</span>
            <button
              className="text-astral-accent hover:text-astral-bright transition-colors mono"
              onClick={() => setAmount(tab === "buy" ? usdcBal.toFixed(2) : tokenBal.toFixed(2))}
            >
              {tab === "buy"
                ? `${usdcBal.toLocaleString("en-US", { maximumFractionDigits: 2 })} USDC`
                : `${tokenBal.toLocaleString("en-US", { maximumFractionDigits: 2 })} ${tokenSymbol}`
              }
            </button>
          </div>

          {/* Amount input */}
          <div className="relative">
            <input
              className="input text-lg font-semibold pr-20"
              type="number"
              placeholder="0"
              min="0"
              value={amount}
              onChange={e => setAmount(e.target.value)}
            />
            <div className="absolute right-3 top-1/2 -translate-y-1/2 flex items-center gap-1.5">
              <span className="text-astral-muted text-xs font-medium">
                {tab === "buy" ? "USDC" : tokenSymbol}
              </span>
            </div>
          </div>

          {/* Quick amounts — only for buy */}
          {tab === "buy" && (
            <div className="grid grid-cols-4 gap-1.5">
              {QUICK_AMOUNTS.map(q => (
                <button
                  key={q}
                  onClick={() => setAmount(q)}
                  className={`py-1.5 rounded-lg text-xs font-medium border transition-colors ${
                    amount === q
                      ? "border-astral-accent/50 bg-astral-accent/10 text-astral-accent"
                      : "border-astral-border text-astral-muted hover:border-astral-border2 hover:text-astral-text"
                  }`}
                >
                  ${q}
                </button>
              ))}
            </div>
          )}

          {/* Preview box */}
          {(tokensOut !== null || rawUsdcOut !== null) && (
            <div className="bg-astral-bg rounded-xl p-3.5 space-y-2 border border-astral-border">
              {tab === "buy" && tokensOut !== null && (
                <>
                  <div className="flex justify-between text-xs">
                    <span className="text-astral-muted">Protocol fee (1%)</span>
                    <span className="text-astral-muted mono">−{feeAmt.toFixed(4)} USDC</span>
                  </div>
                  <div className="flex justify-between text-xs">
                    <span className="text-astral-muted">Net to curve</span>
                    <span className="mono">{(+formatUnits(netUsdc, 18)).toFixed(4)} USDC</span>
                  </div>
                  <div className="flex justify-between text-xs border-t border-astral-border pt-2 mt-2">
                    <span className="text-astral-muted">You receive ~</span>
                    <span className="text-astral-green font-semibold mono">
                      {tokensOut.toLocaleString("en-US", { maximumFractionDigits: 2 })} {tokenSymbol}
                    </span>
                  </div>
                </>
              )}
              {tab === "sell" && rawUsdcOut !== null && (
                <>
                  <div className="flex justify-between text-xs">
                    <span className="text-astral-muted">Gross USDC out</span>
                    <span className="mono">{(rawUsdcOut / 0.99).toFixed(4)} USDC</span>
                  </div>
                  <div className="flex justify-between text-xs">
                    <span className="text-astral-muted">Protocol fee (1%)</span>
                    <span className="text-astral-muted mono">−{(rawUsdcOut / 0.99 * 0.01).toFixed(4)} USDC</span>
                  </div>
                  <div className="flex justify-between text-xs border-t border-astral-border pt-2 mt-2">
                    <span className="text-astral-muted">You receive ~</span>
                    <span className="text-astral-green font-semibold mono">
                      {rawUsdcOut.toFixed(4)} USDC
                    </span>
                  </div>
                </>
              )}
              <div className="flex justify-between text-[10px] text-astral-muted pt-1">
                <span>Slippage tolerance</span>
                <span>{slippage}%</span>
              </div>
            </div>
          )}

          {/* CTA */}
          {isSuccess ? (
            <div className="text-center py-2">
              <p className="text-astral-green text-sm font-medium">✓ Transaction confirmed</p>
            </div>
          ) : needsApprove ? (
            <button className="btn-primary w-full" onClick={handleApprove} disabled={isLoading}>
              {isLoading ? "Approving…" : `Approve ${tab === "buy" ? "USDC" : tokenSymbol}`}
            </button>
          ) : (
            <button
              className={`w-full ${tab === "buy" ? "btn-success" : "btn-danger"}`}
              onClick={handleTrade}
              disabled={isLoading || !canTrade}
            >
              {isLoading
                ? (isConfirming ? "Confirming tx…" : "Waiting for wallet…")
                : tab === "buy"
                  ? `Buy ${tokenSymbol}`
                  : `Sell ${tokenSymbol}`
              }
            </button>
          )}

          {/* Perp backing badge */}
          <div className="flex items-center justify-center gap-1.5 text-[10px] text-astral-muted pt-1">
            <span>⚡</span>
            <span>Backed by perpetual futures exposure</span>
          </div>
        </>
      )}
    </div>
  );
}
