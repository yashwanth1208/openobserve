// Copyright 2026 OpenObserve Inc.
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises } from "@vue/test-utils";
import { effectScope, h, type EffectScope } from "vue";
import { createMemoryHistory, createRouter, type Router } from "vue-router";
import { useNavigationPending } from "./useNavigationPending";

const page = { render: () => h("div") };

describe("useNavigationPending", () => {
  let router: Router;
  let release: () => void;
  let fail: (e: Error) => void;
  let scope: EffectScope;
  let state: ReturnType<typeof useNavigationPending>;

  beforeEach(async () => {
    vi.useFakeTimers();
    router = createRouter({
      history: createMemoryHistory(),
      routes: [
        { path: "/", component: page },
        {
          path: "/logs",
          component: () =>
            new Promise((resolve, reject) => {
              release = () => resolve(page);
              fail = reject;
            }),
        },
      ],
    });
    await router.push("/");
    scope = effectScope();
    state = scope.run(() => useNavigationPending(router))!;
  });
  afterEach(() => {
    scope.stop();
    vi.useRealTimers();
  });

  it("marks the route pending until it commits, and shows progress only after the delay", async () => {
    const nav = router.push("/logs");
    await flushPromises();
    expect(state.pending.value?.path).toBe("/logs");
    expect(state.navRoute.value.path).toBe("/logs");
    expect(router.currentRoute.value.path).toBe("/");
    expect(state.slow.value).toBe(false);
    vi.advanceTimersByTime(150);
    expect(state.slow.value).toBe(true);
    release();
    await nav;
    expect(state.pending.value).toBeNull();
    expect(state.slow.value).toBe(false);
    expect(state.navRoute.value.path).toBe("/logs");
  });

  it("clears the pending route when its page fails to load", async () => {
    const nav = router.push("/logs").catch(() => {});
    await flushPromises();
    fail(new Error("chunk"));
    await nav;
    expect(state.pending.value).toBeNull();
    expect(state.navRoute.value.path).toBe("/");
  });

  it("ignores a query-only change", async () => {
    await router.push("/?q=1");
    expect(state.pending.value).toBeNull();
  });
});
