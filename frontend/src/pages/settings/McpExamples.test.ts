import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import McpExamples from "./McpExamples.vue";

const writeText = vi.fn<(text: string) => Promise<void>>();

describe("McpExamples", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    writeText.mockReset();
    writeText.mockResolvedValue(undefined);
    Object.defineProperty(navigator, "clipboard", { value: { writeText }, configurable: true });
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it("lists each example with a heading and its prompts", () => {
    const wrapper = mount(McpExamples);

    const titles = wrapper.findAll(".mcp-example-title-text").map((title) => title.text());
    expect(titles).toEqual([
      "Add your shelf from a photo",
      "Bring your library from another tracker",
      "Log what you played by voice",
      "Tidy up your library"
    ]);
    expect(wrapper.findAll("h3")).toHaveLength(4);
    expect(wrapper.findAll(".mcp-example-prompt")).toHaveLength(6);
    wrapper.unmount();
  });

  it("starts with only the first example expanded, and toggles the others", async () => {
    const wrapper = mount(McpExamples);
    const toggles = wrapper.findAll(".mcp-example-toggle");
    const items = wrapper.findAll(".mcp-example");

    expect(toggles.map((toggle) => toggle.attributes("aria-expanded"))).toEqual(["true", "false", "false", "false"]);
    expect(items.map((item) => item.classes("is-collapsed"))).toEqual([false, true, true, true]);
    expect(toggles[1].attributes("aria-controls")).toBe(items[1].get(".mcp-example-body").attributes("id"));

    await toggles[1].trigger("click");
    expect(toggles[1].attributes("aria-expanded")).toBe("true");
    expect(items[1].classes("is-collapsed")).toBeFalsy();

    await toggles[0].trigger("click");
    expect(toggles[0].attributes("aria-expanded")).toBe("false");
    expect(items[0].classes("is-collapsed")).toBeTruthy();
    wrapper.unmount();
  });

  it("copies a prompt and announces it", async () => {
    const wrapper = mount(McpExamples);
    const prompt = wrapper.findAll(".mcp-example-prompt")[2];

    await prompt.get("button").trigger("click");
    await flushPromises();

    expect(writeText).toHaveBeenCalledWith(prompt.get("q").text());
    expect(wrapper.get('[role="status"]').text()).toBe("Prompt copied to clipboard");

    vi.advanceTimersByTime(2000);
    await flushPromises();
    expect(wrapper.get('[role="status"]').text()).toBe("");
    wrapper.unmount();
  });

  it("names which prompt each copy button copies", () => {
    const wrapper = mount(McpExamples);
    const labels = wrapper.findAll(".mcp-example-copy").map((button) => button.attributes("aria-label"));

    expect(labels[0]).toBe("Copy example prompt: Add your shelf from a photo");
    expect(labels[2]).toBe("Copy example prompt 1 of 2: Log what you played by voice");
    expect(labels[3]).toBe("Copy example prompt 2 of 2: Log what you played by voice");
    wrapper.unmount();
  });

  it("says so when copying fails", async () => {
    writeText.mockRejectedValue(new Error("denied"));
    const wrapper = mount(McpExamples);

    await wrapper.get(".mcp-example-copy").trigger("click");
    await flushPromises();

    expect(wrapper.get('[role="status"]').text()).toBe("Couldn't copy the prompt. Select it and copy manually.");
    wrapper.unmount();
  });
});
