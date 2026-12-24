import { describe, it, expect, vi, beforeEach } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import AdminSteamBlocklistPage from "./AdminSteamBlocklistPage.vue";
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
    routes: [{ path: "/admin/steam-blocklist", component: AdminSteamBlocklistPage }]
  });
  await router.push(path);
  await router.isReady();
  const wrapper = mount(AdminSteamBlocklistPage, { global: { plugins: [router] } });
  await flushPromises();
  return { wrapper, router };
}

function inputs(wrapper: Awaited<ReturnType<typeof mountAt>>["wrapper"]) {
  return {
    name: wrapper.find<HTMLInputElement>('input[placeholder="Game name"]').element,
    appId: wrapper.find<HTMLInputElement>('input[placeholder="Steam App ID"]').element
  };
}

beforeEach(() => {
  clearQueryCache();
  mockRequest.mockReset();
  mockRequest.mockResolvedValue({ steamBlocklist: { nodes: [], pageInfo: { hasNextPage: false, endCursor: null } } });
});

// ── Tests ─────────────────────────────────────────────────────────

describe("AdminSteamBlocklistPage prefill", () => {
  it("starts empty without query params", async () => {
    const { wrapper } = await mountAt("/admin/steam-blocklist");
    expect(inputs(wrapper).name.value).toBe("");
    expect(inputs(wrapper).appId.value).toBe("");
  });

  it("prefills the form from ?name= and ?steamAppId=", async () => {
    const { wrapper } = await mountAt("/admin/steam-blocklist?name=Half-Life%20OST&steamAppId=12345");
    expect(inputs(wrapper).name.value).toBe("Half-Life OST");
    expect(inputs(wrapper).appId.value).toBe("12345");
  });

  it("ignores a steamAppId that isn't a positive integer", async () => {
    const { wrapper } = await mountAt("/admin/steam-blocklist?steamAppId=12abc");
    expect(inputs(wrapper).appId.value).toBe("");
  });

  it("clears the prefill params after adding the entry", async () => {
    mockRequest.mockResolvedValue({});
    const { wrapper, router } = await mountAt("/admin/steam-blocklist?name=Foo&steamAppId=12345");
    await wrapper.find("form").trigger("submit");
    await flushPromises();
    expect(mockRequest).toHaveBeenCalledWith(expect.anything(), { name: "Foo", steamAppId: 12345 });
    expect(router.currentRoute.value.query).toEqual({});
  });
});

function entry(id: number) {
  return { id: String(id), name: `Game ${id}`, steamAppId: id, user: null, createdAt: "2026-12-24T00:00:00Z" };
}

function page(ids: number[], hasNextPage: boolean) {
  return { steamBlocklist: { nodes: ids.map(entry), pageInfo: { hasNextPage, endCursor: null } } };
}

describe("AdminSteamBlocklistPage pagination", () => {
  it("loads the page in ?page= with an offset cursor", async () => {
    mockRequest.mockResolvedValue(page([3, 2, 1], false));
    const { wrapper } = await mountAt("/admin/steam-blocklist?page=3");
    expect(mockRequest).toHaveBeenCalledWith(expect.anything(), { first: 50, after: offsetCursor(100) });
    expect(wrapper.find('[aria-current="page"]').text()).toBe("3");
    expect(wrapper.findAll("tbody tr")).toHaveLength(3);
  });

  it("pushes the next page into the URL", async () => {
    mockRequest.mockResolvedValue(page([2, 1], true));
    const { wrapper, router } = await mountAt("/admin/steam-blocklist");
    expect(mockRequest).toHaveBeenCalledWith(expect.anything(), { first: 50, after: null });
    await wrapper.find('button[aria-label="Next page"]').trigger("click");
    await flushPromises();
    expect(router.currentRoute.value.query).toEqual({ page: "2" });
    expect(mockRequest).toHaveBeenLastCalledWith(expect.anything(), { first: 50, after: offsetCursor(50) });
  });

  it("hides the page controls when everything fits on one page", async () => {
    mockRequest.mockResolvedValue(page([1], false));
    const { wrapper } = await mountAt("/admin/steam-blocklist");
    expect(wrapper.find('nav[aria-label="pagination"]').exists()).toBeFalsy();
  });

  it("offers the first page when a later page is empty", async () => {
    const { wrapper, router } = await mountAt("/admin/steam-blocklist?page=9");
    expect(wrapper.text()).toContain("nothing on page 9");
    await wrapper.find("button.is-ghost").trigger("click");
    await flushPromises();
    expect(router.currentRoute.value.query).toEqual({});
  });

  it("goes back to page 1 after adding an entry on a later page", async () => {
    mockRequest.mockResolvedValue(page([2, 1], false));
    const { wrapper, router } = await mountAt("/admin/steam-blocklist?page=2&name=Foo&steamAppId=12345");
    mockRequest.mockClear();
    await wrapper.find("form").trigger("submit");
    await flushPromises();
    expect(router.currentRoute.value.query).toEqual({});
    const listCalls = mockRequest.mock.calls.filter(([, variables]) => variables && "first" in variables);
    expect(listCalls).toEqual([[expect.anything(), { first: 50, after: null }]]);
  });

  it("reloads the current page after removing an entry", async () => {
    mockRequest.mockResolvedValue(page([2, 1], false));
    const { wrapper } = await mountAt("/admin/steam-blocklist?page=2");
    mockRequest.mockClear();
    await wrapper.find("tbody button").trigger("click");
    await flushPromises();
    expect(mockRequest).toHaveBeenCalledWith(expect.anything(), { steamBlocklistEntryId: "2" });
    expect(mockRequest).toHaveBeenLastCalledWith(expect.anything(), { first: 50, after: offsetCursor(50) });
  });
});
