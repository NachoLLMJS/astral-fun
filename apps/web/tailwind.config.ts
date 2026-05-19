import type { Config } from "tailwindcss";

const config: Config = {
  content: [
    "./app/**/*.{ts,tsx}",
    "./components/**/*.{ts,tsx}",
  ],
  theme: {
    extend: {
      colors: {
        astral: {
          bg:      "#05060e",
          surface: "#0c0e1a",
          surface2:"#111426",
          border:  "#1c2040",
          border2: "#252a50",
          muted:   "#454d70",
          text:    "#b8c0e0",
          bright:  "#e4e8ff",
          accent:  "#7b86ff",
          accent2: "#a78bfa",
          green:   "#1de9a0",
          red:     "#ff4d6d",
          gold:    "#f5c542",
        },
      },
      fontFamily: {
        sans: ["Inter", "sans-serif"],
        mono: ["'JetBrains Mono'", "monospace"],
      },
    },
  },
  plugins: [],
};

export default config;
