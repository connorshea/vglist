// Release dates, and the start and completion dates in a library, are
// calendar dates with no time of day ("2027-01-01"). `new Date("2027-01-01")`
// reads one as midnight UTC, and the local-time getters then put it on the
// day before anywhere west of UTC: Jan 1, 2027 becomes Dec 31, 2026. So these
// helpers read the year straight from the string and format dates in UTC,
// which shows the same calendar date in every timezone.

const DATE_ONLY = /^(\d{4})-(\d{2})-(\d{2})/;

/**
 * A date-only string ("2027-01-01", or the date part of a longer ISO 8601
 * string) as midnight UTC, or null if it isn't one.
 */
export function parseDateOnly(date: string | null | undefined): Date | null {
  const match = date ? DATE_ONLY.exec(date) : null;
  if (!match) {
    return null;
  }
  const [year, month, day] = match.slice(1).map(Number);
  const parsed = new Date(Date.UTC(year, month - 1, day));
  // Date.UTC rolls impossible dates over ("2027-02-29" becomes Mar 1), so
  // only accept one that comes back as the same calendar date.
  const valid = parsed.getUTCFullYear() === year && parsed.getUTCMonth() === month - 1 && parsed.getUTCDate() === day;
  return valid ? parsed : null;
}

/** The four-digit year of a date-only string, or null if there isn't one. */
export function releaseYear(date: string | null | undefined): string | null {
  return DATE_ONLY.exec(date ?? "")?.[1] ?? null;
}

/**
 * Formats a date-only string with `toLocaleDateString`, in UTC so the day
 * doesn't shift. Returns "" for anything that isn't a date.
 */
export function formatDateOnly(
  date: string | null | undefined,
  options: Omit<Intl.DateTimeFormatOptions, "timeZone">
): string {
  const parsed = parseDateOnly(date);
  return parsed ? parsed.toLocaleDateString("en-US", { ...options, timeZone: "UTC" }) : "";
}
