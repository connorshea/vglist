import { describe, it, expect, vi, beforeEach } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import OauthAuthorizePage from "./OauthAuthorizePage.vue";
import { APPROVE_MCP_AUTHORIZATION } from "@/graphql/mutations/mcp";

// ── Hoisted mocks ─────────────────────────────────────────────────

const { mockRoute, mockRequest, mockAssign, authState } = vi.hoisted(() => ({
  mockRoute: { query: {} },
  mockRequest: vi.fn<(query: unknown, variables?: Record<string, unknown>) => Promise<unknown>>(),
  mockAssign: vi.fn<(url: string) => void>(),
  authState: { isAdmin: true }
}));

vi.mock("vue-router", () => ({
  useRoute: () => mockRoute
}));

vi.mock("@/graphql/client", () => ({
  gqlClient: { request: mockRequest }
}));

vi.mock("@/stores/auth", () => ({
  useAuthStore: () => ({ isAdmin: authState.isAdmin, user: { username: "connor" } })
}));

const mountOptions = { global: { stubs: { RouterLink: true } } };

const validQuery = {
  client_id: "https://claude.ai/oauth/mcp-oauth-client-metadata",
  redirect_uri: "https://claude.ai/api/mcp/auth_callback",
  response_type: "code",
  code_challenge: "a".repeat(43),
  code_challenge_method: "S256",
  state: "xyz",
  resource: "https://api.vglist.co/mcp"
};

function buttons(wrapper: ReturnType<typeof mount>) {
  return wrapper.findAll("button").map((button) => button.text());
}

// ── Tests ─────────────────────────────────────────────────────────

describe("OauthAuthorizePage", () => {
  beforeEach(() => {
    mockRoute.query = { ...validQuery };
    mockRequest.mockReset();
    mockAssign.mockReset();
    authState.isAdmin = true;
    Object.defineProperty(window, "location", { value: { assign: mockAssign }, configurable: true });
  });

  it("names Claude and the redirect host", () => {
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    expect(wrapper.get("h1").text()).toBe("Connect Claude to vglist");
    expect(wrapper.text()).toContain("sent back to claude.ai");
    expect(wrapper.text()).toContain("can't see other users or write reviews");
    expect(buttons(wrapper)).toEqual(["Allow", "Cancel"]);
  });

  it("names ChatGPT", () => {
    mockRoute.query = {
      ...validQuery,
      client_id: "https://chatgpt.com/oauth/client.json",
      redirect_uri: "https://chatgpt.com/connector_platform_oauth_redirect"
    };
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    expect(wrapper.get("h1").text()).toBe("Connect ChatGPT to vglist");
    expect(wrapper.text()).toContain("sent back to chatgpt.com");
    expect(wrapper.text()).toContain("your own ChatGPT account");
  });

  it("approves and redirects back to Claude", async () => {
    mockRequest.mockResolvedValue({
      approveMcpAuthorization: { redirectUrl: "https://claude.ai/api/mcp/auth_callback?code=vglc_1", errors: [] }
    });
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    await wrapper.get("button.auth-submit").trigger("click");
    await flushPromises();

    expect(mockRequest).toHaveBeenCalledWith(APPROVE_MCP_AUTHORIZATION, {
      clientId: validQuery.client_id,
      redirectUri: validQuery.redirect_uri,
      responseType: "code",
      codeChallenge: validQuery.code_challenge,
      codeChallengeMethod: "S256",
      state: "xyz",
      resource: validQuery.resource,
      approve: true
    });
    expect(mockAssign).toHaveBeenCalledWith("https://claude.ai/api/mcp/auth_callback?code=vglc_1");
  });

  it("declines by asking the server for the access_denied redirect", async () => {
    mockRequest.mockResolvedValue({
      approveMcpAuthorization: {
        redirectUrl: "https://claude.ai/api/mcp/auth_callback?error=access_denied",
        errors: []
      }
    });
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    await wrapper.get("button.oauth-cancel").trigger("click");
    await flushPromises();

    expect(mockRequest.mock.calls[0]?.[1]).toMatchObject({ approve: false });
    expect(mockAssign).toHaveBeenCalledWith("https://claude.ai/api/mcp/auth_callback?error=access_denied");
  });

  it("shows server errors without redirecting", async () => {
    mockRequest.mockResolvedValue({
      approveMcpAuthorization: { redirectUrl: null, errors: ["That redirect URL is not allowed."] }
    });
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    await wrapper.get("button.auth-submit").trigger("click");
    await flushPromises();

    expect(wrapper.get('[role="alert"]').text()).toContain("That redirect URL is not allowed.");
    expect(mockAssign).not.toHaveBeenCalled();
    expect(buttons(wrapper)).toEqual([]);
  });

  it("tells non-admins it's admin-only and only offers Cancel", () => {
    authState.isAdmin = false;
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    expect(wrapper.get('[role="alert"]').text()).toContain("only available to admins");
    expect(buttons(wrapper)).toEqual(["Cancel"]);
  });

  it("explains a link with missing parameters and offers no buttons", () => {
    mockRoute.query = {};
    const wrapper = mount(OauthAuthorizePage, mountOptions);

    expect(wrapper.get('[role="alert"]').text()).toContain("missing some details");
    expect(buttons(wrapper)).toEqual([]);
  });
});
