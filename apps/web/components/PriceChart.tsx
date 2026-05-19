"use client";

import { useState, useEffect } from "react";

type Point = { t: number; p: number; side: string };

interface Props {
  tokenAddress: string;
}

const BACKEND = process.env.NEXT_PUBLIC_BACKEND_URL ?? "http://localhost:4000";

export function PriceChart({ tokenAddress }: Props) {
  const [points, setPoints] = useState<Point[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    if (!tokenAddress) return;
    setLoading(true);
    fetch(`${BACKEND}/tokens/${tokenAddress}/chart`)
      .then(r => r.json())
      .then((data: Point[]) => { setPoints(data); setLoading(false); })
      .catch(() => setLoading(false));
  }, [tokenAddress]);

  // Poll every 10s for new trades
  useEffect(() => {
    if (!tokenAddress) return;
    const id = setInterval(() => {
      fetch(`${BACKEND}/tokens/${tokenAddress}/chart`)
        .then(r => r.json())
        .then((data: Point[]) => setPoints(data))
        .catch(() => null);
    }, 10_000);
    return () => clearInterval(id);
  }, [tokenAddress]);

  if (loading) {
    return <div className="skeleton h-40 w-full rounded-xl" />;
  }

  if (points.length === 0) {
    return (
      <div className="flex items-center justify-center h-40 text-astral-muted text-sm">
        No trade history yet — be the first to buy
      </div>
    );
  }

  // If only 1 point, duplicate it shifted 1s so the chart renders
  const chartPoints = points.length === 1
    ? [{ ...points[0], t: points[0].t - 1 }, points[0]]
    : points;

  // ── SVG chart ───────────────────────────────────────────────────────────────

  const W = 480;
  const H = 160;
  const PAD = { top: 12, right: 16, bottom: 28, left: 58 };
  const chartW = W - PAD.left - PAD.right;
  const chartH = H - PAD.top - PAD.bottom;

  const prices = chartPoints.map(p => p.p);
  const times  = chartPoints.map(p => p.t);

  const minP = Math.min(...prices);
  const maxP = Math.max(...prices);
  const minT = Math.min(...times);
  const maxT = Math.max(...times);

  const rangeP = maxP - minP || minP * 0.1 || 1e-9;
  const rangeT = maxT - minT || 1;

  const toX = (t: number) => ((t - minT) / rangeT) * chartW;
  const toY = (p: number) => chartH - ((p - minP) / rangeP) * chartH;

  const pathPts = chartPoints.map(pt => `${toX(pt.t).toFixed(1)},${toY(pt.p).toFixed(1)}`);
  const linePath = "M" + pathPts.join(" L");

  // Area fill
  const areaPath = `M${toX(chartPoints[0].t).toFixed(1)},${chartH} ` +
    pathPts.map(p => `L${p}`).join(" ") +
    ` L${toX(chartPoints[chartPoints.length - 1].t).toFixed(1)},${chartH} Z`;

  // Last price dot (use real last point, not the duplicated one)
  const lastPt = points[points.length - 1];
  const lastX = toX(lastPt.t);
  const lastY = toY(lastPt.p);

  // Y axis labels (4 ticks)
  const yTicks = [0, 0.33, 0.66, 1].map(t => {
    const price = minP + t * rangeP;
    const y     = chartH - t * chartH;
    const label = price < 1e-6
      ? (price * 1e9).toFixed(2) + "n"
      : price < 1e-3
      ? (price * 1e6).toFixed(2) + "μ"
      : price < 1
      ? price.toFixed(6)
      : price.toFixed(4);
    return { y, label };
  });

  // X axis labels (3 ticks)
  const xTicks = [0, 0.5, 1].map(t => ({
    x:     t * chartW,
    label: new Date((minT + t * rangeT) * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }),
  }));

  // Color based on price direction
  const isUp = points[points.length - 1].p >= points[0].p;
  // Use real points for trade dots (skip the virtual duplicate)
  const lineColor  = isUp ? "#1de9a0" : "#ff6b6b";
  const gradId     = `priceGrad-${tokenAddress.slice(2, 8)}`;

  return (
    <svg viewBox={`0 0 ${W} ${H}`} className="w-full" style={{ height: H }}>
      <defs>
        <linearGradient id={gradId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%"   stopColor={lineColor} stopOpacity="0.25" />
          <stop offset="100%" stopColor={lineColor} stopOpacity="0" />
        </linearGradient>
        <clipPath id={`clip-${tokenAddress.slice(2, 8)}`}>
          <rect x="0" y="0" width={chartW} height={chartH} />
        </clipPath>
      </defs>

      <g transform={`translate(${PAD.left},${PAD.top})`}>
        {/* Grid lines */}
        {yTicks.map(({ y }) => (
          <line key={y} x1={0} y1={y} x2={chartW} y2={y}
            stroke="#1c2040" strokeWidth="1" strokeDasharray="3,4" />
        ))}

        {/* Area */}
        <path d={areaPath} fill={`url(#${gradId})`}
          clipPath={`url(#clip-${tokenAddress.slice(2, 8)})`} />

        {/* Line */}
        <path d={linePath} fill="none" stroke={lineColor} strokeWidth="2"
          clipPath={`url(#clip-${tokenAddress.slice(2, 8)})`} />

        {/* Trade dots — buy green, sell red */}
        {points.map((pt, i) => (
          <circle key={i}
            cx={toX(pt.t)} cy={toY(pt.p)} r={2.5}
            fill={pt.side === "buy" ? "#1de9a0" : "#ff6b6b"}
            opacity={0.7}
          />
        ))}

        {/* Last price dot (bigger) */}
        <circle cx={lastX} cy={lastY} r={5} fill={lineColor} />
        <circle cx={lastX} cy={lastY} r={9} fill={lineColor} opacity={0.15} />

        {/* Y axis labels */}
        {yTicks.map(({ y, label }) => (
          <text key={y} x={-6} y={y + 3} textAnchor="end"
            fill="#454d70" fontSize="9" className="mono">{label}</text>
        ))}

        {/* X axis labels */}
        {xTicks.map(({ x, label }) => (
          <text key={x} x={x} y={chartH + 16} textAnchor="middle"
            fill="#454d70" fontSize="9">{label}</text>
        ))}

        {/* Axes */}
        <line x1={0} y1={0} x2={0} y2={chartH} stroke="#1c2040" strokeWidth="1" />
        <line x1={0} y1={chartH} x2={chartW} y2={chartH} stroke="#1c2040" strokeWidth="1" />
      </g>
    </svg>
  );
}
