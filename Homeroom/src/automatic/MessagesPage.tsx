import { useEffect, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { Shuffle } from "lucide-react";
import {
  errorFor,
  sendDesktopRequest,
  type ChatMode,
  type DesktopState,
  type MessageStyle,
} from "../components/classbell/desktop";
import { Button } from "../components/hr/Button";
import { Card } from "../components/hr/Card";
import { Input } from "../components/hr/Input";
import { Segmented } from "../components/hr/Segmented";
import styles from "./Pages.module.css";

const modes = [
  { value: "Off", label: "Off" },
  { value: "DraftOnly", label: "Draft only" },
  { value: "AutoSend", label: "Auto-send" },
] as const;
const modeLine: Record<ChatMode, string> = {
  Off: "Homeroom joins but stays quiet in chat.",
  DraftOnly: "Homeroom types the line in Teams chat. You press send.",
  AutoSend: "Homeroom sends the line by itself once you're in the meeting.",
};
const stylesOf = [
  { value: "Generated", label: "Make one up" },
  { value: "Custom", label: "My own words" },
] as const;

// Same rule as TeamsMeeting.ValidChatMessage: one line, no control characters, up to 160.
function valid(message: string) {
  return (
    message.trim().length > 0 &&
    message.length <= 160 &&
    ![...message].some((ch) => {
      const code = ch.codePointAt(0)!;
      return code < 32 || (code >= 127 && code < 160) || code === 0x2028 || code === 0x2029;
    })
  );
}

function SubjectLine({
  subject,
  saved,
  fallback,
  onSave,
  isDisabled,
}: {
  subject: string;
  saved: string | undefined;
  fallback: string;
  onSave: (value: string) => void;
  isDisabled: boolean;
}) {
  const [value, setValue] = useState(saved ?? "");
  useEffect(() => setValue(saved ?? ""), [saved]);
  const dirty = value !== (saved ?? "");
  // Emptying the box removes the override, so the subject uses the default message again.
  const clearing = dirty && value.trim() === "";
  return (
    <li className={styles.subject}>
      <span className={styles.subjectName}>{subject}</span>
      <Input
        label={`${subject} message`}
        isLabelHidden
        placeholder={fallback}
        value={value}
        maxLength={160}
        onChange={(e) => setValue(e.target.value)}
        isDisabled={isDisabled}
      />
      <Button
        size="sm"
        variant={dirty ? "primary" : "ghost"}
        isDisabled={!dirty || !(clearing || valid(value)) || isDisabled}
        onClick={() => onSave(clearing ? "" : value)}
      >
        {clearing ? "Use default" : dirty ? "Save" : "Saved"}
      </Button>
    </li>
  );
}

export function MessagesPage({ desktop }: { desktop: DesktopState | null }) {
  const reduceMotion = useReducedMotion();
  const [message, setMessage] = useState(desktop?.chatMessage ?? "");
  const [shuffling, setShuffling] = useState(false);
  useEffect(() => {
    if (desktop) setMessage(desktop.chatMessage);
  }, [desktop?.chatMessage]); // eslint-disable-line react-hooks/exhaustive-deps

  if (!desktop)
    return (
      <div className={styles.page}>
        <p className={styles.pageLine}>Connecting to Homeroom…</p>
      </div>
    );

  const style: MessageStyle = desktop.messageStyle ?? "Generated";
  const disabled = !desktop.settingsAvailable;
  const saveMode = (mode: ChatMode) =>
    sendDesktopRequest({ action: "saveChat", subject: "", mode, value: desktop.chatMessage });
  const shuffle = () => {
    setShuffling(true);
    sendDesktopRequest({ action: "shuffleSamples" });
    window.setTimeout(() => setShuffling(false), 420);
  };
  const samples = desktop.chatSamples ?? [];
  const error = errorFor(desktop, "chat");

  return (
    <div className={styles.page}>
      <div className={styles.pageHead}>
        <p className={styles.pageLine}>
          What Homeroom says in the meeting chat after it gets you in.
        </p>
      </div>

      <div className={styles.columns}>
        <Card
          title="What it says"
          helper={
            style === "Generated"
              ? "A new Taglish line every class: chill greeting, present, sometimes a thanks. Casing and punctuation change too, and it won't repeat your last 20."
              : "The same words every class. Set a different line for any subject below."
          }
        >
          <Segmented
            id="message-style"
            label="Message style"
            options={stylesOf}
            value={style}
            isDisabled={disabled}
            onSelect={(value) => sendDesktopRequest({ action: "setMessageStyle", value })}
          />

          {style === "Generated" ? (
            <>
              <div className={styles.samplesHead}>
                <span className={styles.samplesLabel}>Could say</span>
                <Button
                  size="sm"
                  variant="ghost"
                  icon={<Shuffle aria-hidden className={styles.shuffleIcon} />}
                  onClick={shuffle}
                  className={shuffling ? styles.shuffling : undefined}
                >
                  Shuffle
                </Button>
              </div>
              <ul className={styles.samples} aria-live="polite">
                <AnimatePresence mode="popLayout" initial={false}>
                  {samples.map((line, index) => (
                    <motion.li
                      key={line}
                      layout={!reduceMotion}
                      className={styles.bubble}
                      initial={reduceMotion ? false : { opacity: 0, y: 12, scale: 0.96 }}
                      animate={{ opacity: 1, y: 0, scale: 1 }}
                      exit={reduceMotion ? {} : { opacity: 0, x: -16 }}
                      transition={{
                        type: "spring",
                        stiffness: 380,
                        damping: 28,
                        delay: index * 0.04,
                      }}
                    >
                      {line}
                    </motion.li>
                  ))}
                </AnimatePresence>
              </ul>
            </>
          ) : (
            <div className={styles.custom}>
              <form
                className={styles.row}
                onSubmit={(e) => {
                  e.preventDefault();
                  if (valid(message))
                    sendDesktopRequest({
                      action: "saveChat",
                      subject: "",
                      mode: desktop.chatMode,
                      value: message,
                    });
                }}
              >
                <Input
                  label="Default message"
                  value={message}
                  maxLength={160}
                  onChange={(e) => setMessage(e.target.value)}
                  isDisabled={disabled}
                  helper={`${message.length}/160`}
                  error={message && !valid(message) ? "One line, up to 160 characters." : undefined}
                />
                <Button
                  type="submit"
                  variant="primary"
                  isDisabled={disabled || !valid(message) || message === desktop.chatMessage}
                >
                  {message === desktop.chatMessage ? "Saved" : "Save"}
                </Button>
              </form>
              <ul className={styles.subjects} aria-label="Per subject">
                {(desktop.subjects ?? []).map((subject) => (
                  <SubjectLine
                    key={subject}
                    subject={subject}
                    saved={desktop.subjectMessages?.[subject]}
                    fallback={desktop.chatMessage}
                    isDisabled={disabled}
                    onSave={(value) =>
                      sendDesktopRequest({
                        action: "saveChat",
                        subject,
                        mode: desktop.chatMode,
                        value,
                      })
                    }
                  />
                ))}
              </ul>
            </div>
          )}
        </Card>

        <Card
          title="When you're in"
          helper="Once per class, after Teams shows you're in the meeting."
        >
          <Segmented
            id="chat-mode"
            label="Chat mode"
            options={modes}
            value={desktop.chatMode}
            isDisabled={disabled}
            onSelect={saveMode}
          />
          <p className={styles.modeLine}>{modeLine[desktop.chatMode]}</p>
          {error && (
            <p role="alert" className={styles.error}>
              {error}
            </p>
          )}
        </Card>
      </div>
    </div>
  );
}
