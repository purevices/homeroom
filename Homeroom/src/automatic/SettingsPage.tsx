import { errorFor, sendDesktopRequest, type DesktopState } from "../components/classbell/desktop";
import { Card } from "../components/hr/Card";
import { Switch } from "../components/hr/Switch";
import type { ThemeId } from "./themes";
import { ThemePicker } from "./ThemePicker";
import { EffectsSettings } from "./EffectsSettings";
import { PowerKeys } from "./PowerKeys";
import styles from "./Pages.module.css";

export const VERSION = "2.1.0";

type Props = { desktop: DesktopState | null; theme: ThemeId; onTheme: (theme: ThemeId) => void };

export function SettingsPage({ desktop, theme, onTheme }: Props) {
  const disabled = !desktop?.settingsAvailable;
  const error = errorFor(desktop, "general");
  return (
    <div className={styles.page}>
      <div className={styles.columns}>
        <Card
          title="Theme"
          helper="Each theme has its own scene on the Home card and a lighter layer across the whole window. Tune them below."
        >
          <ThemePicker theme={theme} onTheme={onTheme} />
          <EffectsSettings theme={theme} />
        </Card>

        <div className={styles.stack}>
          <Card title="General">
            <div className={styles.switches}>
              <Switch
                label="Auto-join classes"
                helper="Open Teams by itself at class time."
                isChecked={desktop?.autoJoin ?? false}
                isDisabled={disabled}
                onChange={(enabled) => sendDesktopRequest({ action: "setAutoJoin", enabled })}
              />
              <Switch
                label={desktop?.platform === "macos" ? "Start at login" : "Start with Windows"}
                helper="Run quietly in the tray after you sign in."
                isChecked={desktop?.startup ?? false}
                isDisabled={disabled}
                onChange={(enabled) => sendDesktopRequest({ action: "setStartup", enabled })}
              />
            </div>
            {error && (
              <p role="alert" className={styles.error}>
                {error}
              </p>
            )}
          </Card>
          <Card title="Powers" helper="Right-click anywhere for the wheel, or press 1 to 7.">
            <PowerKeys />
          </Card>
          <Card title="About">
            <div className={styles.about}>
              <span>Homeroom Automatic {VERSION}</span>
              <span>Grade 9 Orosa · Qatar time (UTC+3)</span>
              <span>Closing the window keeps it running in the tray.</span>
            </div>
          </Card>
        </div>
      </div>
    </div>
  );
}
