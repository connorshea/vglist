import { describe, it, expect } from "vite-plus/test";
import { formatDateOnly, parseDateOnly, releaseYear } from "./dates";

// vitest.config.ts runs the suite in America/Los_Angeles, where midnight UTC
// on Jan 1 is still Dec 31 locally. That's where these bugs show up.
describe("the test timezone", () => {
  it("is west of UTC", () => {
    expect(new Date("2027-01-01T00:00:00Z").getTimezoneOffset()).toBeGreaterThan(0);
    expect(new Date("2027-01-01").getFullYear()).toBe(2026);
  });
});

describe("parseDateOnly", () => {
  it("reads a date-only string as midnight UTC", () => {
    expect(parseDateOnly("2027-01-01")?.toISOString()).toBe("2027-01-01T00:00:00.000Z");
  });

  it("uses the date part of a longer ISO string", () => {
    expect(parseDateOnly("2027-01-01T23:00:00-08:00")?.toISOString()).toBe("2027-01-01T00:00:00.000Z");
  });

  it("returns null for anything else", () => {
    expect(parseDateOnly(null)).toBeNull();
    expect(parseDateOnly(undefined)).toBeNull();
    expect(parseDateOnly("")).toBeNull();
    expect(parseDateOnly("soon")).toBeNull();
  });

  it("rejects impossible calendar dates instead of rolling them over", () => {
    expect(parseDateOnly("2027-13-01")).toBeNull();
    expect(parseDateOnly("2027-02-29")).toBeNull();
    expect(parseDateOnly("2028-02-29")?.toISOString()).toBe("2028-02-29T00:00:00.000Z");
  });
});

describe("releaseYear", () => {
  it("keeps the year of a New Year's Day release", () => {
    expect(releaseYear("2027-01-01")).toBe("2027");
  });

  it("returns null without a date", () => {
    expect(releaseYear(null)).toBeNull();
    expect(releaseYear("TBA")).toBeNull();
  });
});

describe("formatDateOnly", () => {
  it("keeps the calendar date west of UTC", () => {
    expect(formatDateOnly("2027-01-01", { year: "numeric", month: "long", day: "numeric" })).toBe("January 1, 2027");
    expect(formatDateOnly("2026-12-31", { month: "short", day: "numeric" })).toBe("Dec 31");
  });

  it("returns an empty string without a date", () => {
    expect(formatDateOnly(null, { year: "numeric" })).toBe("");
  });
});
