import { describe, it, expect, vi, beforeEach, afterEach } from "vite-plus/test";
import { mount, flushPromises, RouterLinkStub } from "@vue/test-utils";
import { nextTick, reactive } from "vue";
import type * as Vue from "vue";
import GameShowPage from "./GameShowPage.vue";
import { GET_GAME } from "@/graphql/queries/games";
import { GET_STORES } from "@/graphql/queries/resources";

// ── Hoisted mocks ─────────────────────────────────────────────────

const { mockRequest, mockRoute, authState } = vi.hoisted(() => ({
  authState: { isAuthenticated: false, isModerator: false, isAdmin: false },
  mockRequest: vi.fn<(query: unknown, variables?: Record<string, unknown>) => Promise<unknown>>(),
  mockRoute: { params: { id: "1" } }
}));

vi.mock("@/graphql/client", () => ({
  gqlClient: { request: mockRequest }
}));

vi.mock("@/stores/auth", () => ({
  useAuthStore: () => authState
}));

vi.mock("vue-router", async () => {
  const { reactive: makeReactive } = await vi.importActual<typeof Vue>("vue");
  const route = makeReactive(mockRoute);
  return {
    useRoute: () => route,
    useRouter: () => ({ push: vi.fn<() => Promise<void>>(), replace: vi.fn<() => Promise<void>>() })
  };
});

vi.mock("@/composables/useImageColors", async () => {
  const { ref } = await vi.importActual<typeof Vue>("vue");
  return { useImageColors: () => ({ gradient: ref(null) }) };
});

function gameFixture(id: string, name: string) {
  return {
    game: {
      id,
      name,
      releaseDate: null,
      avgRating: null,
      coverUrl: null,
      developers: { nodes: [] },
      publishers: { nodes: [] },
      platforms: { nodes: [] },
      genres: { nodes: [] },
      engines: { nodes: [] },
      series: null,
      ratingCount: 0,
      isFavorited: false,
      isInLibrary: false,
      gamePurchaseId: null,
      owners: { nodes: [], totalCount: 0 },
      favoriters: { nodes: [], totalCount: 0 },
      moreFromSeries: { nodes: [] }
    }
  };
}

// GET_GAME answers are held until the test resolves them, so the loading
// state can be inspected. Every other query answers straight away.
let pendingGames: Array<() => void> = [];

function mountPage() {
  return mount(GameShowPage, {
    global: {
      stubs: {
        RouterLink: RouterLinkStub,
        GameHeroPanel: true,
        GameReviewsCard: true,
        GameActivityCard: true,
        GameDetailsCard: true,
        GameSeriesShelf: true,
        GameLibraryForm: true,
        GameLibrarySheet: true,
        ConfirmDialog: true,
        MergeGameDialog: true
      }
    }
  });
}

// ── Tests ─────────────────────────────────────────────────────────

