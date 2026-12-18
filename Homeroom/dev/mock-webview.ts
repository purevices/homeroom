// Dev-only stand-in for the Windows app's WebView2 bridge, so the automatic dashboard
// can be previewed in a browser. Options go in the hash, e.g.
//   dev/mock.html#page=messages&theme=storm&at=2-10:30&fx=1
// page: home | teams | messages | settings; theme: an id from src/automatic/themes.ts;
// at: <weekday 0=Mon>-<HH:MM> on the Qatar clock.
import { playCombo } from "./combos";
import type { Combo } from "../src/automatic/audio/recipes";
import type { DesktopState } from "../src/components/classbell/desktop";
import { isMeetingLink } from "../src/automatic/links";

const subjects = [
  "AP",
  "English",
  "Filipino",
  "Homeroom",
  "ICT",
  "MAPEH",
  "Math",
  "Science",
  "TLE",
  "Values Education",
];
const linked = subjects.filter((s) => s !== "ICT");

// Real output from src/MessageGenerator.cs.
const pool = [
  "gm po joined na po, present",
  "hi - present po, nakapasok na",
  "nandito na po ako",
  "Present, ready na po",
  "good afternoon po! attendance po: present",
  "Present po, ready na sa science tysm po",
  "good aft po, present po ako",
  "gm po, present, ready na po",
  "here.",
  "present po sa HR.",
  "hi po andito na po.",
  "Present po ako",
  "hapon po - nakajoin na po, Present.",
  "Here po for ict",
  "Morning - ako po ay present.",
  "Present for MAPEH po, salamat po",
];
let cursor = 0;
const take = () => Array.from({ length: 5 }, () => pool[cursor++ % pool.length]!);

const state: DesktopState = {
  platform: "windows",
  startup: true,
  chatAvailable: true,
  chatMode: "AutoSend",
  chatMessage: "present po",
  subjectMessages: {},
  subjects,
  messageStyle: "Generated",
  chatSamples: take(),
  linkHints: Object.fromEntries(
    linked.map((s, i) => [s, `teams.microsoft.com/…${(0x3fa9c1 + i * 7919).toString(16)}`]),
  ),
  settingsError: null,
  settingsErrorScope: null,
  linkResult: null,
  catchUpMinutes: 15,
  autoJoin: true,
  settingsAvailable: true,
  status: null,
  linkedSubjects: linked,
};

type Handler = (event: MessageEvent<DesktopState>) => void;
const handlers = new Set<Handler>();
const options = new URLSearchParams(location.hash.slice(1));

function emit() {
  const snapshot = structuredClone(state);
  queueMicrotask(() =>
    handlers.forEach((h) => h({ data: snapshot } as MessageEvent<DesktopState>)),
  );
}

// Shift the clock so qatarClock() lands on the requested weekday and time.
function fakeTime(at: string) {
  const [day, time] = at.split("-");
  const [h, m] = (time ?? "10:30").split(":").map(Number);
  const real = Date.now();
  const qatar = new Date(real + 3 * 3600_000);
  const target = new Date(qatar);
  target.setUTCDate(qatar.getUTCDate() + (Number(day) - ((qatar.getUTCDay() + 6) % 7)));
  target.setUTCHours(h ?? 10, m ?? 30, 0, 0);
  const offset = target.getTime() - qatar.getTime();
  const RealDate = Date;
  class ShiftedDate extends RealDate {
    constructor(...args: ConstructorParameters<typeof Date> | []) {
      if (args.length === 0) super(RealDate.now() + offset);
      else super(...(args as ConstructorParameters<typeof Date>));
    }
    static now() {
      return RealDate.now() + offset;
    }
  }
  (globalThis as { Date: DateConstructor }).Date = ShiftedDate as DateConstructor;
}

export function installMock() {
  const combo = new URLSearchParams(location.hash.slice(1)).get("combo");
  if (combo) {
    localStorage.setItem("homeroom.powers.controls-seen", "1");
    void playCombo(combo as Combo);
  }
  const at = options.get("at");
  if (at) fakeTime(at);
  const theme = options.get("theme");
  if (theme)
    try {
      localStorage.setItem("homeroom.automatic.theme", theme);
    } catch {
      /* preview only */
    }

  (window as unknown as { chrome: unknown }).chrome = {
    webview: {
      postMessage(request: {
        action: string;
        enabled?: boolean;
        subject?: string;
        mode?: DesktopState["chatMode"];
        value?: string;
        id?: string;
      }) {
        switch (request.action) {
          case "setAutoJoin":
            state.autoJoin = !!request.enabled;
            break;
          case "setStartup":
            state.startup = !!request.enabled;
            break;
          case "saveChat":
            state.chatMode = request.mode ?? state.chatMode;
            if (request.subject && !request.value?.trim()) {
              const { [request.subject]: _cleared, ...rest } = state.subjectMessages ?? {};
              state.subjectMessages = rest;
            } else if (request.subject)
              state.subjectMessages = {
                ...state.subjectMessages,
                [request.subject]: request.value ?? "",
              };
            else state.chatMessage = request.value ?? state.chatMessage;
            break;
          case "setMessageStyle":
            state.messageStyle = request.value as DesktopState["messageStyle"];
            break;
          case "shuffleSamples":
            state.chatSamples = take();
            break;
          case "clearError":
            state.settingsError = null;
            state.settingsErrorScope = null;
            break;
          case "saveLink":
            if (!isMeetingLink(request.value ?? "")) {
              state.settingsError = "That isn't a Teams meeting link.";
              state.settingsErrorScope = "links";
              if (request.id) state.linkResult = { id: request.id, ok: false };
              break;
            }
            state.settingsError = null;
            state.settingsErrorScope = null;
            if (request.id) state.linkResult = { id: request.id, ok: true };
            if (request.subject && !state.linkedSubjects.includes(request.subject))
              state.linkedSubjects = [...state.linkedSubjects, request.subject];
            if (request.subject)
              state.linkHints = {
                ...state.linkHints,
                [request.subject]: "teams.microsoft.com/…" + (request.value ?? "").slice(-6),
              };
            break;
          case "joinClass":
            state.status = `${request.value} · Join requested`;
            break;
        }
        emit();
      },
      addEventListener(_: "message", h: Handler) {
        handlers.add(h);
      },
      removeEventListener(_: "message", h: Handler) {
        handlers.delete(h);
      },
    },
  };
}
