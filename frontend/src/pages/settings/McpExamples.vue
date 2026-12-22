<template>
  <section class="set-card" aria-labelledby="mcp-examples-heading">
    <h2 id="mcp-examples-heading" class="set-card-title">What you can do with an assistant</h2>
    <p class="set-card-desc">Connect your assistant below, then try asking one of these.</p>

    <ul class="mcp-examples">
      <li
        v-for="example in EXAMPLES"
        :key="example.key"
        class="mcp-example"
        :class="{ 'is-collapsed': !expanded.has(example.key) }"
      >
        <div class="mcp-example-head">
          <span class="mcp-example-icon" aria-hidden="true">
            <component :is="example.icon" :size="20" :stroke-width="1.8" />
          </span>
          <h3 class="mcp-example-title">
            <!-- Phones collapse every example but the first, so there the title is a toggle. -->
            <span class="mcp-example-title-text">{{ example.title }}</span>
            <button
              type="button"
              class="mcp-example-toggle"
              :aria-expanded="expanded.has(example.key)"
              :aria-controls="`mcp-example-${example.key}`"
              @click="toggle(example.key)"
            >
              <span>{{ example.title }}</span>
              <ChevronDown class="mcp-example-chevron" :size="18" :stroke-width="2" aria-hidden="true" />
            </button>
          </h3>
        </div>

        <div :id="`mcp-example-${example.key}`" class="mcp-example-body">
          <p class="mcp-example-desc">{{ example.description }}</p>
          <div v-for="(prompt, index) in example.prompts" :key="prompt" class="mcp-example-prompt">
            <q>{{ prompt }}</q>
            <button
              type="button"
              class="mcp-example-copy"
              :aria-label="copyLabel(example.title, index, example.prompts.length)"
              @click="copyPrompt(prompt)"
            >
              <Check v-if="copiedPrompt === prompt" :size="15" :stroke-width="2" aria-hidden="true" />
              <Copy v-else :size="15" :stroke-width="2" aria-hidden="true" />
            </button>
          </div>
        </div>
      </li>
    </ul>

    <span class="is-sr-only" role="status">{{ copyAnnouncement }}</span>
  </section>
</template>

<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
import { Camera, Check, ChevronDown, Copy, FileSpreadsheet, ListChecks, Mic } from "@lucide/vue";

// Example uses for Settings › MCP (issue #5168). Keep the prompts within what
// the MCP tools can do: search games and read or change your own library.
const EXAMPLES = [
  {
    key: "shelf",
    icon: Camera,
    title: "Add your shelf from a photo",
    description: "Take a picture of your physical games and add them all at once.",
    prompts: [
      "Here's a photo of my game shelf. Add each game to my vglist library on the platform shown on its case, and tell me any you couldn't read."
    ]
  },
  {
    key: "migrate",
    icon: FileSpreadsheet,
    title: "Bring your library from another tracker",
    description: "Export your list from another site as a CSV or screenshot and attach it.",
    prompts: [
      "I've attached my library export from another tracker. Add these games to my vglist library with the same completion status and hours played."
    ]
  },
  {
    key: "voice",
    icon: Mic,
    title: "Log what you played by voice",
    description: "Use voice mode to update a game the moment you start or finish it.",
    prompts: [
      "I just finished Hollow Knight, about 40 hours. Mark it as completed.",
      "I just started playing Control Resonant. Mark it as ‘In progress’ with today as the start date."
    ]
  },
  {
    key: "tidy",
    icon: ListChecks,
    title: "Tidy up your library",
    description: "Fill in missing platforms, dates and statuses without clicking through every game.",
    prompts: [
      "Which games in my library don't have a platform set? Ask me about each one.",
      "Suggest multiplayer games in my library that I should mark as N/A for their completion status."
    ]
  }
] as const;

type ExampleKey = (typeof EXAMPLES)[number]["key"];

// Only matters on phones, where the CSS hides collapsed examples' bodies.
// Desktop always shows every example.
const expanded = ref(new Set<ExampleKey>([EXAMPLES[0].key]));

function toggle(key: ExampleKey) {
  const next = new Set(expanded.value);
  if (next.has(key)) {
    next.delete(key);
  } else {
    next.add(key);
  }
  expanded.value = next;
}

function copyLabel(title: string, index: number, count: number): string {
  const which = count > 1 ? ` ${index + 1} of ${count}` : "";
  return `Copy example prompt${which}: ${title}`;
}