describe("GameShowPage loading skeleton", () => {
  beforeEach(() => {
    pendingGames = [];
    mockRoute.params.id = "1";
    authState.isAuthenticated = false;
    mockRequest.mockReset();
    mockRequest.mockImplementation((query, variables) => {
      if (query === GET_GAME) {
        // Like the server, read "0001" or "1-foo" as game 1.
        const id = String(Number.parseInt(String(variables?.id), 10));
        return new Promise((resolve) => {
          pendingGames.push(() => resolve(gameFixture(id, `Game ${id}`)));
        });
      }
      return Promise.resolve({ stores: { nodes: [] }, game: null });
    });
    vi.stubGlobal(
      "matchMedia",
      vi.fn<(query: string) => Partial<MediaQueryList>>(() => ({
        matches: false,
        addEventListener: () => {},
        removeEventListener: () => {}
      }))
    );
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  async function resolveGames() {
    pendingGames.splice(0).forEach((resolve) => resolve());
    await flushPromises();
  }

  it("shows the skeleton until the game loads", async () => {
    const wrapper = mountPage();
    await flushPromises();

    const skeleton = wrapper.find(".game-skeleton");
    expect(skeleton.exists()).toBeTruthy();
    expect(skeleton.attributes("aria-busy")).toBe("true");
    expect(wrapper.find("[role='status']").text()).toBe("Loading game…");
    expect(wrapper.find(".game-title").exists()).toBeFalsy();

    await resolveGames();

    expect(wrapper.find(".game-skeleton").exists()).toBeFalsy();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");
    expect(wrapper.find("[role='status']").text()).toBe("");
  });

  it("shows the skeleton again instead of the previous game when moving to another game", async () => {
    const wrapper = mountPage();
    await resolveGames();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");

    reactive(mockRoute).params.id = "2";
    await nextTick();
    await flushPromises();

    expect(wrapper.find(".game-skeleton").exists()).toBeTruthy();
    expect(wrapper.find(".game-title").exists()).toBeFalsy();

    await resolveGames();

    expect(wrapper.find(".game-skeleton").exists()).toBeFalsy();
    expect(wrapper.find(".game-title").text()).toBe("Game 2");
  });

  it("closes the library form when moving to another game", async () => {
    authState.isAuthenticated = true;
    const wrapper = mountPage();
    await resolveGames();

    const libraryButton = wrapper.find("button[aria-haspopup='dialog']");
    await libraryButton.trigger("click");
    expect(libraryButton.attributes("aria-expanded")).toBe("true");
    expect(wrapper.findComponent({ name: "GameLibrarySheet" }).exists()).toBeTruthy();

    // e.g. browser Back to another game's page, which reuses this component.
    reactive(mockRoute).params.id = "2";
    await nextTick();
    await resolveGames();

    expect(wrapper.find(".game-title").text()).toBe("Game 2");
    expect(wrapper.findComponent({ name: "GameLibrarySheet" }).exists()).toBeFalsy();
    expect(wrapper.find("button[aria-haspopup='dialog']").attributes("aria-expanded")).toBe("false");
  });

  it("keeps the page in place while the same game refetches", async () => {
    authState.isAuthenticated = true;
    const wrapper = mountPage();
    await resolveGames();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");

    // Favoriting refetches the game; that request is held open here.
    await wrapper.find("button[aria-label='Favorite']").trigger("click");
    await flushPromises();
    expect(pendingGames).toHaveLength(1);

    expect(wrapper.find(".game-skeleton").exists()).toBeFalsy();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");

    await resolveGames();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");
  });

  it("treats a non-canonical id in the URL as the same game when refetching", async () => {
    authState.isAuthenticated = true;
    mockRoute.params.id = "0001";
    const wrapper = mountPage();
    await resolveGames();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");

    await wrapper.find("button[aria-label='Favorite']").trigger("click");
    await flushPromises();

    expect(wrapper.find(".game-skeleton").exists()).toBeFalsy();
    expect(wrapper.find(".game-title").text()).toBe("Game 1");
  });
});

describe("GameShowPage external links", () => {
  beforeEach(() => {
    mockRoute.params.id = "1";
    authState.isAuthenticated = false;
    mockRequest.mockReset();
    mockRequest.mockImplementation((query) => {
      if (query === GET_GAME) {
        const fixture = gameFixture("1", "Portal 2");
        return Promise.resolve({ game: { ...fixture.game, giantbombId: "Games/Portal_2" } });
      }
      return Promise.resolve({ stores: { nodes: [] }, game: null });
    });
    vi.stubGlobal(
      "matchMedia",
      vi.fn<(query: string) => Partial<MediaQueryList>>(() => ({
        matches: false,
        addEventListener: () => {},
        removeEventListener: () => {}
      }))
    );
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("links the Giant Bomb Wiki page for a Giant Bomb Wiki ID", async () => {
    const wrapper = mountPage();
    await flushPromises();

    const links = wrapper.findComponent({ name: "GameHeroPanel" }).props("externalLinks");
    expect(links).toContainEqual({
      label: "GiantBomb",
      url: "https://giantbomb.com/wiki/Games/Portal_2"
    });
  });
});

describe("GameShowPage stores", () => {
  beforeEach(() => {
    mockRoute.params.id = "1";
    mockRequest.mockReset();
    mockRequest.mockImplementation((query) => {
      if (query === GET_GAME) {
        return Promise.resolve(gameFixture("1", "Portal 2"));
      }
      return Promise.resolve({ stores: { nodes: [] }, game: null });
    });
    vi.stubGlobal(
      "matchMedia",
      vi.fn<(query: string) => Partial<MediaQueryList>>(() => ({
        matches: false,
        addEventListener: () => {},
        removeEventListener: () => {}
      }))
    );
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  const storesRequests = () => mockRequest.mock.calls.filter(([query]) => query === GET_STORES);

  it("doesn't fetch stores for signed-out visitors, who can't open the library form", async () => {
    authState.isAuthenticated = false;
    const wrapper = mountPage();
    await flushPromises();

    expect(storesRequests()).toHaveLength(0);
    wrapper.unmount();
  });

  it("fetches stores for the library form when signed in", async () => {
    authState.isAuthenticated = true;
    const wrapper = mountPage();
    await flushPromises();

    expect(storesRequests()).toHaveLength(1);
    wrapper.unmount();
  });
});

describe("GameShowPage release year", () => {
  beforeEach(() => {
    mockRoute.params.id = "1";
    authState.isAuthenticated = false;
    mockRequest.mockReset();
    mockRequest.mockImplementation((query) => {
      if (query === GET_GAME) {
        const fixture = gameFixture("1", "Matelotes");
        return Promise.resolve({ game: { ...fixture.game, releaseDate: "2027-01-01" } });
      }
      return Promise.resolve({ stores: { nodes: [] }, game: null });
    });
    vi.stubGlobal(
      "matchMedia",
      vi.fn<(query: string) => Partial<MediaQueryList>>(() => ({
        matches: false,
        addEventListener: () => {},
        removeEventListener: () => {}
      }))
    );
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  // The suite runs in America/Los_Angeles, where midnight UTC on Jan 1 is
  // still Dec 31 of the year before.
  it("shows the year of a New Year's Day release west of UTC", async () => {
    const wrapper = mountPage();
    await flushPromises();

    expect(wrapper.find(".hero-meta").text()).toContain("2027");
    expect(wrapper.find(".hero-meta").text()).not.toContain("2026");
  });
});
