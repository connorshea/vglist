import { describe, it, expect, vi, beforeEach } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import { ref } from "vue";
import McpSettings from "./McpSettings.vue";
import { DISCONNECT_MCP_CONNECTION } from "@/graphql/mutations/mcp";
import type { GetCurrentUserMcpConnectedAppsQuery } from "@/types/graphql";

// ── Hoisted mocks ─────────────────────────────────────────────────

const { mockRequest, mockRefetch, queryData, writeText } = vi.hoisted(() => ({
  mockRequest: vi.fn<(query: unknown, variables?: Record<string, unknown>) => Promise<unknown>>(),
  mockRefetch: vi.fn<() => Promise<void>>(),
  queryData: { value: null as GetCurrentUserMcpConnectedAppsQuery | null },
  writeText: vi.fn<(text: string) => Promise<void>>()
}));

vi.mock("@/graphql/client", () => ({
  gqlClient: { request: mockRequest }
}));

vi.mock("@/composables/useGraphQL", () => ({
  useQuery: () => ({
    data: ref(queryData.value),
    loading: ref(false),
    error: ref(null),
    refetch: mockRefetch
  })
}));

function withConnections(mcpConnectedApps: { id: string; clientName: string; lastUsedAt: string | null }[]) {
  queryData.value = {
    currentUser: {
      id: "1",
      mcpConnectedApps: mcpConnectedApps.map((connection) => ({ ...connection, createdAt: "2026-12-21T12:00:00Z" }))
    }
  };
}

// ConfirmDialog teleports to the body.
const mountOptions = { attachTo: document.body };

describe("McpSettings", () => {
  beforeEach(() => {
    mockRequest.mockReset();
    mockRefetch.mockReset();
    mockRefetch.mockResolvedValue(undefined);
    writeText.mockReset();
    writeText.mockResolvedValue(undefined);
    Object.defineProperty(navigator, "clipboard", { value: { writeText }, configurable: true });
    withConnections([]);
  });

  it("shows the MCP server URL and copies it", async () => {
    const wrapper = mount(McpSettings, mountOptions);
    const input = wrapper.get<HTMLInputElement>("#mcp-server-url");

    expect(input.element.value).toMatch(/\/mcp$/);
    await wrapper.get('button[aria-label="Copy MCP server URL"]').trigger("click");
    await flushPromises();
    expect(writeText).toHaveBeenCalledWith(input.element.value);
    wrapper.unmount();
  });

  it("says when nothing is connected", () => {
    const wrapper = mount(McpSettings, mountOptions);
    expect(wrapper.text()).toContain("Nothing is connected yet.");
    wrapper.unmount();
  });

  it("lists connections and disconnects one after confirming", async () => {
    withConnections([{ id: "7", clientName: "Claude", lastUsedAt: null }]);
    mockRequest.mockResolvedValue({ disconnectMcpConnection: { disconnected: true } });
    const wrapper = mount(McpSettings, mountOptions);

    expect(wrapper.text()).toContain("Claude");
    expect(wrapper.text()).toContain("Not used yet");

    await wrapper.get('button[aria-label="Disconnect Claude"]').trigger("click");
    await flushPromises();
    expect(document.body.textContent).toContain("Disconnect this app?");
    const dialogConfirm = [...document.body.querySelectorAll('[role="dialog"] button')].find(
      (button) => button.textContent?.trim() === "Disconnect"
    ) as HTMLButtonElement | undefined;
    dialogConfirm?.click();
    await flushPromises();

    expect(mockRequest).toHaveBeenCalledWith(DISCONNECT_MCP_CONNECTION, { id: "7" });
    expect(mockRefetch).toHaveBeenCalled();
    wrapper.unmount();
  });
});
