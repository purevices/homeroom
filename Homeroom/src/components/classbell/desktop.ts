import { useEffect, useState } from "react";

export type ChatMode = "Off" | "DraftOnly" | "AutoSend";
export type MessageStyle = "Generated" | "Custom";
export type DesktopState = {
  joining?: boolean;
  platform?: "windows" | "macos";
  /** The host draws a normal Windows title bar, so the page hides its own window buttons. */
  nativeFrame?: boolean;
  startup: boolean;
  chatAvailable?: boolean;
  chatMode: ChatMode;
  chatMessage: string;
  subjectMessages?: Record<string, string>;
  subjects?: string[];
  messageStyle?: MessageStyle;
  chatSamples?: string[];
  linkHints?: Record<string, string>;
  settingsError: string | null;
  autoJoin: boolean;
  settingsAvailable: boolean;
  status: string | null;
  linkedSubjects: string[];
};

type Request =
  | { action: "state" | "ready" | "minimizeWindow" | "closeWindow" | "shuffleSamples" }
  | { action: "setMessageStyle"; value: MessageStyle }
  | { action: "saveLink"; subject: string; value: string }
  | { action: "setAutoJoin" | "setStartup"; enabled: boolean }
  | { action: "saveChat"; subject: string; mode: ChatMode; value: string }
  | { action: "joinClass"; value: string; micOn: boolean; cameraOn: boolean }
  | { action: "practice"; value: string };

type WebView = {
  postMessage(request: Request): void;
  addEventListener(type: "message", handler: (event: MessageEvent<DesktopState>) => void): void;
  removeEventListener(type: "message", handler: (event: MessageEvent<DesktopState>) => void): void;
};

function webView() {
  return (window as Window & { chrome?: { webview?: WebView } }).chrome?.webview;
}

export function sendDesktopRequest(request: Request) {
  webView()?.postMessage(request);
}

export function useDesktopState() {
  const [state, setState] = useState<DesktopState | null>(null);
  useEffect(() => {
    const view = webView();
    if (!view) return;

    const update = (event: MessageEvent<DesktopState>) => setState(event.data);
    view.addEventListener("message", update);
    const refresh = () => view.postMessage({ action: "state" });
    refresh();
    const interval = window.setInterval(refresh, 1000);
    return () => {
      window.clearInterval(interval);
      view.removeEventListener("message", update);
    };
  }, []);
  return state;
}
