import { defineConfig, loadEnv, lazyPlugins } from "vite-plus";
import vue from "@vitejs/plugin-vue";
import { sentryVitePlugin } from "@sentry/vite-plugin";
import { appendFileSync } from "fs";
import { resolve } from "path";

export default defineConfig(({ mode }) => {
  // Per-worktree overrides come from frontend/.env.local (written by
  // bin/setup-worktree). Defaults match the canonical main-checkout values so
  // the main checkout works with no .env.local present.
  //
  // loadEnv reads frontend/.env, .env.local, .env.<mode>, .env.<mode>.local
  // and returns ALL keys (the third arg "" disables the VITE_ prefix filter).
  // process.env wins so bin/dev's exported values from the root .env.local
  // override anything in frontend/.env*.
  const env = { ...loadEnv(mode, process.cwd(), ""), ...process.env };
  const apiTarget = env.VITE_API_URL ?? "http://localhost:3000";
  const vitePort = Number(env.VITE_PORT ?? 5173);

  // Docker workflow builds on main get SENTRY_AUTH_TOKEN (a BuildKit secret,
  // see frontend/Dockerfile) and the commit SHA as the release. Only then are
  // source maps generated, uploaded to Sentry, and deleted again, so they
  // never ship. "hidden" leaves out the sourceMappingURL comment, so browsers
  // don't go looking for them.
  const sentryRelease = env.VITE_SENTRY_RELEASE;
  const sentryAuthToken = env.SENTRY_AUTH_TOKEN;
  const uploadSourceMaps = !!(sentryAuthToken && sentryRelease);

  return {
    fmt: {
      tabWidth: 2,
      semi: true,
      trailingComma: "none",
      printWidth: 120,
      experimentalSortPackageJson: false,
      ignorePatterns: ["public/"]
    },
    lint: {
      plugins: ["eslint", "typescript", "import", "vue", "vitest", "unicorn"],
      categories: {
        correctness: "error"
      },
      options: {
        typeAware: true
      },
      env: {
        builtin: true,
        es2024: true
      },
      ignorePatterns: [],
      rules: {
        "eslint/eqeqeq": ["error", "smart"],
        "eslint/prefer-const": "error",
        "eslint/prefer-template": "error",
        "eslint/no-unneeded-ternary": "error",
        "eslint/no-self-compare": "error",
        "eslint/no-var": "error",
        "eslint/no-console": "error",
        "eslint/curly": ["error", "all"],
        "unicorn/no-abusive-eslint-disable": "error",
        "typescript/no-unnecessary-type-assertion": "error",
        "typescript/no-unnecessary-type-constraint": "error",
        "typescript/consistent-type-exports": "error",
        "typescript/no-confusing-non-null-assertion": "error",
        "typescript/no-explicit-any": "error",
        "typescript/no-unnecessary-boolean-literal-compare": "error",
        "typescript/no-unnecessary-template-expression": "error",
        "typescript/no-unnecessary-type-arguments": "error",
        "typescript/no-require-imports": "error",
        "typescript/switch-exhaustiveness-check": "error",
        "typescript/consistent-type-imports": "error",
        "import/no-amd": "error",
        "import/no-self-import": "error",
        "import/no-empty-named-blocks": "error",
        "import/no-duplicates": "error",
        "unicorn/no-accessor-recursion": "error",
        "unicorn/no-lonely-if": "error",
        "unicorn/no-negation-in-equality-check": "error",
        "unicorn/prefer-add-event-listener": "error",
        "unicorn/prefer-array-flat-map": "error",
        "unicorn/prefer-array-find": "error",
        "vitest/prefer-to-be-truthy": "error",
        "vitest/prefer-to-be-falsy": "error",
        "vitest/prefer-to-be-object": "error",
        "vitest/no-import-node-test": "error",
        "vue/no-required-prop-with-default": "error",
        "vite-plus/prefer-vite-plus-imports": "error"
      },
      overrides: [
        {
          files: ["src/**/*.{ts,vue}"],
          rules: {
            "no-restricted-imports": [
              "error",
              {
                paths: [
                  {
                    name: "graphql-tag",
                    message:
                      "Import graphql-tag only in src/graphql/ files. Components and pages should import queries/mutations from src/graphql/ modules."
                  }
                ]
              }
            ]
          }
        },
        {
          files: ["src/graphql/**/*.ts"],
          rules: {
            "no-restricted-imports": "off"
          }
        }
      ],
      jsPlugins: [
        {
          name: "vite-plus",
          specifier: "vite-plus/oxlint-plugin"
        }
      ]
    },
    // Serve files from the root public/ directory (favicons, manifest, etc.)
    // so they're available at / in both dev and production builds.
    publicDir: resolve(import.meta.dirname, "../public"),
    plugins: lazyPlugins(() => [
      vue(),
      // Must stay last.
      uploadSourceMaps &&
        sentryVitePlugin({
          org: "vglist",
          project: "vglist-frontend",
          authToken: sentryAuthToken,
          telemetry: false,
          // By default a failed upload only logs, the build still passes, and the
          // maps are deleted anyway, so a bad token would quietly leave Sentry
          // with minified stack traces. The Docker build points
          // SENTRY_UPLOAD_ERRORS_FILE at a file the Docker workflow checks and
          // turns into a warning. It doesn't fail the build, so a Sentry outage
          // can't block the image push.
          errorHandler: (err) => {
            process.stderr.write(`[sentry-vite-plugin] ${err.stack ?? err.message}\n`);
            const errorsFile = env.SENTRY_UPLOAD_ERRORS_FILE;
            if (errorsFile) {
              appendFileSync(errorsFile, `${err.message.split("\n")[0]}\n`);
            }
          },
          release: {
            name: sentryRelease,
            // main.ts sets the release from VITE_SENTRY_RELEASE already.
            inject: false,
            // The Deploy workflow attaches commits and finalizes the release
            // once the commit is actually live.
            finalize: false,
            setCommits: false
          },
          sourcemaps: {
            filesToDeleteAfterUpload: ["./dist/**/*.map"]
          }
        })
    ]),
    build: {
      sourcemap: uploadSourceMaps ? "hidden" : false
    },
    resolve: {
      alias: {
        "@": resolve(import.meta.dirname, "src")
      }
    },
    server: {
      port: vitePort,
      // Fail loudly instead of silently picking another port — silent fallback
      // would break the CORS origin match against FRONTEND_URL.
      strictPort: true,
      proxy: {
        "/graphql": {
          target: apiTarget,
          changeOrigin: true
        },
        "/api": {
          target: apiTarget,
          changeOrigin: true
        },
        "/rails/active_storage": {
          target: apiTarget,
          changeOrigin: true
        }
      }
    }
  };
});
