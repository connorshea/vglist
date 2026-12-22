<template>
  <div class="mcp-url-field">
    <span :id="labelId" class="mcp-url-label">MCP server URL</span>
    <div class="mcp-url-row">
      <code id="mcp-server-url" class="mcp-url" :aria-labelledby="labelId"><span>{{ url }}</span></code>
      <button type="button" class="set-btn" aria-label="Copy MCP server URL" @click="copyUrl">
        <Check v-if="copyState === 'copied'" :size="15" :stroke-width="2" aria-hidden="true" />
        <Copy v-else :size="15" :stroke-width="2" aria-hidden="true" />
        <span class="mcp-copy-label" aria-hidden="true">{{ copyState === "copied" ? "Copied" : "Copy" }}</span>
      </button>
      <span class="is-sr-only" role="status">{{ copyAnnouncement }}</span>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, ref } from "vue";
import { Check, Copy } from "@lucide/vue";

// The MCP server URL with a copy button, for Settings › MCP. Rendered once
// per visible tab panel, so the fixed id stays unique on the page.
const props = defineProps<{ url: string }>();

const labelId = "mcp-server-url-label";

const copyState = ref<"idle" | "copied" | "failed">("idle");
let copyResetTimer: ReturnType<typeof setTimeout> | undefined;

const copyAnnouncement = computed(() =>
  copyState.value === "copied"
    ? "MCP server URL copied to clipboard"
    : copyState.value === "failed"
      ? "Couldn't copy the URL. Select it and copy manually."
      : ""
);

async function copyUrl() {
  clearTimeout(copyResetTimer);
  try {
    await navigator.clipboard.writeText(props.url);
    copyState.value = "copied";
  } catch {
    copyState.value = "failed";
  }
  copyResetTimer = setTimeout(() => {
    copyState.value = "idle";
  }, 2000);
}

onBeforeUnmount(() => clearTimeout(copyResetTimer));
</script>

<style scoped>
.mcp-url-field {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.mcp-url-label {
  font-size: 12px;
  font-weight: 500;
  color: var(--color-text-secondary);
}

.mcp-url-row {
  display: flex;
  gap: 8px;
}

/* Text, not an input: phones force inputs to 16px (no zoom on focus), which
   cut the URL off. This wraps instead, and one tap selects all of it. */
.mcp-url {
  flex: 1;
  min-width: 0;
  display: flex;
  align-items: center;
  min-height: 38px;
  padding: 8px 10px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  color: var(--color-text-primary);
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 13px;
  line-height: 1.4;
  overflow-wrap: anywhere;
  user-select: all;
}

/* Monospace fonts carry extra space below the baseline, which made the URL
   sit high in its box; trim each line to cap height so it centers. */
.mcp-url > span {
  display: block;
  text-box: trim-both cap alphabetic;
}

.mcp-url-row .set-btn {
  min-height: 38px;
}

/* Phones: an icon-only copy button leaves more room for the URL. */
@media (max-width: 768px) {
  .mcp-url-row .set-btn {
    width: 40px;
    min-height: 40px;
    padding: 0;
    flex-shrink: 0;
  }

  .mcp-copy-label {
    display: none;
  }
}
</style>
