<template>
  <div>
    <McpExamples />

    <section class="set-card" aria-labelledby="mcp-connect-heading">
      <h2 id="mcp-connect-heading" class="set-card-title">Connect an AI assistant</h2>
      <p class="set-card-desc">
        Let an assistant add or edit games in your library so you can interact via voice or add games based on a photo
        of your physical library. It cannot write reviews for you or do anything other than search for games and modify
        your library.
      </p>

      <div class="mcp-client-tabs" role="tablist" aria-label="Assistant">
        <button
          v-for="(client, index) in CLIENTS"
          :id="`mcp-client-tab-${client.key}`"
          :key="client.key"
          :ref="(el) => (tabRefs[index] = el as HTMLButtonElement | null)"
          type="button"
          role="tab"
          class="mcp-client-tab"
          :class="{ 'is-active': activeClient === client.key }"
          :aria-selected="activeClient === client.key"
          aria-controls="mcp-client-panel"
          :tabindex="activeClient === client.key ? 0 : -1"
          @click="activeClient = client.key"
          @keydown="onTabKeydown($event, index)"
        >
          {{ client.label }}
        </button>
      </div>

      <div id="mcp-client-panel" class="mcp-panel" role="tabpanel" :aria-labelledby="`mcp-client-tab-${activeClient}`">
        <template v-if="activeClient === 'claude'">
          <ol class="mcp-stepper">
            <li>
              <span class="mcp-step-title">Add vglist to Claude</span>
              <span class="mcp-step-desc">
                This opens claude.ai with the name and URL filled in. Check the URL, then click <b>Add</b>.
              </span>
              <a
                :href="claudeAddUrl"
                class="set-btn is-primary mcp-step-action"
                target="_blank"
                rel="noopener noreferrer"
              >
                <ExternalLink :size="15" :stroke-width="2" aria-hidden="true" />
                <span>Add to Claude</span>
                <span class="is-sr-only">(opens claude.ai in a new tab)</span>
              </a>
            </li>
            <li>
              <span class="mcp-step-title">Connect your account</span>
              <span class="mcp-step-desc">
                Click <b>Connect</b> next to vglist, then approve the connection on the vglist page that opens.
              </span>
            </li>
          </ol>
          <div class="mcp-manual">
            <p class="mcp-manual-note">
              Adding it by hand? In claude.ai, go to <b>Customize › Connectors › Add custom connector</b> and use this
              URL.
            </p>
            <McpServerUrl :url="serverUrl" />
          </div>
        </template>

        <ol v-else class="mcp-stepper">
          <li>
            <span class="mcp-step-title">Open ChatGPT's plugins</span>
            <span class="mcp-step-desc">Click <b>+</b> and choose <b>Add custom MCP server</b>.</span>
            <a
              href="https://chatgpt.com/plugins"
              class="set-btn mcp-step-action"
              target="_blank"
              rel="noopener noreferrer"
            >
              <ExternalLink :size="15" :stroke-width="2" aria-hidden="true" />
              <span>Open ChatGPT</span>
              <span class="is-sr-only">(opens chatgpt.com in a new tab)</span>
            </a>
          </li>
          <li>
            <span class="mcp-step-title">Fill in the server</span>
            <span class="mcp-step-desc">
              Name it "vglist", paste this URL as the server URL, and set authentication to <b>OAuth</b>.
            </span>
            <McpServerUrl class="mcp-step-action" :url="serverUrl" />
          </li>
          <li>
            <span class="mcp-step-title">Create and install it</span>
            <span class="mcp-step-desc">Accept the warning, choose <b>Create as a plugin</b>, and install it.</span>
          </li>
          <li>
            <span class="mcp-step-title">Connect your account</span>
            <span class="mcp-step-desc">Approve the connection on the vglist page that opens.</span>
          </li>
        </ol>
      </div>
    </section>

    <section class="set-card" aria-labelledby="mcp-connections-heading">
      <h2 id="mcp-connections-heading" class="set-card-title">Connected apps</h2>
      <p class="set-card-desc">
        Disconnecting an app stops it from using your account right away. Signing out doesn't disconnect apps, but
        changing or resetting your password does.
      </p>

      <p v-if="loading && !connections.length" class="mcp-muted">Loading connected apps…</p>
      <p v-else-if="error" class="set-error">Couldn't load your connected apps: {{ error }}</p>

      <ul v-else-if="connections.length" class="mcp-list" aria-label="Connected apps">
        <li v-for="connection in connections" :key="connection.id" class="set-row">
          <span>
            <span class="set-row-title">{{ connection.clientName }}</span>
            <span class="set-row-desc">{{ describe(connection) }}</span>
          </span>
          <button
            type="button"
            class="set-btn"
            :aria-label="`Disconnect ${connection.clientName}`"
            @click="openDisconnect(connection)"
          >
            <Unplug :size="15" :stroke-width="2" aria-hidden="true" />
            <span>Disconnect</span>
          </button>
        </li>
      </ul>

      <p v-else class="mcp-muted">Nothing is connected yet.</p>
    </section>

    <ConfirmDialog
      v-model="showDisconnectDialog"
      title="Disconnect this app?"
      confirm-label="Disconnect"
      loading-label="Disconnecting…"
      :loading="disconnecting"
      @confirm="handleDisconnect"
    >
      <template #icon>
        <Unplug :size="22" :stroke-width="1.8" />
      </template>
      <strong>{{ disconnectingConnection?.clientName }}</strong> won't be able to use your vglist account anymore. You
      can connect it again from the app.
    </ConfirmDialog>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from "vue";
