// Mock bridge first, then the automatic dashboard. #page=… opens a page directly.
import { createRoot } from "react-dom/client";
import { App } from "../src/automatic/App";
import type { Page } from "../src/automatic/status";
import { installMock } from "./mock-webview";

installMock();
const page = (new URLSearchParams(location.hash.slice(1)).get("page") ?? "home") as Page;
createRoot(document.getElementById("root")!).render(<App initialPage={page} />);

// #click=<css selector> clicks something after the first paint, e.g. to open a floating panel.
const click = new URLSearchParams(location.hash.slice(1)).get("click");
if (click) window.setTimeout(() => document.querySelector<HTMLElement>(click)?.click(), 600);
