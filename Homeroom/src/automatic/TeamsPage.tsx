import { useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { CircleCheck, Clock, MicOff, MessageSquareText, RotateCw, Link2 } from "lucide-react";
import { sendDesktopRequest, type DesktopState } from "../components/classbell/desktop";
import { Button } from "../components/hr/Button";
import { Card } from "../components/hr/Card";
import { EmptyState } from "../components/hr/EmptyState";
import { Input } from "../components/hr/Input";
import { isMeetingLink } from "./links";
import { CLASSES as classes } from "./status";
import styles from "./Pages.module.css";

export function TeamsPage({ desktop }: { desktop: DesktopState | null }) {
  const [editing, setEditing] = useState<string | null>(null);
  const [draft, setDraft] = useState("");
  const [touched, setTouched] = useState(false);
  const [practice, setPractice] = useState("");
  const [practiceSent, setPracticeSent] = useState(false);
  const reduceMotion = useReducedMotion();
  const linked = desktop?.linkedSubjects ?? [];
  const draftValid = isMeetingLink(draft);

  const startEdit = (name: string) => {
    setEditing(name);
    setDraft("");
    setTouched(false);
  };
  const save = (name: string) => {
    setTouched(true);
    if (!draftValid) return;
    sendDesktopRequest({ action: "saveLink", subject: name, value: draft.trim() });
    setEditing(null);
  };

  return (
    <div className={styles.page}>
      <div className={styles.pageHead}>
        <p className={styles.pageLine}>
          {desktop
            ? `${linked.length} of ${classes.length} classes have a meeting link.`
            : "Connecting to Homeroom…"}
        </p>
      </div>

      <div className={styles.columns}>
        <Card
          title="Class links"
          helper="Homeroom opens these at class time. Paste the link from the class's Teams meeting invite."
        >
          {desktop && linked.length === 0 && (
            <EmptyState
              icon={<Link2 />}
              heading="No class links yet"
              line="Add the Teams link for each class and Homeroom will join for you."
            />
          )}
          <ul className={styles.links}>
            {classes.map((item) => {
              const Icon = item.icon;
              const hint = desktop?.linkHints?.[item.name];
              const isLinked = linked.includes(item.name);
              const isEditing = editing === item.name;
              return (
                <li key={item.name} className={styles.link} data-editing={isEditing || undefined}>
                  <span className={styles.linkIcon}>
                    <Icon aria-hidden />
                  </span>
                  <span className={styles.linkText}>
                    <span className={styles.linkName}>{item.name}</span>
                    <span className={styles.linkHint} data-missing={!isLinked || undefined}>
                      {isLinked ? (hint ?? "Link saved") : "No link yet"}
                    </span>
                  </span>
                  <span className={styles.linkActions}>
                    {!isEditing && (
                      <Button
                        size="sm"
                        variant="ghost"
                        isDisabled={!desktop?.settingsAvailable}
                        onClick={() => startEdit(item.name)}
                      >
                        {isLinked ? "Change" : "Add link"}
                      </Button>
                    )}
                    <Button
                      size="sm"
                      variant={isLinked ? "secondary" : "ghost"}
                      isDisabled={!desktop || !isLinked}
                      onClick={() =>
                        sendDesktopRequest({
                          action: "joinClass",
                          value: item.name,
                          micOn: false,
                          cameraOn: false,
                        })
                      }
                    >
                      Join
                    </Button>
                  </span>
                  <AnimatePresence initial={false}>
                    {isEditing && (
                      <motion.form
                        className={styles.linkEdit}
                        initial={reduceMotion ? false : { opacity: 0, height: 0 }}
                        animate={{ opacity: 1, height: "auto" }}
                        exit={reduceMotion ? {} : { opacity: 0, height: 0 }}
                        transition={{ duration: 0.2 }}
                        onSubmit={(e) => {
                          e.preventDefault();
                          save(item.name);
                        }}
                      >
                        <Input
                          autoFocus
                          label={`${item.name} Teams link`}
                          isLabelHidden
                          placeholder="https://teams.microsoft.com/l/meetup-join/…"
                          value={draft}
                          onChange={(e) => setDraft(e.target.value)}
                          onBlur={() => draft && setTouched(true)}
                          error={
                            touched && !draftValid
                              ? "That isn't a Teams meeting link. It should start with https://teams.microsoft.com/l/meetup-join/"
                              : undefined
                          }
                        />
                        <Button type="submit" size="md" variant="primary" isDisabled={!draft}>
                          Save
                        </Button>
                        <Button size="md" variant="ghost" onClick={() => setEditing(null)}>
                          Cancel
                        </Button>
                      </motion.form>
                    )}
                  </AnimatePresence>
                </li>
              );
            })}
          </ul>
          {desktop?.settingsError && (
            <p role="alert" className={styles.error}>
              {desktop.settingsError}
            </p>
          )}
        </Card>

        <div className={styles.stack}>
          <Card title="How joining works">
            <ul className={styles.facts}>
              <li className={styles.fact}>
                <Clock aria-hidden />
                <span>
                  <strong>At class time</strong>, or up to 15 minutes late if your PC was asleep.
                </span>
              </li>
              <li className={styles.fact}>
                <MicOff aria-hidden />
                <span>
                  <strong>Mic and camera off</strong> before it asks to join.
                </span>
              </li>
              <li className={styles.fact}>
                <RotateCw aria-hidden />
                <span>
                  <strong>Tries again</strong> up to 4 times, 30 seconds apart, if Teams doesn't
                  answer.
                </span>
              </li>
              <li className={styles.fact}>
                <MessageSquareText aria-hidden />
                <span>
                  <strong>Then the chat line</strong>, once Teams shows you're in the meeting.
                </span>
              </li>
              <li className={styles.fact}>
                <CircleCheck aria-hidden />
                <span>
                  <strong>Keep Windows unlocked</strong> so it can click and type in Teams.
                </span>
              </li>
            </ul>
          </Card>

          <Card
            title="Practice run"
            helper="Opens a meeting without touching your timetable or chat history."
          >
            <form
              className={styles.row}
              onSubmit={(e) => {
                e.preventDefault();
                if (!isMeetingLink(practice)) return;
                sendDesktopRequest({ action: "practice", value: practice.trim() });
                setPracticeSent(true);
              }}
            >
              <Input
                label="Practice Teams link"
                isLabelHidden
                placeholder="Paste any Teams meeting link"
                value={practice}
                onChange={(e) => {
                  setPractice(e.target.value);
                  setPracticeSent(false);
                }}
                error={
                  practice && !isMeetingLink(practice) ? "Not a Teams meeting link" : undefined
                }
                helper={practiceSent ? "Opening Teams…" : undefined}
              />
              <Button
                type="submit"
                variant="secondary"
                isDisabled={!desktop || !isMeetingLink(practice)}
              >
                Test
              </Button>
            </form>
          </Card>
        </div>
      </div>
    </div>
  );
}