import { ExternalLink, Unplug } from "@lucide/vue";
import ConfirmDialog from "@/components/ConfirmDialog.vue";
import McpExamples from "./McpExamples.vue";
import McpServerUrl from "./McpServerUrl.vue";
import { gqlClient } from "@/graphql/client";
import { useQuery } from "@/composables/useGraphQL";
import { useSnackbar } from "@/composables/useSnackbar";
import { GET_CURRENT_USER_MCP_CONNECTED_APPS } from "@/graphql/queries/users";
import { DISCONNECT_MCP_CONNECTION } from "@/graphql/mutations/mcp";
import { extractGqlError } from "@/utils/graphql-errors";
import { timeAgo } from "@/utils/time";
import type { DisconnectMcpConnectionMutation, GetCurrentUserMcpConnectedAppsQuery } from "@/types/graphql";

type McpConnectedApp = NonNullable<
  NonNullable<GetCurrentUserMcpConnectedAppsQuery["currentUser"]>["mcpConnectedApps"]
>[number];

const { show: showSnackbar } = useSnackbar();

// The MCP server lives on the API host (McpController).
const serverUrl = new URL("/mcp", import.meta.env.VITE_API_URL || window.location.origin).toString();

// claude.ai opens its Add custom connector dialog with these filled in, and
// asks the user to check the URL: https://github.com/anthropics/claude-ai-mcp/issues/74
// ChatGPT has no such link.
const claudeAddUrl = `https://claude.ai/customize/connectors?${new URLSearchParams({
  modal: "add-custom-connector",
  connectorName: "vglist",
  connectorUrl: serverUrl
}).toString()}`;

const { data, loading, error, refetch } = useQuery<GetCurrentUserMcpConnectedAppsQuery>(
  GET_CURRENT_USER_MCP_CONNECTED_APPS
);
const connections = computed<McpConnectedApp[]>(() => data.value?.currentUser?.mcpConnectedApps ?? []);

function describe(connection: McpConnectedApp): string {
  const connected = `Connected ${new Date(connection.createdAt).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric"
  })}`;
  return connection.lastUsedAt
    ? `${connected} · Last used ${timeAgo(connection.lastUsedAt)}`
    : `${connected} · Not used yet`;
}

// ── Assistant tabs ──────────────────────────────────────────────────

// The apps McpOauth::CLIENTS lets connect.
const CLIENTS = [
  { key: "claude", label: "Claude" },
  { key: "chatgpt", label: "ChatGPT" }
] as const;
type ClientKey = (typeof CLIENTS)[number]["key"];

const activeClient = ref<ClientKey>("claude");
const tabRefs = ref<(HTMLButtonElement | null)[]>([]);

// Arrow keys move between tabs (WAI-ARIA tabs pattern), with automatic activation.
function onTabKeydown(event: KeyboardEvent, index: number) {
  let next: number;
  if (event.key === "ArrowRight") {
    next = (index + 1) % CLIENTS.length;
  } else if (event.key === "ArrowLeft") {
    next = (index - 1 + CLIENTS.length) % CLIENTS.length;
  } else if (event.key === "Home") {
    next = 0;
  } else if (event.key === "End") {
    next = CLIENTS.length - 1;
  } else {
    return;
  }

  event.preventDefault();
  activeClient.value = CLIENTS[next]!.key;
  tabRefs.value[next]?.focus();
}

// ── Disconnecting ───────────────────────────────────────────────────

const showDisconnectDialog = ref(false);
const disconnectingConnection = ref<McpConnectedApp | null>(null);
const disconnecting = ref(false);

