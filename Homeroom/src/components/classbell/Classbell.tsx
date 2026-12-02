import { useEffect, useMemo, useRef, useState } from "react";
import { AnimatePresence, motion, useAnimationControls, useReducedMotion, type Transition } from "motion/react";
import { Bell, Clock, Mic, MicOff, Video, VideoOff, Home, ArrowLeft, ChevronRight, Link2, MessageSquare, SlidersHorizontal, Check, X, Loader2, Minus } from "lucide-react";
import { DAYS, WEEKDAYS, SCHEDULE, classesOn, isTeamsLink, nextClass, nextStart, qatarClock, type ClassItem } from "./data";
import { sendDesktopRequest, useDesktopState, type ChatMode, type DesktopState } from "./desktop";
import { Appearance, ThemeBackdrop, useManualTheme } from "./themes";

const spring: Transition = { type: "spring", stiffness: 520, damping: 32, mass: 0.9 };
const soft: Transition = { type: "spring", stiffness: 260, damping: 24 };
const press = { whileHover: { scale: 1.02 }, whileTap: { scale: 0.94 }, transition: spring };

function fmtCountdown(ms: number) {
  if (ms <= 0) return "Starting now";
  const s = Math.floor(ms / 1000);
  const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  if (d > 0) return `${d}d ${h}h ${m}m`;
  if (h > 0) return `${h}h ${m}m ${String(sec).padStart(2, "0")}s`;
  return `${m}m ${String(sec).padStart(2, "0")}s`;
}

