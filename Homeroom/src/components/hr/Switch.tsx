import { useId, type ReactNode } from "react";
import styles from "./Switch.module.css";

type Props = {
  label: ReactNode;
  helper?: ReactNode;
  isChecked: boolean;
  onChange: (checked: boolean) => void;
  isDisabled?: boolean;
  /** Hide the visible label (keep it for screen readers), e.g. in the now bar. */
  isCompact?: boolean;
  ariaLabel?: string;
};

/** Immediate on/off. Use a Checkbox for choices that wait for a Save button. */
export function Switch({
  label,
  helper,
  isChecked,
  onChange,
  isDisabled,
  isCompact,
  ariaLabel,
}: Props) {
  const helperId = useId();
  return (
    <label
      className={styles.row}
      data-compact={isCompact || undefined}
      data-disabled={isDisabled || undefined}
    >
      <span className={styles.text}>
        <span className={styles.label}>{label}</span>
        {helper && !isCompact && (
          <span id={helperId} className={styles.helper}>
            {helper}
          </span>
        )}
      </span>
      <button
        type="button"
        role="switch"
        aria-checked={isChecked}
        aria-label={ariaLabel}
        aria-describedby={helper && !isCompact ? helperId : undefined}
        disabled={isDisabled}
        onClick={() => onChange(!isChecked)}
        className={styles.track}
      >
        <span className={styles.thumb} />
      </button>
    </label>
  );
}
