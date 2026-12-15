import { useEffect, useState } from "react";

// Colors live in styles/tokens.css under [data-theme="…"]; this is only the list.
export const THEMES = [
  { id: "blue-hour", name: "Blue Hour", note: "The default" },
  { id: "green-room", name: "Green Room", note: "The Spotify green" },
  { id: "sad-hours", name: "Sad Hours", note: "Dark, slow, a little rain" },
  { id: "ember", name: "Ember", note: "The old orange" },
  { id: "violet", name: "Violet", note: "Soft purple" },
  { id: "rose", name: "Rose", note: "Warm pink" },
  { id: "mono", name: "Mono", note: "No color at all" },
] as const;

export type ThemeId = (typeof THEMES)[number]["id"];

const key = "homeroom.automatic.theme";

function stored(): ThemeId {
  try {
    const saved = localStorage.getItem(key);
    return THEMES.find((t) => t.id === saved)?.id ?? "blue-hour";
  } catch {
    return "blue-hour"; // storage can be off in embedded webviews
  }
}

export function useTheme() {
  const [theme, setTheme] = useState<ThemeId>(stored);
  useEffect(() => {
    document.documentElement.setAttribute("data-theme", theme);
    try {
      localStorage.setItem(key, theme);
    } catch {
      /* theme still applies for this session */
    }
  }, [theme]);
  return [theme, setTheme] as const;
}