function openDisconnect(connection: McpConnectedApp) {
  disconnectingConnection.value = connection;
  showDisconnectDialog.value = true;
}

async function handleDisconnect() {
  const target = disconnectingConnection.value;
  if (!target) {
    return;
  }

  disconnecting.value = true;
  try {
    await gqlClient.request<DisconnectMcpConnectionMutation>(DISCONNECT_MCP_CONNECTION, { id: target.id });
    showDisconnectDialog.value = false;
    showSnackbar(`${target.clientName} disconnected.`);
    await refetch();
  } catch (e) {
    showSnackbar(`Couldn't disconnect: ${extractGqlError(e)}`, "error");
  } finally {
    disconnecting.value = false;
  }
}
</script>

<style scoped>
.mcp-client-tabs {
  display: inline-flex;
  padding: 3px;
  gap: 2px;
  border-radius: 8px;
  background: var(--color-bg-subtle);
  border: 1px solid var(--color-border);
}

.mcp-client-tab {
  appearance: none;
  border: 0;
  background: transparent;
  color: var(--color-text-secondary);
  font: inherit;
  font-size: 0.875rem;
  font-weight: 500;
  padding: 0.3rem 0.9rem;
  border-radius: 6px;
  cursor: pointer;
  white-space: nowrap;
}

.mcp-client-tab:hover {
  color: var(--color-text-primary);
}

/* Same selected style as the privacy toggle in ProfileSettings.vue: accent tint,
   accent text and a solid accent ring (>= 3:1 against the track, WCAG 1.4.11). */
.mcp-client-tab.is-active {
  background: color-mix(in srgb, var(--color-accent) 14%, var(--color-surface));
  color: var(--color-accent);
  font-weight: 600;
  box-shadow: inset 0 0 0 1px var(--color-accent);
}

@media (prefers-color-scheme: dark) {
  .mcp-client-tab.is-active {
    background: color-mix(in srgb, var(--p-300) 34%, var(--color-surface));
    color: var(--p-100);
  }
}

.mcp-client-tab:focus-visible {
  outline: 2px solid var(--color-accent);
  outline-offset: 1px;
}

/* The selected assistant's steps, in a soft box under the tabs. */
.mcp-panel {
  margin-top: 12px;
  padding: 18px 20px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-bg-subtle);
}

/* Numbered steps: a small circled number beside each step's title and text. */
.mcp-stepper {
  list-style: none;
  margin: 0;
  padding: 0;
  counter-reset: mcp-step;
}

.mcp-stepper > li {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 2px;
  padding-left: 36px;
  counter-increment: mcp-step;
}

.mcp-stepper > li + li {
  margin-top: 18px;
}

.mcp-stepper > li::before {
  content: counter(mcp-step);
  position: absolute;
  left: 0;
  top: -1px;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  display: grid;
  place-items: center;
  background: color-mix(in srgb, var(--color-accent) 14%, transparent);
  color: var(--color-accent);
  font-size: 12px;
  font-weight: 700;
}

.mcp-step-title {
  font-size: 14px;
  font-weight: 600;
  line-height: 22px;
  color: var(--color-text-primary);
}

.mcp-step-desc {
  font-size: 13px;
  line-height: 1.5;
  color: var(--color-text-secondary);
}

.mcp-step-desc b,
.mcp-manual-note b {
  color: var(--color-text-primary);
  font-weight: 600;
}

.mcp-step-action {
  margin-top: 10px;
}

a.mcp-step-action {
  align-self: flex-start;
  text-decoration: none;
}

.mcp-manual {
  display: flex;
  flex-direction: column;
  gap: 8px;
  margin-top: 18px;
  padding-top: 16px;
  border-top: 1px solid var(--color-border);
}

.mcp-manual-note {
  margin: 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--color-text-secondary);
}

.mcp-list {
  list-style: none;
  margin: 0;
  padding: 0;
}

.mcp-muted {
  font-size: 13px;
  color: var(--color-text-secondary);
  margin: 0;
}

/* Phones: tabs split the width, the panel gets tighter, and step buttons fill
   the row so they're easy to tap. */
@media (max-width: 768px) {
  .mcp-client-tabs {
    display: grid;
    grid-template-columns: repeat(2, 1fr);
    width: 100%;
  }

  .mcp-client-tab {
    padding: 0.45rem 0.5rem;
  }

  .mcp-panel {
    padding: 16px 14px;
  }

  .mcp-stepper > li {
    padding-left: 34px;
  }

  a.mcp-step-action {
    align-self: stretch;
    min-height: 44px;
  }
}
</style>
