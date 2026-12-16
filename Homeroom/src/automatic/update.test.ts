import { describe, expect, it } from "vitest";
import { newer, releaseInstaller, VERSION } from "./update";

const tag = "v2.3.0";
const file = (name: string) => ({
  name,
  browser_download_url: `https://github.com/purevices/homeroom/releases/download/${tag}/${name}`,
});
const windows = file("Homeroom-Orosa-Setup.msi");
const mac = file("Homeroom-Orosa-Mac.dmg");
const release = {
  tag_name: tag,
  assets: [file("other.dmg"), file("other.msi"), mac, windows, file("SHA256SUMS.txt")],
};

describe("release checks", () => {
  it("compares numbers and skips the current release", () => {
    expect(newer("v2.10.0", "2.9.9")).toBe(true);
    expect(newer(VERSION, VERSION)).toBe(false);
    expect(newer("v2.2.0", VERSION)).toBe(false);
  });

  it("picks the correct file regardless of asset order", () => {
    expect(releaseInstaller(release, true)).toBe(mac.browser_download_url);
    expect(releaseInstaller(release, false)).toBe(windows.browser_download_url);
  });

  it("declines missing, mismatched or unrelated installers", () => {
    expect(releaseInstaller({ tag_name: tag, assets: [windows] }, true)).toBeUndefined();
    expect(releaseInstaller({ ...release, tag_name: "v2.4.0" }, false)).toBeUndefined();
    expect(releaseInstaller({ ...release, tag_name: "preview" }, true)).toBeUndefined();
  });
});
