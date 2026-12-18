import { act, renderHook } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { useDesktopState } from "../components/classbell/desktop";

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

it("accepts changed pushes, polls only while visible and refreshes immediately on return", () => {
  vi.useFakeTimers();
  const webview = Object.assign(new EventTarget(), { postMessage: vi.fn() });
  vi.stubGlobal("chrome", { webview });
  const visibility = vi.spyOn(document, "visibilityState", "get").mockReturnValue("visible");
  const { result, unmount } = renderHook(useDesktopState);
  const push = (joining: boolean) => {
    act(() => {
      webview.dispatchEvent(new MessageEvent("message", { data: { joining } }));
    });
  };
  expect(webview.postMessage).toHaveBeenCalledExactlyOnceWith({ action: "state" });
  push(true);
  const first = result.current;
  push(true);
  expect(result.current).toBe(first);
  push(false);
  expect(result.current?.joining).toBe(false);
  vi.advanceTimersByTime(5000);
  expect(webview.postMessage).toHaveBeenCalledTimes(2);
  visibility.mockReturnValue("hidden");
  document.dispatchEvent(new Event("visibilitychange"));
  vi.advanceTimersByTime(10000);
  expect(webview.postMessage).toHaveBeenCalledTimes(2);
  visibility.mockReturnValue("visible");
  document.dispatchEvent(new Event("visibilitychange"));
  expect(webview.postMessage).toHaveBeenCalledTimes(3);
  unmount();
  document.dispatchEvent(new Event("visibilitychange"));
  vi.advanceTimersByTime(5000);
  expect(webview.postMessage).toHaveBeenCalledTimes(3);
});
