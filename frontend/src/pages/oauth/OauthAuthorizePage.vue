<template>
  <AuthLayout>
    <h1>Connect {{ clientName }} to vglist</h1>
    <p class="auth-sub">Signed in as <b>{{ authStore.user?.username }}</b></p>

    <div v-if="problem" class="auth-alert" role="alert">
      <CircleAlert :size="16" :stroke-width="2" aria-hidden="true" />
      <span>
        <b>Can't connect.</b>
        {{ problem }}
      </span>
    </div>

    <template v-else>
      <p class="oauth-intro">
        <b>{{ clientName }}</b> wants to use your vglist account. You'll be sent back to <b>{{ redirectHost }}</b>.
      </p>
      <ul class="oauth-scopes" aria-label="What it will be able to do">
        <li>
          <Check :size="16" :stroke-width="2" aria-hidden="true" />
          Search vglist's games
        </li>
        <li>
          <Check :size="16" :stroke-width="2" aria-hidden="true" />
          See your library
        </li>
        <li>
          <Check :size="16" :stroke-width="2" aria-hidden="true" />
          Add, update, and remove games in your library
        </li>
        <li>
          <Check :size="16" :stroke-width="2" aria-hidden="true" />
          Import games from the Steam account you connected
        </li>
        <li class="is-no">
          <X :size="16" :stroke-width="2" aria-hidden="true" />
          It can't see other users or write reviews
        </li>
      </ul>
      <p class="oauth-note">
        Only allow this if you just started connecting vglist from your own {{ clientName }} account. Someone who sends
        you this link could otherwise connect your library to their {{ clientName }}. You can disconnect it at any time
        in Settings › MCP.
      </p>
    </template>

    <button v-if="!problem" type="button" class="auth-submit" :disabled="submitting !== null" @click="answer(true)">
      {{ submitting === "approve" ? "Connecting…" : "Allow" }}
    </button>
    <button
      v-if="canDecline"
      type="button"
      class="auth-passkey oauth-cancel"
      :disabled="submitting !== null"
      @click="answer(false)"
    >
      {{ submitting === "decline" ? "Cancelling…" : "Cancel" }}
    </button>
  </AuthLayout>
</template>

<script setup lang="ts">
import { computed, ref } from "vue";
import { useRoute } from "vue-router";
import { Check, CircleAlert, X } from "@lucide/vue";
import AuthLayout from "@/components/auth/AuthLayout.vue";
import { gqlClient } from "@/graphql/client";
import { APPROVE_MCP_AUTHORIZATION } from "@/graphql/mutations/mcp";
import { useAuthStore } from "@/stores/auth";
import { extractGqlError } from "@/utils/graphql-errors";
import type { ApproveMcpAuthorizationMutation } from "@/types/graphql";

const route = useRoute();
const authStore = useAuthStore();

function param(name: string): string | undefined {
  const value = route.query[name];
  return typeof value === "string" && value !== "" ? value : undefined;
}

const request = {
  clientId: param("client_id"),
  redirectUri: param("redirect_uri"),
  responseType: param("response_type"),
  codeChallenge: param("code_challenge"),
  codeChallengeMethod: param("code_challenge_method"),
  state: param("state"),
  resource: param("resource")
};

function hostOf(url: string | undefined): string | undefined {
  if (!url) {
    return undefined;
  }
  try {
    return new URL(url).host;
  } catch {
    return undefined;
  }
}

const redirectHost = hostOf(request.redirectUri);
// The server only accepts these apps' client IDs (McpOauth::CLIENTS), so name them.
const CLIENT_NAMES: Record<string, string> = { "claude.ai": "Claude", "chatgpt.com": "ChatGPT" };
const clientHost = hostOf(request.clientId);
const clientName = (clientHost && CLIENT_NAMES[clientHost]) || "An app";

const missingParams = !request.clientId || !request.redirectUri || !request.responseType || !request.codeChallenge;

// Set when the server rejects the request, or it can't be approved.
const serverError = ref("");
const submitting = ref<"approve" | "decline" | null>(null);

const problem = computed(() => {
  if (missingParams) {
    return "This link is missing some details. Start connecting again from the app.";
  }
  if (!authStore.isAdmin) {
    return "The vglist MCP server is only available to admins right now.";
  }
  return serverError.value;
});

// Declining sends the browser back to the app, so only offer it when the
// request has what the server needs to validate where that is.
const canDecline = computed(() => !missingParams && serverError.value === "");

async function answer(approve: boolean) {
  if (submitting.value || missingParams) {
    return;
  }
  submitting.value = approve ? "approve" : "decline";
  serverError.value = "";

  try {
    const result = (
      await gqlClient.request<ApproveMcpAuthorizationMutation>(APPROVE_MCP_AUTHORIZATION, {
        ...request,
        codeChallengeMethod: request.codeChallengeMethod ?? "",
        approve
      })
    ).approveMcpAuthorization;

    if (result?.redirectUrl) {
      // Leave `submitting` set: the page is about to unload.
      window.location.assign(result.redirectUrl);
      return;
    }
    serverError.value = result?.errors.join(" ") || "Something went wrong. Try again from the app.";
  } catch (e) {
    serverError.value = extractGqlError(e);
  }
  submitting.value = null;
}
</script>

<style scoped>
.oauth-intro {
  font-size: 14px;
  line-height: 1.5;
  color: var(--color-text-secondary);
  margin: 0 0 12px;
}

.oauth-intro b {
  color: var(--color-text-primary);
}

.oauth-scopes {
  list-style: none;
  margin: 0 0 16px;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
  font-size: 14px;
  color: var(--color-text-primary);
}

.oauth-scopes li {
  display: flex;
  align-items: center;
  gap: 8px;
}

.oauth-scopes svg {
  flex-shrink: 0;
  color: var(--color-accent);
}

.oauth-scopes li.is-no {
  color: var(--color-text-secondary);
}

.oauth-scopes li.is-no svg {
  color: var(--color-text-tertiary);
}

.oauth-note {
  font-size: 12px;
  color: var(--color-text-tertiary);
  margin: 0 0 20px;
}

.oauth-cancel {
  margin-top: 10px;
}
</style>
