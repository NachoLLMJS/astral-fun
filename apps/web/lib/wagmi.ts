"use client";

import { getDefaultConfig } from "@rainbow-me/rainbowkit";
import { bsc } from "wagmi/chains";
import { defineChain } from "viem";

export const anvil = defineChain({
  id: 31337,
  name: "Anvil Local",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: {
    default: { http: ["http://127.0.0.1:8545"] },
  },
});

const isAnvil = process.env.NEXT_PUBLIC_CHAIN === "anvil";

export const wagmiConfig = getDefaultConfig({
  appName: "Astral.fun",
  projectId: process.env.NEXT_PUBLIC_WALLETCONNECT_PROJECT_ID ?? "demo",
  chains: isAnvil ? [anvil] : [bsc],
  ssr: true,
});

export const activeChain = isAnvil ? anvil : bsc;
