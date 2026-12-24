import { describe, it, expect, vi, beforeEach } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import AdminWikidataBlocklistPage from "./AdminWikidataBlocklistPage.vue";
import { clearQueryCache } from "@/graphql/query-cache";
import { offsetCursor } from "@/utils/pagination";

// ── Hoisted mocks ─────────────────────────────────────────────────

const { mockRequest } = vi.hoisted(() => ({
  mockRequest: vi.fn<(query: unknown, variables?: Record<string, unknown>) => Promise<unknown>>()
}));

vi.mock("@/graphql/client", () => ({
  gqlClient: { request: mockRequest }
}));

vi.mock("@/composables/useSnackbar", () => ({
  useSnackbar: () => ({ show: vi.fn<(text: string, type?: "success" | "error") => void>() })
}));

// ── Helpers ───────────────────────────────────────────────────────

async function mountAt(path: string) {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/admin/wikidata-blocklist", component: AdminWikidataBlocklistPage }]
  });
  await router.push(path);
  await router.isReady();
  const wrapper = mount(AdminWikidataBlocklistPage, { global: { plugins: [router] } });
  await flushPromises();
  return { wrapper, router };
}

function page(ids: number[], hasNextPage: boolean) {
  return {
    wikidataBlocklist: {
      nodes: ids.map((id) => ({ id: String(id), name: `Game ${id}`, wikidataId: id, user: null, createdAt: "" })),
      pageInfo: { hasNextPage, endCursor: null }
    }
  };
}

beforeEach(() => {
  clearQueryCache();
  mockRequest.mockReset();
  mockRequest.mockResolvedValue(page([], false));
});

// ── Tests ─────────────────────────────────────────────────────────

describe("AdminWikidataBlocklistPage pagination", () => {
  it("loads the page in ?page= with an offset cursor", async () => {
    mockRequest.mockResolvedValue(page([2, 1], false));
    const { wrapper } = await mountAt("/admin/wikidata-blocklist?page=2");
    expect(mockRequest).toHaveBeenCalledWith(expect.anything(), { first: 50, after: offsetCursor(50) });
    expect(wrapper.find('[aria-current="page"]').text()).toBe("2");
    expect(wrapper.findAll("tbody tr")).toHaveLength(2);
  });

  it("pushes the previous page into the URL", async () => {
    mockRequest.mockResolvedValue(page([2, 1], true));
    const { wrapper, router } = await mountAt("/admin/wikidata-blocklist?page=2");
    await wrapper.find('button[aria-label="Previous page"]').trigger("click");
    await flushPromises();
    expect(router.currentRoute.value.query).toEqual({});
    expect(mockRequest).toHaveBeenLastCalledWith(expect.anything(), { first: 50, after: null });
  });

  it("says the blocklist is empty on page 1", async () => {
    const { wrapper } = await mountAt("/admin/wikidata-blocklist");
    expect(wrapper.text()).toContain("No entries in the Wikidata blocklist.");
    expect(wrapper.find('nav[aria-label="pagination"]').exists()).toBeFalsy();
  });

  it("offers the first page when a later page is empty", async () => {
    const { wrapper } = await mountAt("/admin/wikidata-blocklist?page=4");
    expect(wrapper.text()).toContain("nothing on page 4");
    expect(wrapper.text()).not.toContain("No entries in the Wikidata blocklist.");
  });

  it("reloads the current page after removing an entry", async () => {
    mockRequest.mockResolvedValue(page([2, 1], false));
    const { wrapper } = await mountAt("/admin/wikidata-blocklist?page=2");
    mockRequest.mockClear();
    await wrapper.find("tbody button").trigger("click");
    await flushPromises();
    expect(mockRequest).toHaveBeenCalledWith(expect.anything(), { wikidataBlocklistEntryId: "2" });
    expect(mockRequest).toHaveBeenLastCalledWith(expect.anything(), { first: 50, after: offsetCursor(50) });
  });
});
