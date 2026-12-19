// Vue's DOM types don't list aria-description yet (ARIA 1.3), so templates
// that bind it fail type checking once unknown attributes are reported.
export {};

declare module "vue" {
  interface AriaAttributes {
    "aria-description"?: string;
  }
}
