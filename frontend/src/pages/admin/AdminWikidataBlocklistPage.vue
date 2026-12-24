<template>
  <div>
    <div v-if="!wbLoaded && wbLoading" class="has-text-centered py-6">Loading...</div>
    <div v-if="wbError" class="notification is-danger">{{ wbError }}</div>

    <template v-if="wbLoaded">
      <div class="table-container">
        <table class="table is-fullwidth is-striped">
          <thead>
            <tr>
              <th>Wikidata ID</th>
              <th>Game Name</th>
              <th>Created by</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="entry in wbEntries" :key="entry.id">
              <td>
                <a
                  :href="`https://www.wikidata.org/wiki/Q${entry.wikidataId}`"
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  {{ entry.wikidataId }}
                </a>
              </td>
              <td>{{ entry.name }}</td>
              <td>
                <router-link v-if="entry.user" :to="`/users/${entry.user.slug}`">
                  {{ entry.user.username }}
                </router-link>
              </td>
              <td>
                <button class="button is-small is-danger is-outlined" @click="removeFromWikidataBlocklist(entry.id)">
                  Remove
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <PaginationNav
        v-if="wbEntries.length && (wbPage > 1 || wbHasNextPage)"
        :current-page="wbPage"
        :has-next-page="wbHasNextPage"
        :loading="wbLoading"
        @prev="wbGoToPage(wbPage - 1)"
        @next="wbGoToPage(wbPage + 1)"
      />
      <p v-if="wbEntries.length === 0 && wbPage > 1" class="has-text-centered has-text-grey py-4">
        There&rsquo;s nothing on page {{ wbPage }}.
        <button type="button" class="button is-ghost p-0" @click="wbGoToPage(1)">Go to the first page</button>
      </p>
      <p v-else-if="wbEntries.length === 0" class="has-text-centered has-text-grey py-4">
        No entries in the Wikidata blocklist.
      </p>
    </template>
  </div>
</template>

<script setup lang="ts">
import PaginationNav from "@/components/PaginationNav.vue";
import { useUrlPagedConnection } from "@/composables/useUrlPagedConnection";
import { useSnackbar } from "@/composables/useSnackbar";
import { gqlClient } from "@/graphql/client";
import { GET_WIKIDATA_BLOCKLIST } from "@/graphql/queries/admin";
import { REMOVE_FROM_WIKIDATA_BLOCKLIST } from "@/graphql/mutations/admin";
import { extractGqlError } from "@/utils/graphql-errors";
import type { GetWikidataBlocklistQuery } from "@/types/graphql";

const { show: showSnackbar } = useSnackbar();

const {
  nodes: wbEntries,
  loaded: wbLoaded,
  loading: wbLoading,
  error: wbError,
  page: wbPage,
  hasNextPage: wbHasNextPage,
  goToPage: wbGoToPage,
  refetch: wbRefetch
} = useUrlPagedConnection(GET_WIKIDATA_BLOCKLIST, {
  select: (data: GetWikidataBlocklistQuery) => data.wikidataBlocklist
});

async function removeFromWikidataBlocklist(id: string) {
  try {
    await gqlClient.request(REMOVE_FROM_WIKIDATA_BLOCKLIST, { wikidataBlocklistEntryId: id });
    showSnackbar("Removed from Wikidata blocklist.");
    void wbRefetch();
  } catch (err) {
    showSnackbar(extractGqlError(err), "error");
  }
}
</script>
