import { sendDesktopRequest, type DesktopState } from "../components/classbell/desktop";
import { Card } from "../components/hr/Card";
import { Switch } from "../components/hr/Switch";
import { THEMES, type ThemeId } from "./themes";
import styles from "./Pages.module.css";

export const VERSION = "1.1.0";

type Props = { desktop: DesktopState | null; theme: ThemeId; onTheme: (theme: ThemeId) => void };

export function SettingsPage({ desktop, theme, onTheme }: Props) {
  const disabled = !desktop?.settingsAvailable;
  return (
    <div className={styles.page}>
      <div className={styles.columns}>
        <Card title="Theme" helper="Changes the accent and the color of the class card on Home.">
          <div className={styles.themes}>
            {THEMES.map((option) => (
              <button
                key={option.id}
                type="button"
                data-theme={option.id}
                aria-pressed={theme === option.id}
                onClick={() => onTheme(option.id)}
                className={styles.swatch}
              >
                <span className={styles.swatchArt} aria-hidden />
                <span className={styles.swatchName}>{option.name}</span>
                <span className={styles.swatchNote}>{option.note}</span>
              </button>
            ))}
          </div>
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
            {desktop?.settingsError && (
              <p role="alert" className={styles.error}>
                {desktop.settingsError}
              </p>
            )}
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
