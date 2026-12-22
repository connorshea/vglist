<template>
  <div>
    <section class="set-card" aria-labelledby="mcp-connect-heading">
      <h2 id="mcp-connect-heading" class="set-card-title">Connect Claude</h2>
      <p class="set-card-desc">
        Let Claude search vglist and manage your library for you, e.g. "add Hollow Knight to my library as completed, 40
        hours". It can only see and change your own library, and it never writes reviews. Admins only for now.
      </p>

      <div class="set-field mcp-url-field">
        <label for="mcp-server-url">MCP server URL</label>
        <div class="mcp-url-row">
          <input id="mcp-server-url" class="set-input" type="text" :value="serverUrl" readonly @focus="selectAll" />
          <button type="button" class="set-btn" aria-label="Copy MCP server URL" @click="copyUrl">
            <Check v-if="copyState === 'copied'" :size="15" :stroke-width="2" aria-hidden="true" />
            <Copy v-else :size="15" :stroke-width="2" aria-hidden="true" />
            <span aria-hidden="true">{{ copyState === "copied" ? "Copied" : "Copy" }}</span>
          </button>
          <span class="is-sr-only" role="status">{{ copyAnnouncement }}</span>
        </div>
      </div>

      <ol class="mcp-steps">
        <li>
          In claude.ai, go to
          <a href="https://claude.ai/customize/connectors" target="_blank" rel="noopener noreferrer"
            >Customize › Connectors</a
          >
          and choose <b>Add custom connector</b>.
        </li>
        <li>Name it "vglist", paste the URL above, and add it.</li>
        <li>Click <b>Connect</b>, then approve the connection on the vglist page that opens.</li>
      </ol>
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
      can connect it again from claude.ai.
    </ConfirmDialog>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, ref } from "vue";
import { Check, Copy, Unplug } from "@lucide/vue";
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

function selectAll(event: FocusEvent) {
  (event.target as HTMLInputElement).select();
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

.mcp-url-row .set-input {
  flex: 1;
  min-width: 0;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 13px;
}

.mcp-url-row .set-btn {
  min-height: 38px;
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
</style>