// ── Copying ─────────────────────────────────────────────────────────

const copiedPrompt = ref<string | null>(null);
const copyAnnouncement = ref("");
let copyResetTimer: ReturnType<typeof setTimeout> | undefined;

async function copyPrompt(prompt: string) {
  clearTimeout(copyResetTimer);
  try {
    await navigator.clipboard.writeText(prompt);
    copiedPrompt.value = prompt;
    copyAnnouncement.value = "Prompt copied to clipboard";
  } catch {
    copiedPrompt.value = null;
    copyAnnouncement.value = "Couldn't copy the prompt. Select it and copy manually.";
  }
  copyResetTimer = setTimeout(() => {
    copiedPrompt.value = null;
    copyAnnouncement.value = "";
  }, 2000);
}

onBeforeUnmount(() => clearTimeout(copyResetTimer));
</script>

<style scoped>
.mcp-examples {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}

.mcp-example {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 16px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-bg-subtle);
}

.mcp-example-head {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.mcp-example-icon {
  width: 36px;
  height: 36px;
  border-radius: 8px;
  display: grid;
  place-items: center;
  margin-bottom: 6px;
  background: color-mix(in srgb, var(--color-accent) 14%, transparent);
  color: var(--color-accent);
}

.mcp-example-title {
  font-size: 14px;
  font-weight: 600;
  margin: 0;
  color: var(--color-text-primary);
}

.mcp-example-toggle {
  display: none;
}

/* The prompts line up along the bottom of each row of tiles. */
.mcp-example-body {
  display: flex;
  flex-direction: column;
  flex: 1;
  gap: 8px;
}

.mcp-example-desc {
  flex: 1;
  margin: 0 0 4px;
  font-size: 13px;
  line-height: 1.5;
  color: var(--color-text-secondary);
}

.mcp-example-prompt {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 10px 10px 10px 12px;
  border: 1px solid var(--color-border);
  border-radius: 8px;
  background: var(--color-surface);
  font-size: 13px;
  line-height: 1.45;
  color: var(--color-text-primary);
}

.mcp-example-prompt q {
  flex: 1;
}

.mcp-example-copy {
  flex: none;
  appearance: none;
  width: 32px;
  height: 32px;
  margin: -4px -2px -4px 0;
  border: 0;
  border-radius: 6px;
  display: grid;
  place-items: center;
  background: transparent;
  color: var(--color-text-secondary);
  cursor: pointer;
}

.mcp-example-copy:hover {
  background: var(--color-bg-subtle);
  color: var(--color-text-primary);
}

.mcp-example-copy:focus-visible {
  outline: 2px solid var(--color-accent);
  outline-offset: 1px;
}

/* Phones: one column, and every example but the first starts collapsed to a
   row with its icon, title and a chevron. */
@media (max-width: 768px) {
  .mcp-examples {
    grid-template-columns: minmax(0, 1fr);
  }

  .mcp-example {
    padding: 12px 14px;
  }

  .mcp-example-head {
    position: relative;
    flex-direction: row;
    align-items: center;
    gap: 12px;
  }

  /* Stretch the toggle over the whole row, so tapping the icon opens it too. */
  .mcp-example-toggle::after {
    content: "";
    position: absolute;
    inset: 0;
  }

  .mcp-example-icon {
    flex: none;
    margin-bottom: 0;
  }

  .mcp-example-title {
    flex: 1;
    min-width: 0;
  }

  .mcp-example-title-text {
    display: none;
  }

  .mcp-example-toggle {
    appearance: none;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    width: 100%;
    min-height: 44px;
    padding: 0;
    border: 0;
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }

  .mcp-example-toggle:focus-visible {
    outline: 2px solid var(--color-accent);
    outline-offset: 4px;
    border-radius: 4px;
  }

  .mcp-example-chevron {
    flex: none;
    color: var(--color-text-secondary);
    transition: transform 0.15s;
  }

  .mcp-example-toggle[aria-expanded="true"] .mcp-example-chevron {
    transform: rotate(180deg);
  }

  .mcp-example-body {
    margin-top: 10px;
  }

  .mcp-example.is-collapsed .mcp-example-body {
    display: none;
  }
}

@media (prefers-reduced-motion: reduce) {
  .mcp-example-chevron {
    transition: none;
  }
}
</style>
