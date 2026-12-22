<template>
  <div>
    <section class="set-card" aria-labelledby="mcp-connect-heading">
      <h2 id="mcp-connect-heading" class="set-card-title">Connect an AI assistant</h2>
      <p class="set-card-desc">
        Let an assistant like Claude or ChatGPT search vglist and manage your library for you, e.g. "add Hollow Knight
        to my library as completed, 40 hours". It can only see and change your own library, and it never writes reviews.
      </p>

      <div class="set-field mcp-url-field">
        <span id="mcp-server-url-label" class="set-label">MCP server URL</span>
        <div class="mcp-url-row">
          <code id="mcp-server-url" class="mcp-url" aria-labelledby="mcp-server-url-label"
            ><span>{{ serverUrl }}</span></code
          >
          <button type="button" class="set-btn" aria-label="Copy MCP server URL" @click="copyUrl">
            <Check v-if="copyState === 'copied'" :size="15" :stroke-width="2" aria-hidden="true" />
            <Copy v-else :size="15" :stroke-width="2" aria-hidden="true" />
            <span class="mcp-copy-label" aria-hidden="true">{{ copyState === "copied" ? "Copied" : "Copy" }}</span>
          </button>
          <span class="is-sr-only" role="status">{{ copyAnnouncement }}</span>
        </div>
      </div>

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

      <div id="mcp-client-panel" role="tabpanel" :aria-labelledby="`mcp-client-tab-${activeClient}`">
        <template v-if="activeClient === 'claude'">
          <a :href="claudeAddUrl" class="set-btn is-primary mcp-add-link" target="_blank" rel="noopener noreferrer">
            <ExternalLink :size="15" :stroke-width="2" aria-hidden="true" />
            <span>Add to Claude</span>
            <span class="is-sr-only">(opens claude.ai in a new tab)</span>
          </a>
          <ol class="mcp-steps">
            <li>
              Click <b>Add to Claude</b>. It opens claude.ai with the name and URL filled in; check the URL and click
              <b>Add</b>.
            </li>
            <li>Click <b>Connect</b>, then approve the connection on the vglist page that opens.</li>
          </ol>
        </template>
        <ol v-else class="mcp-steps">
          <li>
            In ChatGPT, go to
            <a href="https://chatgpt.com/plugins" target="_blank" rel="noopener noreferrer">Plugins</a>, click <b>+</b>,
            and choose <b>Add custom MCP server</b>.
          </li>
          <li>Name it "vglist", paste the URL above as the server URL, and set authentication to <b>OAuth</b>.</li>
          <li>Accept the warning, choose <b>Create as a plugin</b>, and install it.</li>
          <li>Approve the connection on the vglist page that opens.</li>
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
import { computed, onBeforeUnmount, ref } from "vue";
import { Check, Copy, ExternalLink, Unplug } from "@lucide/vue";
import ConfirmDialog from "@/components/ConfirmDialog.vue";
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

// ── Copying the URL ─────────────────────────────────────────────────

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
    await navigator.clipboard.writeText(serverUrl);
    copyState.value = "copied";
  } catch {
    copyState.value = "failed";
  }
  copyResetTimer = setTimeout(() => {
    copyState.value = "idle";
  }, 2000);
}

onBeforeUnmount(() => clearTimeout(copyResetTimer));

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
.mcp-url-field {
  max-width: none;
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
  background: var(--color-bg-subtle);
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

.mcp-client-tabs {
  display: inline-flex;
  padding: 3px;
  gap: 2px;
  margin-bottom: 12px;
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
  padding: 0.3rem 0.75rem;
  border-radius: 6px;
  cursor: pointer;
  white-space: nowrap;
}

.mcp-client-tab:hover {
  color: var(--color-text-primary);
}

.mcp-client-tab.is-active {
  background: var(--color-surface);
  color: var(--color-text-primary);
  font-weight: 600;
  box-shadow: 0 1px 2px rgb(0 0 0 / 0.08);
}

.mcp-client-tab:focus-visible {
  outline: 2px solid var(--color-accent);
  outline-offset: 1px;
}

.mcp-add-link {
  margin-bottom: 12px;
  text-decoration: none;
}

.mcp-steps {
  margin: 0;
  padding-left: 20px;
  font-size: 14px;
  line-height: 1.6;
  color: var(--color-text-secondary);
}

.mcp-steps a {
  color: var(--color-accent);
}

.mcp-steps a:focus-visible {
  outline: 2px solid var(--color-accent);
  outline-offset: 2px;
}

.mcp-steps b {
  color: var(--color-text-primary);
  font-weight: 600;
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
/* Phones: an icon-only copy button leaves more room for the URL, the
   assistant tabs split the width, and the steps get a tighter indent. */
@media (max-width: 768px) {
  .mcp-url-row .set-btn {
    width: 40px;
    min-height: 40px;
    padding: 0;
    justify-content: center;
    flex-shrink: 0;
  }

  .mcp-copy-label {
    display: none;
  }

  .mcp-client-tabs {
    display: grid;
    grid-template-columns: repeat(2, 1fr);
    width: 100%;
  }

  .mcp-client-tab {
    padding: 0.45rem 0.5rem;
  }

  .mcp-add-link {
    width: 100%;
    min-height: 44px;
  }

  .mcp-steps {
    padding-left: 18px;
    line-height: 1.5;
  }

  .mcp-steps li + li {
    margin-top: 6px;
  }
}
</style>
