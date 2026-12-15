// Mirrors TeamsMeeting.Valid in src/TeamsMeeting.cs so the form rejects what the app would.
export function isMeetingLink(value: string) {
  try {
    const url = new URL(value.trim());
    return (
      url.protocol === "https:" &&
      !url.port &&
      !url.username &&
      ["teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com"].includes(url.hostname) &&
      (url.pathname.startsWith("/l/meetup-join/") || url.pathname.startsWith("/meet/"))
    );
  } catch {
    return false;
  }
}
