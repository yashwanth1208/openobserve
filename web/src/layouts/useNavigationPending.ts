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

import { computed, onScopeDispose, shallowRef, type ComputedRef } from "vue";
import type { RouteLocationNormalized, Router } from "vue-router";

/** A navigation to a new path that has not committed yet (its page chunk is still loading), and whether it has taken long enough to show progress. */
export function useNavigationPending(router: Router, progressDelayMs = 150) {
  const pending = shallowRef<RouteLocationNormalized | null>(null);
  const slow = shallowRef(false);
  let timer: ReturnType<typeof setTimeout> | undefined;

  const settle = (to: RouteLocationNormalized) => {
    // A cancelled navigation settles after the one that replaced it started.
    if (to !== pending.value) return;
    clearTimeout(timer);
    pending.value = null;
    slow.value = false;
  };

  const stopBefore = router.beforeEach((to, from) => {
    clearTimeout(timer);
    // A query-only change keeps the same page, so there is nothing to wait for.
    if (to.path === from.path) {
      pending.value = null;
      slow.value = false;
      return;
    }
    pending.value = to;
    if (!slow.value) timer = setTimeout(() => (slow.value = true), progressDelayMs);
  });
  const stopAfter = router.afterEach((to) => settle(to));
  const stopError = router.onError((_error, to) => settle(to));
  onScopeDispose(() => {
    clearTimeout(timer);
    stopBefore();
    stopAfter();
    stopError();
  });

  // The route the rail should light: the one being opened, else the current one.
  const navRoute: ComputedRef<RouteLocationNormalized> = computed(
    () => pending.value ?? router.currentRoute.value,
  );
  return { pending, slow, navRoute };
}
