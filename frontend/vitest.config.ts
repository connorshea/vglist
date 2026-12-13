import { defineConfig } from "vitest/config";
import vue from "@vitejs/plugin-vue";
import { resolve } from "path";

// Run every test west of UTC, where date-only strings like "2027-01-01" parsed
// with `new Date()` land on the previous day in local time. The workers inherit
// this, so date bugs fail here the same way on every machine, CI included.
process.env.TZ = "America/Los_Angeles";

export default defineConfig({
  plugins: [vue()],
  resolve: {
    alias: {
      "@": resolve(import.meta.dirname, "src")
    }
  },
  test: {
    environment: "jsdom",
    globals: true,
    setupFiles: ["src/vitest.setup.ts"]
  }
});
