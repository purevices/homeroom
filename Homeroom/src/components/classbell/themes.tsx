import { useEffect, useRef, useState } from "react";
import { motion } from "motion/react";
import { Check, X } from "lucide-react";

// Name, canvas, accent, secondary accent, gradient start and end.
const palettes = [
  ["Original", "#1a120e", "#ff8442", "#ffbb65", "#713515", "#54271e"],
  ["Electric Blue", "#07132b", "#58aaff", "#68f3ff", "#174793", "#105263"],
  ["Jazz", "#17112c", "#4ee1cf", "#dc74ef", "#593466", "#175554"],
  ["Tamaraw", "#0c2017", "#f7cf43", "#66cf81", "#235337", "#686020"],
  ["Aurora", "#101c2d", "#82eed4", "#aa91ff", "#224c52", "#493770"],
  ["Cherry Soda", "#291019", "#ff849e", "#ffbb75", "#6c263c", "#78402c"],
  ["Midnight", "#0b1020", "#a8bfff", "#7385da", "#253861", "#302d50"],
  ["Matcha", "#172015", "#b5d88a", "#efe2a4", "#3c5231", "#544f30"],
  ["Synthwave", "#200c32", "#ff83ce", "#8e97ff", "#482d70", "#76285c"],
  ["Ocean Glass", "#0c2028", "#79dced", "#86edb6", "#165268", "#255d51"],
  ["Lavender", "#201927", "#d5aeff", "#f6c3db", "#493756", "#5f4359"],
  ["Solar Flare", "#23150e", "#ffb84d", "#ff795d", "#78401d", "#722a27"],
  ["Graphite", "#16181b", "#d4d9e1", "#929da9", "#424954", "#2b3139"],
  ["Rosewood", "#25181d", "#ebb0ad", "#cb959e", "#59333e", "#513c36"],
  ["Arcade", "#11162c", "#9bfc69", "#36cbef", "#253768", "#3c5a2e"],
  ["Blue Note", "#101d28", "#84bcea", "#eab76e", "#193f66", "#5d4930"],
  ["Orchid", "#241226", "#ef9de9", "#a68aff", "#5c2e64", "#433769"],
  ["Citrus", "#192015", "#e2ed63", "#7ddba8", "#41532a", "#626021"],
  ["Ember", "#251210", "#ff916a", "#edbb71", "#69291e", "#694320"],
  ["Glacier", "#12212a", "#ade6ff", "#cdd5f7", "#31586b", "#424e6b"],
  ["Mocha", "#231a16", "#e5bc95", "#c89e88", "#503a2c", "#654b41"],
  ["Watermelon", "#201a22", "#ff95a3", "#84d9a5", "#5e3045", "#285946"],
  ["Peacock", "#0e1b22", "#4fd5c1", "#a8a1ff", "#184f50", "#413867"],
  ["Golden Hour", "#251b21", "#ffd080", "#f29aaa", "#744d25", "#693a52"],
] as const;

const storageKey = "homeroom.manual.theme";
function readStoredTheme() {
  try {
    return localStorage.getItem(storageKey);
  } catch {
    // Some embedded webviews disable storage for custom schemes.
    return null;
  }
}
function storeTheme(name: string) {
  try {
    localStorage.setItem(storageKey, name);
  } catch {
    // Theme persistence is optional; the dashboard still works.
  }
}
function background([, base, , , start, end]: typeof palettes[number]) {
  return `linear-gradient(128deg, ${start} 0%, ${base} 54%, ${end} 100%)`;
}
export function useManualTheme(manual: boolean) {
  const [name, setName] = useState(() => {
    if (!manual) return "Original";
    const saved = readStoredTheme();
    return palettes.find(([n]) => n === saved)?.[0] ?? "Original";
  });
  useEffect(() => {
    if (!manual) return;
    const palette = palettes.find(([n]) => n === name)!;
    const [, base, accent, secondary, start, end] = palette;
    const vars = {
      "--background": base, "--primary": accent, "--glow": accent, "--ring": accent,
      "--grip-start": start, "--grip-end": end, "--theme-secondary": secondary,
      "--primary-foreground": base, "--gradient-bg": background(palette),
      "--card": `color-mix(in srgb, color-mix(in srgb, ${base} 91%, #a6afbd) 85%, transparent)`,
      "--surface": `color-mix(in srgb, ${base} 88%, #adb6c4)`,
      "--accent": `color-mix(in srgb, ${base} 78%, ${accent})`,
      "--foreground": "#f8f5f4", "--muted-foreground": `color-mix(in srgb, #b5b5bb 85%, ${secondary})`,
    };
    const style = document.documentElement.style;
    Object.entries(vars).forEach(([key, value]) => style.setProperty(key, value));
    storeTheme(name);
    return () => Object.keys(vars).forEach(key => style.removeProperty(key));
  }, [manual, name]);
  return { name, setName };
}

