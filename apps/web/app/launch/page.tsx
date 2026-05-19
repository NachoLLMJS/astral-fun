import { Header } from "@/components/Header";
import { LaunchForm } from "@/components/LaunchForm";

export default function LaunchPage() {
  return (
    <div className="min-h-screen bg-astral-bg">
      <Header />
      <main className="max-w-7xl mx-auto px-6 py-12">
        <div className="mb-8 text-center">
          <p className="text-xs text-astral-accent mb-2">Create flow</p>
          <h1 className="text-3xl font-bold text-astral-bright mb-3">Launch a meme token</h1>
          <p className="text-astral-muted text-sm max-w-md mx-auto">
            Choose an asset, direction and leverage. Astral handles the bonding curve,
            perp backing, graduation and LP lock.
          </p>
        </div>
        <LaunchForm />
      </main>
    </div>
  );
}