export function Classbell({ manual = false }: { manual?: boolean } = {}) {
  const desktop = useDesktopState();
  const reduceMotion = useReducedMotion();
  const theme = useManualTheme(manual);
  const [settingsOpen, setSettingsOpen] = useState(false);
  const settingsButton = useRef<HTMLButtonElement>(null);
  function closeSettings() {
    setSettingsOpen(false);
    settingsButton.current?.focus();
  }
  const [now, setNow] = useState<Date | null>(null);
  const [day, setDay] = useState(0);
  const [followNext, setFollowNext] = useState(true);
  const [selected, setSelected] = useState<ClassItem>(() => nextClass(0, null) ?? SCHEDULE[0]![0]!);
  const [mic, setMic] = useState(false);
  const [cam, setCam] = useState(false);
  const [camError, setCamError] = useState<string | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const videoRef = useRef<HTMLVideoElement | null>(null);

  useEffect(() => {
    const n = qatarClock();
    setNow(n);
    const t0 = (n.getUTCDay() + 6) % 7;
    const d0 = t0 > 4 ? 0 : t0;
    setDay(d0);
    setSelected(nextClass(d0, n) ?? SCHEDULE[d0]![0]!);
    const t = setInterval(() => setNow(qatarClock()), 1000);
    return () => clearInterval(t);
  }, []);

  // Keep the selection on a class that actually exists on the new day.
  useEffect(() => {
    setSelected((cur) => (SCHEDULE[day]!.some((s) => s.id === cur.id) ? cur : (nextClass(day, now) ?? cur)));
  }, [day, now]);

  // Camera / mic stream
  useEffect(() => {
    if (!cam && !mic) {
      streamRef.current?.getTracks().forEach((t) => t.stop());
      streamRef.current = null;
      return;
    }
    let cancelled = false;
    navigator.mediaDevices
      ?.getUserMedia({ video: cam, audio: mic })
      .then((s) => {
        if (cancelled) return s.getTracks().forEach((t) => t.stop());
        streamRef.current?.getTracks().forEach((t) => t.stop());
        streamRef.current = s;
        setCamError(null);
        if (videoRef.current) videoRef.current.srcObject = cam ? s : null;
      })
      .catch(() => {
        if (cancelled) return;
        setCamError(cam ? "Camera blocked" : "Mic blocked");
        setCam(false);
        setMic(false);
      });
    return () => { cancelled = true; };
  }, [cam, mic]);

  useEffect(() => () => streamRef.current?.getTracks().forEach((t) => t.stop()), []);

  const startsAt = useMemo(() => (now ? nextStart(now, day, selected.start) : null), [now, day, selected]);
  const remaining = now && startsAt ? startsAt.getTime() - now.getTime() : 0;
  const upcoming = useMemo(() => {
    if (!manual || !now) return null;
    let first: { item: ClassItem; day: number; time: number } | null = null;
    SCHEDULE.forEach((_, index) => classesOn(index).forEach(item => {
      const time = nextStart(now, index, item.start).getTime();
      if (!first || time < first.time) first = { item, day: index, time };
    }));
    return first as { item: ClassItem; day: number; time: number } | null;
  }, [now, manual]);
  useEffect(() => {
    if (followNext && upcoming) {
      setDay(upcoming.day);
      setSelected(upcoming.item);
    }
  }, [followNext, upcoming]);
  const nextId = useMemo(() => {
    if (!now) return null;
    const today = (now.getUTCDay() + 6) % 7;
    const list = classesOn(day);
    if (today !== day) return list[0]?.id ?? null;
    const hm = `${String(now.getUTCHours()).padStart(2, "0")}:${String(now.getUTCMinutes()).padStart(2, "0")}`;
    return list.find((c) => c.start > hm)?.id ?? null;
  }, [now, day]);

  const dayDate = useMemo(() => {
    if (!now) return null;
    const d = new Date(now);
    const today = (now.getUTCDay() + 6) % 7;
    d.setUTCDate(d.getUTCDate() + (day - today) + (today > 4 ? 7 : 0));
    return d;
  }, [now, day]);

  const linkReady = desktop?.linkedSubjects.includes(selected.name) ?? false;
  const later = manual ? [
    ...classesOn(day).filter(item => item.start > selected.start).map(item => ({ item, day })),
    ...classesOn((day + 1) % 5).slice(0, 3).map(item => ({ item, day: (day + 1) % 5 })),
  ].slice(0, 3) : [];
  return (
    <div data-dot-cursor={manual || undefined} data-linked-subjects={desktop?.linkedSubjects.length} className="grid min-h-screen grid-rows-[auto_1fr_auto] p-3 text-foreground sm:p-5">
      {manual && <ThemeBackdrop />}
      <header className="relative mb-4 flex select-none items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-3">
          <motion.div {...press} className="grid size-9 shrink-0 place-items-center rounded-full bg-linear-to-br from-glow to-primary shadow-[var(--shadow-glow)]">
            <Bell className="size-4 text-primary-foreground" />
          </motion.div>
          <span className="font-bold tracking-wide">HOMEROOM</span>
          <span className="hidden truncate text-xs text-muted-foreground sm:inline">OROSA / GRADE 9</span>
          {!manual && <div className="ml-2 hidden gap-1 sm:flex">
            {[Home, ArrowLeft].map((I, i) => (
              <motion.button key={i} {...press} aria-label={i === 0 ? "Home" : "Back"} onClick={closeSettings} className="grid size-8 place-items-center rounded-full text-muted-foreground hover:bg-accent hover:text-foreground"><I className="size-4" /></motion.button>
            ))}
          </div>}
        </div>
        {desktop && <DragHandle />}
        <div className="flex shrink-0 items-center gap-2">
          {!manual && <div className="glass flex gap-1 rounded-2xl p-1">
            <span className="grid size-9 place-items-center text-muted-foreground"><Link2 className="size-4" /></span>
            {desktop?.chatAvailable !== false && <motion.button {...press} aria-label="Meeting chat settings" disabled={!desktop} onClick={() => setSettingsOpen(true)} className="grid size-9 place-items-center rounded-xl text-muted-foreground hover:bg-accent"><MessageSquare className="size-4" /></motion.button>}
            <motion.button {...press} ref={settingsButton} aria-label="Settings" title="Settings" aria-expanded={settingsOpen} disabled={!desktop} onClick={() => setSettingsOpen(!settingsOpen)} className="grid size-9 place-items-center rounded-xl text-muted-foreground hover:bg-accent aria-expanded:bg-accent aria-expanded:text-primary"><SlidersHorizontal className="size-4" /></motion.button>
          </div>}
          {manual && <motion.button {...press} ref={settingsButton} aria-label="Settings" title="Themes" aria-expanded={settingsOpen} onClick={() => setSettingsOpen(!settingsOpen)} className="glass grid size-9 place-items-center rounded-xl text-muted-foreground hover:text-primary aria-expanded:text-primary"><SlidersHorizontal className="size-4" /></motion.button>}
          {desktop && <WindowControls manual={manual} platform={desktop.platform} />}
        </div>
      </header>

      {settingsOpen && manual ? <Appearance theme={theme} close={closeSettings} /> : settingsOpen && desktop ? <Settings state={desktop} close={closeSettings} /> : <main className={`grid gap-4 lg:grid-cols-[minmax(0,1.35fr)_minmax(0,1fr)] ${manual ? "manual-dashboard" : ""}`}>
        {/* Schedule */}
        <motion.section initial={{ opacity: 0, y: 24, scale: 0.98 }} animate={{ opacity: 1, y: 0, scale: 1 }} transition={soft} className="glass squircle flex flex-col p-4 sm:p-5">
          <AnimatePresence mode="wait">
            <motion.div key={day} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -8 }} transition={spring}>
              <h1 className="text-3xl font-bold tracking-tight">{WEEKDAYS[day]}</h1>
              <p className="mt-1 text-[11px] font-medium uppercase tracking-wider text-muted-foreground">
                {dayDate ? dayDate.toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" }) : "\u00a0"}
              </p>
            </motion.div>
          </AnimatePresence>

          <div className="mt-4 grid grid-cols-5 rounded-2xl bg-surface p-1">
            {DAYS.map((d, i) => (
              <motion.button key={d} whileTap={{ scale: 0.92 }} transition={spring} onClick={() => { setFollowNext(false); setDay(i); }} className="relative rounded-xl py-2 text-sm font-medium">
                {day === i && <motion.span layoutId="daypill" transition={spring} className="absolute inset-0 rounded-xl bg-linear-to-r from-glow to-primary shadow-[var(--shadow-glow)]" />}
                <span className={`relative ${day === i ? "text-primary-foreground" : "text-muted-foreground"}`}>{d}</span>
              </motion.button>
            ))}
          </div>

          <ul className="mt-4 flex flex-1 flex-col gap-2">
            {(SCHEDULE[day] ?? []).map((c, i) => {
              const active = selected.id === c.id;
              const Icon = c.icon;
              const enter = {
                initial: { opacity: 0, x: -16 },
                animate: { opacity: 1, x: 0 },
                transition: { ...soft, delay: i * 0.035 },
              };
              const row = "grid grow grid-cols-[3rem_minmax(0,1fr)] items-center gap-2 [&>:last-child]:self-stretch";

              if (c.kind !== "class") {
                return (
                  <motion.li key={c.id} {...enter} className={row}>
                    <span className="text-sm tabular-nums text-muted-foreground">{c.start}</span>
                    <div className="squircle flex items-center gap-3 border border-dashed border-border/70 bg-surface/40 px-3 py-1.5 text-muted-foreground">
                      <span className="grid size-7 shrink-0 place-items-center rounded-lg bg-surface">
                        <Icon className="size-3.5" />
                      </span>
                      <span className="text-[15px] font-medium">{c.name}</span>
                      <span className="ml-auto text-[10px] font-semibold uppercase tracking-wider opacity-70">
                        {c.kind === "vacant" ? "Free" : "Break"}
                      </span>
                    </div>
                  </motion.li>
                );
              }

              return (
                <motion.li key={c.id} {...enter} className={row}>
                  <span className="text-sm tabular-nums text-muted-foreground">{c.start}</span>
                  <motion.button
                    layout
                    whileHover={{ scale: 1.012, y: -1 }}
                    whileTap={{ scale: 0.97 }}
                    transition={spring}
                    onClick={() => { setFollowNext(false); setSelected(c); }}
                    animate={manual ? false : { borderColor: active ? `oklch(0.75 0.12 ${c.hue} / 0.85)` : `oklch(0.5 0.06 ${c.hue} / 0.35)` }}
                    style={manual ? { background: "var(--surface)", borderColor: "var(--border)" } : { background: `oklch(0.3 0.04 ${c.hue} / 0.3)` }}
                    className="squircle isolate relative flex items-center gap-3 border px-3 py-2 text-left"
                  >
                    {active && (
                      <motion.span
                        layoutId={`classpill-${day}`}
                        data-selection-highlight=""
                        initial={false}
                        style={manual ? { backgroundColor: "color-mix(in srgb, var(--primary) 22%, var(--surface))", boxShadow: "inset 0 0 0 1px var(--primary)" } : {}}
                        animate={manual ? false : { backgroundColor: `oklch(0.34 0.06 ${c.hue} / 0.85)`, boxShadow: `0 10px 30px -12px oklch(0.6 0.16 ${c.hue} / 0.8)` }}
                        transition={spring}
                        className="squircle absolute inset-0 -z-10"
                      />
                    )}
                    <motion.span
                      animate={{ scale: active ? 1.08 : 1, background: `oklch(0.45 0.08 ${c.hue} / ${active ? 0.85 : 0.6})` }}
                      transition={spring}
                      className="class-icon grid size-9 shrink-0 place-items-center rounded-xl"
                      style={{ color: `oklch(0.85 0.12 ${c.hue})` }}
                    >
                      <Icon className="size-4" />
                    </motion.span>
                    <span className="min-w-0 flex-1">
                      <span className="class-time block text-[13px] leading-4 tabular-nums text-muted-foreground">{c.start} – {c.end}</span>
                      <motion.span animate={{ opacity: active ? 1 : 0.75 }} transition={spring} className="class-name block truncate text-lg leading-6 font-medium">{c.name}</motion.span>
                    </span>
                    {manual && upcoming?.item.id === c.id && <span role="img" aria-label="Up next" title="Up next" className="mr-1 size-2.5 shrink-0 rounded-full bg-primary" />}
                    {!manual && nextId === c.id && (
                      <motion.span initial={{ scale: 0 }} animate={{ scale: 1 }} transition={spring} className="shrink-0 rounded-full border border-primary/60 bg-primary/15 px-2 py-0.5 text-[10px] font-semibold text-primary">Next</motion.span>
                    )}
                  </motion.button>
                </motion.li>
              );
            })}
          </ul>
        </motion.section>

        {/* Detail */}
        <aside className="flex flex-col gap-4">
        <motion.section initial={{ opacity: 0, y: 24, scale: 0.98 }} animate={{ opacity: 1, y: 0, scale: 1 }} transition={{ ...soft, delay: 0.08 }} className="glass squircle flex flex-col p-4 sm:p-5">
          <p className="flex items-center justify-center gap-2 text-xs text-muted-foreground"><span className="size-1.5 animate-pulse rounded-full bg-primary" /> {manual && upcoming?.item.id === selected.id ? "Up next · in " + relativeStart(remaining) : "Selected class"}</p>

          <div className="mt-3 flex items-center justify-center gap-3 sm:gap-5">
            <Toggle on={mic} onClick={() => setMic((v) => !v)} label={mic ? "Mic on" : "Mic off"} icon={mic ? Mic : MicOff} />
            <Orb selected={selected} cam={cam} videoRef={videoRef} remaining={remaining} />
            <Toggle on={cam} onClick={() => setCam((v) => !v)} label={cam ? "Cam on" : "Cam off"} icon={cam ? Video : VideoOff} />
          </div>
          <AnimatePresence>
            {camError && (
              <motion.p initial={{ opacity: 0, y: -4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} className="mt-2 text-center text-xs text-destructive">{camError} — allow access in your browser</motion.p>
            )}
          </AnimatePresence>

          <AnimatePresence mode="wait">
            <motion.div key={selected.id} initial={{ opacity: 0, y: 10, filter: "blur(6px)" }} animate={{ opacity: 1, y: 0, filter: "blur(0px)" }} exit={{ opacity: 0, y: -10, filter: "blur(6px)" }} transition={spring} className="mt-4 text-center">
              <h2 className="text-3xl font-bold tracking-tight">{selected.name}</h2>
              <p className="mt-1 text-xs text-muted-foreground">
                {manual ? timeRange(selected.start, selected.end) + " · Qatar" : <>{startsAt?.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" })} · 1 hr · {linkReady ? "Link ready" : "No saved link"}</>}
              </p>
            </motion.div>
          </AnimatePresence>

          <div className="squircle mt-5 flex items-center gap-3 border border-border bg-surface px-4 py-3">
            <span className="grid size-8 place-items-center rounded-full bg-accent"><Clock className="size-4" /></span>
            <span className="font-medium">Starts in</span>
            <span className="ml-auto font-semibold tabular-nums">{now ? fmtCountdown(remaining) : "—"}</span>
          </div>

          {manual && !linkReady ? <p className="mt-3 text-center text-sm text-muted-foreground">No meeting link</p> : <JoinButton icon={manual ? selected.icon : Video} busy={!!desktop?.joining} enabled={linkReady} joinClass={() => {
            streamRef.current?.getTracks().forEach(track => track.stop());
            setCam(false);
            setMic(false);
            sendDesktopRequest({ action: "joinClass", value: selected.name, micOn: mic, cameraOn: cam });
          }} />}
          {desktop?.status && <p role="status" className="mt-3 text-sm text-muted-foreground">{desktop.status}</p>}
          {!manual && <LinkTester desktop={!!desktop} />}
        </motion.section>
        {manual && <section aria-label="Coming up" className="coming-up glass squircle p-5">
            <h2 className="mb-2 text-lg font-semibold">Coming up</h2>
            {later.map(({ item, day: classDay }) => {
              const Icon = item.icon;
              return (
                <motion.button key={item.id} data-subject={item.name} initial={false} animate="rest" whileHover="hover" onClick={() => {
                  setFollowNext(false); setDay(classDay); setSelected(item);
                }} className="upcoming-class group relative grid w-full rounded-xl text-left focus-visible:outline-primary">
                  <motion.span className="upcoming-class-face grid grid-cols-[auto_minmax(0,1fr)_auto_auto] items-center gap-3 rounded-xl px-2 py-2"
                    variants={{ rest: { y: 0 }, hover: { y: reduceMotion ? 0 : -2 } }} transition={spring}>
                    <span aria-hidden className="grid size-9 place-items-center rounded-full border" style={{
                      color: `oklch(0.85 0.12 ${item.hue})`,
                      backgroundColor: `oklch(0.45 0.08 ${item.hue} / .45)`,
                      borderColor: `oklch(0.72 0.1 ${item.hue} / .3)`,
                    }}><Icon className="size-[18px]" /></span>
                    <span className="text-xl font-medium leading-tight">{item.name}</span>
                    <span className="whitespace-nowrap text-base tabular-nums text-muted-foreground">{classDay !== day && DAYS[classDay] + " "}{item.start}</span>
                    <ChevronRight aria-hidden className="size-4 text-muted-foreground opacity-60 group-hover:text-primary group-hover:opacity-100 group-focus-visible:text-primary motion-safe:transition-transform motion-safe:group-hover:translate-x-0.5" />
                  </motion.span>
                </motion.button>
              );
            })}
          </section>}
        </aside>
      </main>}

      <footer className="mt-4 flex items-center justify-between text-xs text-muted-foreground">
        {manual ? <span /> : desktop ? (
          <button type="button" aria-label="Auto-join" aria-pressed={desktop.autoJoin} disabled={!desktop.settingsAvailable}
            onClick={() => sendDesktopRequest({ action: "setAutoJoin", enabled: !desktop.autoJoin })}
            className="flex items-center gap-2 rounded-lg px-2 py-1 hover:bg-accent disabled:opacity-50">
            <span className={`size-1.5 rounded-full ${desktop.autoJoin ? "bg-primary" : "bg-muted-foreground"}`} />
            {desktop.autoJoin ? "Auto-join is on" : "Auto-join is paused"}
          </button>
        ) : <span>{typeof navigator !== "undefined" && /Mac/i.test(navigator.platform) ? "Auto-join runs in the macOS app" : "Auto-join runs in the Windows app"}</span>}
        <span className="font-semibold tabular-nums text-foreground">{now ? now.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", timeZone: "UTC" }) : ""} Qatar</span>
      </footer>
    </div>
  );
}

function relativeStart(ms: number) {
  const minutes = Math.max(1, Math.ceil(ms / 60000));
  if (minutes < 60) return minutes + " min";
  const hours = Math.floor(minutes / 60);
  if (hours >= 24) return Math.floor(hours / 24) + "d " + hours % 24 + "h";
  return hours + "h" + (minutes % 60 ? " " + minutes % 60 + " min" : "");
}

function timeRange(start: string, end: string) {
  const format = (time: string) => {
    const hour = Number(time.slice(0, 2));
    return { time: (hour % 12 || 12) + time.slice(2), period: hour < 12 ? "AM" : "PM" };
  };
  const a = format(start), b = format(end);
  return a.time + (a.period === b.period ? "" : " " + a.period) + "–" + b.time + " " + b.period;
}

function Settings({ state, close }: { state: DesktopState; close: () => void }) {
  const [mode, setMode] = useState<ChatMode>(state.chatMode);
  const [subject, setSubject] = useState("");
  const saved = state.subjectMessages?.[subject] ?? state.chatMessage;
  const [message, setMessage] = useState(state.chatMessage);
  const dirty = mode !== state.chatMode || message !== saved;
  const valid = message.trim().length > 0 && !/[\p{Cc}\u2028\u2029]/u.test(message);
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => { heading.current?.focus(); }, []);
  useEffect(() => {
    const escape = (e: KeyboardEvent) => { if (e.key === "Escape") close(); };
    window.addEventListener("keydown", escape);
    return () => window.removeEventListener("keydown", escape);
  }, [close]);
  const modes = [["Off", "Off"], ["DraftOnly", "Draft only"], ["AutoSend", "Auto-send"]] as const;
  return <motion.main initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={soft} className="glass squircle p-6">
    <div className="mb-6 flex items-center justify-between">
      <h1 ref={heading} tabIndex={-1} className="text-3xl font-bold tracking-tight outline-none">Settings</h1>
      <motion.button {...press} aria-label="Close settings" onClick={close} className="rounded-xl p-2 hover:bg-accent"><X className="size-5" /></motion.button>
    </div>
    <div className="grid gap-6 lg:grid-cols-[1.35fr_1fr]">
      {state.chatAvailable !== false && <section className="squircle border border-border bg-surface p-5">
        <h2 className="text-xl font-semibold">Meeting chat</h2>
        <p className="mt-2 text-sm text-muted-foreground">Applies once per scheduled class after Teams confirms you’re in the meeting.</p>
        <div className="mt-5 grid grid-cols-3 gap-1 rounded-2xl bg-background p-1">
          {modes.map(([key, label]) => <motion.button key={key} {...press} aria-pressed={mode === key} onClick={() => setMode(key)}
            className="relative rounded-xl py-2 text-sm font-medium">{mode === key && <motion.span layoutId="chat-mode-pill" transition={spring} className="absolute inset-0 rounded-xl bg-primary" />}
            <span className={`relative ${mode === key ? "text-primary-foreground" : "text-muted-foreground"}`}>{label}</span></motion.button>)}
        </div>
        <p className="mt-3 text-sm text-muted-foreground">{mode === "AutoSend" ? "Homeroom will send the message for you." : mode === "DraftOnly" ? "Homeroom will type the message. You choose when to send it." : "Automatic meeting messages are off."}</p>
        <label className="mt-4 flex items-center gap-3">Message for
          <select className="rounded-lg bg-background p-2" value={subject} onChange={e => {
            setSubject(e.target.value); setMessage(state.subjectMessages?.[e.target.value] ?? state.chatMessage);
          }}>
            <option value="">Default</option>
            {state.subjects?.map(name => <option key={name}>{name}</option>)}
          </select>
        </label>
        <label className="mt-3 block font-medium" htmlFor="chat-message">Your message</label>
        <input id="chat-message" value={message} maxLength={160} onChange={e => setMessage(e.target.value)} className="mt-2 w-full rounded-xl border border-border bg-background px-4 py-3 focus:border-primary" />
        <div className="mt-4 flex items-center justify-between">
          <span className="text-sm text-muted-foreground">{message.length}/160</span>
          <motion.button {...press} disabled={!dirty || !valid || !state.settingsAvailable} onClick={() => sendDesktopRequest({ action: "saveChat", subject, mode, value: message })}
            className="rounded-xl bg-primary px-4 py-2 font-medium text-primary-foreground disabled:opacity-60">{dirty ? "Save message settings" : "Saved"}</motion.button>
        </div>
      </section>}
      <section className="squircle self-start border border-border bg-surface p-5">
        <h2 className="mb-2 text-xl font-semibold">General</h2>
        {([["Auto-join classes", state.autoJoin, "setAutoJoin"], [state.platform === "macos" ? "Start at login" : "Start with Windows", state.startup, "setStartup"]] as const).map(([label, on, action]) =>
          <label key={action} className="flex items-center justify-between gap-3 border-b border-border py-4 last:border-0">{label}
            <input type="checkbox" checked={on} disabled={!state.settingsAvailable} onChange={e => sendDesktopRequest({ action, enabled: e.target.checked })} className="size-5 accent-primary" />
          </label>)}
      </section>
    </div>
    {state.settingsError && <p role="alert" className="mt-4 text-sm">{state.settingsError}</p>}
  </motion.main>;
}

function DragHandle() {
  return (
    <div
      data-drag-handle
      role="button"
      tabIndex={-1}
      aria-label="Drag window"
      title="Drag window"
      className="theme-grip absolute left-1/2 top-1/2 hidden h-9 w-56 -translate-x-1/2 -translate-y-1/2 cursor-grab touch-none select-none items-center justify-center rounded-xl border shadow-[inset_0_1px_0_rgba(255,255,255,0.14),0_6px_18px_rgba(0,0,0,0.28)] active:cursor-grabbing sm:flex"
    >
      <span aria-hidden className="flex items-center gap-1.5">
        {Array.from({ length: 6 }, (_, index) => (
          <span key={index} className="size-1 rounded-full bg-current" />
        ))}
      </span>
    </div>
  );
}

function WindowControls({ manual, platform }: { manual: boolean; platform?: string | undefined }) {
  const controls: { action: "minimizeWindow" | "closeWindow"; label: string; icon: typeof Minus }[] = [
    ...(platform === "macos" && !manual ? [] : [{
      action: "minimizeWindow" as const,
      label: platform === "macos" ? "Hide" : "Minimize",
      icon: Minus,
    }]),
    { action: "closeWindow", label: manual ? "Close" : platform === "macos" ? "Close to menu bar" : "Close to tray", icon: X },
  ];

  return (
    <div className="flex items-center" role="group" aria-label="Window controls">
      {controls.map(({ action, label, icon: Icon }) => (
        <button key={action} type="button" title={label} aria-label={label}
          onClick={() => sendDesktopRequest({ action })}
          className="grid size-8 place-items-center rounded-lg text-muted-foreground hover:bg-accent hover:text-foreground">
          <Icon className="size-4" />
        </button>
      ))}
    </div>
  );
}

function Toggle({ on, onClick, label, icon: Icon }: { on: boolean; onClick: () => void; label: string; icon: typeof Mic }) {
  return (
    <motion.button
      onClick={onClick}
      aria-pressed={on}
      whileHover={{ scale: 1.05 }}
      whileTap={{ scale: 0.88 }}
      animate={{ backgroundColor: on ? "var(--primary)" : "var(--surface)", color: on ? "var(--primary-foreground)" : "var(--muted-foreground)" }}
      transition={spring}
      className="flex shrink-0 items-center gap-1.5 rounded-full border border-border px-3 py-1.5 text-xs font-medium"
    >
      <AnimatePresence mode="popLayout" initial={false}>
        <motion.span key={label} initial={{ scale: 0, rotate: -90 }} animate={{ scale: 1, rotate: 0 }} exit={{ scale: 0, rotate: 90 }} transition={spring}>
          <Icon className="size-3.5" />
        </motion.span>
      </AnimatePresence>
      {label}
    </motion.button>
  );
}

function Orb({ selected, cam, videoRef, remaining }: { selected: ClassItem; cam: boolean; videoRef: React.RefObject<HTMLVideoElement | null>; remaining: number }) {
  const Icon = selected.icon;
  const frac = Math.max(0, Math.min(1, 1 - remaining / (24 * 3600 * 1000)));
  const C = 2 * Math.PI * 70;
  return (
    <motion.div whileTap={{ scale: 0.96 }} transition={spring} className="class-clock relative size-36 shrink-0 sm:size-40">
      <svg viewBox="0 0 160 160" className="absolute inset-0 -rotate-90">
        <circle cx="80" cy="80" r="70" fill="none" stroke="var(--border)" strokeWidth="3" />
        <motion.circle cx="80" cy="80" r="70" fill="none" stroke="var(--primary)" strokeWidth="3" strokeLinecap="round" strokeDasharray={C} animate={{ strokeDashoffset: C * (1 - frac) }} transition={soft} />
      </svg>
      <div className="absolute inset-3 overflow-hidden rounded-full bg-[radial-gradient(circle,color-mix(in_oklab,var(--primary)_30%,transparent),transparent_70%)] shadow-[var(--shadow-glow)]">
        <video ref={videoRef} autoPlay muted playsInline className={`absolute inset-0 size-full scale-x-[-1] object-cover transition-opacity duration-300 ${cam ? "opacity-100" : "opacity-0"}`} />
        <AnimatePresence>
          {!cam && (
            <motion.div key={selected.id} initial={{ scale: 0.6, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} exit={{ scale: 1.2, opacity: 0 }} transition={spring} className="absolute inset-0 flex flex-col items-center justify-center gap-1">
              <Icon className="size-6" />
              <span className="text-2xl font-bold tabular-nums">{selected.start}</span>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </motion.div>
  );
}

function JoinButton({ icon: Icon, busy, enabled, joinClass }: { icon: typeof Video; busy: boolean; enabled: boolean; joinClass: () => void }) {
  const controls = useAnimationControls();
  const join = async () => {
    // anticipation: squash back, then launch
    await controls.start({ scale: 0.9, y: 2, transition: { duration: 0.12, ease: "easeOut" } });
    joinClass();
    await controls.start({ scale: [1.05, 1], y: 0, transition: spring });
  };
  return (
    <motion.button animate={controls} whileHover={enabled && !busy ? { scale: 1.02 } : {}} onClick={join} disabled={!enabled || busy} className="squircle mt-3 flex w-full items-center justify-center gap-2 bg-linear-to-r from-glow to-primary py-3.5 font-semibold text-primary-foreground shadow-[var(--shadow-glow)] disabled:opacity-50">
      <Icon className="size-5" /> {busy ? "Joining…" : enabled ? "Join in Teams" : "No saved link"}
    </motion.button>
  );
}

function LinkTester({ desktop }: { desktop: boolean }) {
  const [url, setUrl] = useState("");
  const [state, setState] = useState<"idle" | "testing" | "ok" | "bad">("idle");
  const shake = useAnimationControls();
  const run = async () => {
    setState("testing");
    if (isTeamsLink(url)) {
      setState("ok");
      if (desktop) sendDesktopRequest({ action: "practice", value: url.trim() });
      else window.open(url.trim(), "_blank", "noopener");
    } else {
      setState("bad");
      shake.start({ x: [0, -8, 8, -5, 5, 0], transition: { duration: 0.4 } });
    }
  };
  return (
    <div className="mt-5 border-t border-border pt-4">
      <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">Test a link</p>
      <motion.input animate={shake} value={url} onChange={(e) => { setUrl(e.target.value); setState("idle"); }} placeholder="Paste a practice Teams link" aria-label="Practice Teams link"
        className={`squircle mt-2 w-full border bg-surface px-4 py-2.5 text-sm outline-hidden transition-colors placeholder:text-muted-foreground focus:border-primary ${state === "bad" ? "border-destructive" : "border-border"}`} />
      <div className="mt-2 flex items-center gap-3">
        <motion.button {...press} onClick={run} disabled={!url || state === "testing"} className="flex items-center gap-2 rounded-full border border-border bg-surface px-4 py-2 text-sm font-medium disabled:opacity-50">
          {state === "testing" && <Loader2 className="size-3.5 animate-spin" />} Run test
        </motion.button>
        <AnimatePresence mode="wait">
          {state === "ok" && <motion.span key="ok" initial={{ scale: 0 }} animate={{ scale: 1 }} exit={{ scale: 0 }} transition={spring} className="flex items-center gap-1 text-xs text-success"><Check className="size-3.5" /> Valid link — opening Teams</motion.span>}
          {state === "bad" && <motion.span key="bad" initial={{ scale: 0 }} animate={{ scale: 1 }} exit={{ scale: 0 }} transition={spring} className="flex items-center gap-1 text-xs text-destructive"><X className="size-3.5" /> Not a Teams meeting link</motion.span>}
        </AnimatePresence>
      </div>
    </div>
  );
}
