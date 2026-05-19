"use client";

// Renders an SVG bonding curve with the current position marked.
// x = USDC raised   y = token price
// price(raised) = (V + raised) / CURVE_SUPPLY   where V = 3000e18

interface Props {
  raised: bigint;
  graduation: bigint;
}

export function BondingCurveChart({ raised, graduation }: Props) {
  const V    = 3_000;        // virtual seed in $
  const grad = Number(graduation) / 1e18;
  const cur  = Number(raised)     / 1e18;

  const W = 480;
  const H = 160;
  const PAD = { top: 12, right: 16, bottom: 28, left: 52 };
  const chartW = W - PAD.left - PAD.right;
  const chartH = H - PAD.top  - PAD.bottom;

  // price range
  const priceAt = (usdc: number) => (V + usdc) / 750_000_000;
  const maxUsdc  = grad * 1.05;
  const minPrice = priceAt(0);
  const maxPrice = priceAt(maxUsdc);

  const toX = (usdc: number)  => (usdc  / maxUsdc)  * chartW;
  const toY = (price: number) => chartH - ((price - minPrice) / (maxPrice - minPrice)) * chartH;

  // Build path
  const points: [number, number][] = [];
  const steps = 80;
  for (let i = 0; i <= steps; i++) {
    const u = (i / steps) * maxUsdc;
    points.push([toX(u), toY(priceAt(u))]);
  }
  const pathD = points.map((p, i) => `${i === 0 ? "M" : "L"}${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(" ");

  // Current position
  const curX = toX(cur);
  const curY = toY(priceAt(cur));
  const gradX = toX(grad);

  // Y axis labels
  const yLabels = [0, 0.25, 0.5, 0.75, 1].map(t => {
    const price = minPrice + t * (maxPrice - minPrice);
    const y     = chartH - t * chartH;
    const label = price < 0.000001
      ? (price * 1e9).toFixed(1) + "n"
      : price < 0.001
      ? (price * 1e6).toFixed(1) + "μ"
      : price.toFixed(6);
    return { y, label };
  });

  // X axis labels
  const xLabels = [0, 0.25, 0.5, 0.75, 1].map(t => ({
    x: t * chartW,
    label: "$" + ((t * grad) / 1000).toFixed(1) + "k",
  }));

  return (
    <svg
      viewBox={`0 0 ${W} ${H}`}
      className="w-full"
      style={{ height: H }}
    >
      <defs>
        <linearGradient id="curveGrad" x1="0" y1="0" x2="1" y2="0">
          <stop offset="0%"   stopColor="#7b86ff" stopOpacity="0.3" />
          <stop offset="100%" stopColor="#1de9a0" stopOpacity="0.3" />
        </linearGradient>
        <linearGradient id="curveLine" x1="0" y1="0" x2="1" y2="0">
          <stop offset="0%"   stopColor="#7b86ff" />
          <stop offset="100%" stopColor="#1de9a0" />
        </linearGradient>
        <clipPath id="chartClip">
          <rect x="0" y="0" width={chartW} height={chartH} />
        </clipPath>
      </defs>

      <g transform={`translate(${PAD.left},${PAD.top})`}>
        {/* Grid lines */}
        {yLabels.map(({ y }) => (
          <line key={y} x1={0} y1={y} x2={chartW} y2={y}
            stroke="#1c2040" strokeWidth="1" strokeDasharray="3,4" />
        ))}

        {/* Graduation line */}
        <line x1={gradX} y1={0} x2={gradX} y2={chartH}
          stroke="#f5c542" strokeWidth="1" strokeDasharray="4,3" opacity="0.6" />
        <text x={gradX + 4} y={10} fill="#f5c542" fontSize="9" opacity="0.8">GRAD</text>

        {/* Area fill up to current */}
        {cur > 0 && (() => {
          const fillPts = points.filter(p => p[0] <= curX + 1);
          const areaD = [
            `M0,${chartH}`,
            ...fillPts.map(p => `L${p[0].toFixed(1)},${p[1].toFixed(1)}`),
            `L${curX.toFixed(1)},${chartH}`,
            "Z",
          ].join(" ");
          return (
            <path d={areaD} fill="url(#curveGrad)" clipPath="url(#chartClip)" />
          );
        })()}

        {/* Curve */}
        <path d={pathD} fill="none" stroke="url(#curveLine)" strokeWidth="2"
          clipPath="url(#chartClip)" />

        {/* Current position dot */}
        {cur > 0 && (
          <>
            <circle cx={curX} cy={curY} r={5} fill="#7b86ff" />
            <circle cx={curX} cy={curY} r={9} fill="#7b86ff" opacity="0.2" />
          </>
        )}

        {/* Y axis labels */}
        {yLabels.map(({ y, label }) => (
          <text key={y} x={-6} y={y + 3} textAnchor="end"
            fill="#454d70" fontSize="9" className="mono">
            {label}
          </text>
        ))}

        {/* X axis labels */}
        {xLabels.map(({ x, label }) => (
          <text key={x} x={x} y={chartH + 16} textAnchor="middle"
            fill="#454d70" fontSize="9">
            {label}
          </text>
        ))}

        {/* Axes */}
        <line x1={0} y1={0} x2={0} y2={chartH} stroke="#1c2040" strokeWidth="1" />
        <line x1={0} y1={chartH} x2={chartW} y2={chartH} stroke="#1c2040" strokeWidth="1" />
      </g>
    </svg>
  );
}