export function ThemeBackdrop() {
  const layer = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const media = matchMedia("(hover: hover) and (pointer: fine) and (prefers-reduced-motion: no-preference)");
    let frame = 0, x = 0, y = 0;
    const paint = () => {
      frame = 0;
      layer.current?.style.setProperty("--pointer-x", x + "px");
      layer.current?.style.setProperty("--pointer-y", y + "px");
    };
    const move = (event: PointerEvent) => {
      if (!media.matches || event.pointerType === "touch") return;
      x = (event.clientX - innerWidth / 2) * 0.84;
      y = (event.clientY - innerHeight / 2) * 0.84;
      if (!frame) frame = requestAnimationFrame(paint);
    };
    const reset = () => { x = y = 0; cancelAnimationFrame(frame); paint(); };
    window.addEventListener("pointermove", move);
    document.documentElement.addEventListener("pointerleave", reset);
    window.addEventListener("blur", reset);
    media.addEventListener("change", reset);
    return () => {
      cancelAnimationFrame(frame);
      window.removeEventListener("pointermove", move);
      document.documentElement.removeEventListener("pointerleave", reset);
      window.removeEventListener("blur", reset);
      media.removeEventListener("change", reset);
    };
  }, []);
  return <div aria-hidden className="pointer-events-none fixed inset-0 -z-10 overflow-hidden"><div className="theme-backdrop" ref={layer} /></div>;
}

export function Appearance({ theme, close }: { theme: ReturnType<typeof useManualTheme>; close: () => void }) {
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => { heading.current?.focus(); }, []);
  return <motion.main initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }}
    transition={{ type: "spring", stiffness: 280, damping: 25 }} onKeyDown={e => { if (e.key === "Escape") close(); }}
    className="glass squircle p-5">
    <div className="mb-4 flex items-center justify-between">
      <div><p className="text-sm text-muted-foreground">Settings</p><h1 ref={heading} tabIndex={-1} className="text-3xl font-bold outline-none">Themes</h1></div>
      <button aria-label="Close settings" onClick={close} className="rounded-xl p-2 hover:bg-accent"><X /></button>
    </div>
    <div className="grid grid-cols-4 gap-3 lg:grid-cols-6">
      {palettes.map(p => <motion.button key={p[0]} aria-pressed={theme.name === p[0]} onClick={() => theme.setName(p[0])}
        whileTap={{ scale: .97 }} className="relative overflow-hidden rounded-xl border bg-surface text-left aria-pressed:border-primary">
        <span aria-hidden className="grid h-16 grid-cols-[1.35fr_1fr] gap-2 p-3" style={{ background: background(p) }}>
          <span className="grid content-center gap-1">
            <span className="flex items-center gap-1 rounded border px-1 py-1" style={{ borderColor: p[2], background: p[2] + "12" }}><span className="size-2 rounded-sm" style={{ background: p[2] }} /><span className="h-1 w-1/2 rounded bg-white/60" /></span>
            <span className="h-2 rounded-sm bg-white/10" />
          </span>
          <span className="grid content-center gap-1 rounded bg-white/5 px-1.5"><span className="h-1 w-2/3 rounded bg-white/60" /><span className="h-2 rounded" style={{ background: p[2] }} /></span>
        </span>
        {theme.name === p[0] && <Check aria-hidden className="absolute right-2 top-2 size-5 rounded-full bg-background p-0.5 text-primary" />}
        <span className="block px-3 py-2 text-sm font-semibold">{p[0]}</span>
      </motion.button>)}
    </div>
  </motion.main>;
}

