import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  isActiveEmployee,
  listActiveEmployees,
} from "../../src/lib/employees/active.ts";
import { createFakeSupabase } from "../time-sheets/fake-supabase.ts";

function employee(id: string, fullName: string, isActive: boolean, isArchived: boolean) {
  return { id, full_name: fullName, is_active: isActive, is_archived: isArchived };
}

describe("isActiveEmployee", () => {
  it("is true for an active, non-archived employee", () => {
    assert.equal(isActiveEmployee({ is_active: true, is_archived: false }), true);
  });

  it("is false for a deactivated employee", () => {
    assert.equal(isActiveEmployee({ is_active: false, is_archived: false }), false);
  });

  it("is false for an archived employee, even if still flagged active", () => {
    assert.equal(isActiveEmployee({ is_active: true, is_archived: true }), false);
  });

  it("is false for a deactivated, archived employee", () => {
    assert.equal(isActiveEmployee({ is_active: false, is_archived: true }), false);
  });
});

describe("listActiveEmployees", () => {
  it("returns only active, non-archived employees as id and name, A to Z", async () => {
    const { db } = createFakeSupabase({
      employees: [
        employee("c", "Cara", true, false),
        employee("x", "Dee", false, false),
        employee("a", "Ana", true, false),
        employee("z", "Eve", true, true),
        employee("b", "Bia", true, false),
      ],
    });

    const result = await listActiveEmployees(db);

    assert.deepEqual(result, [
      { id: "a", full_name: "Ana" },
      { id: "b", full_name: "Bia" },
      { id: "c", full_name: "Cara" },
    ]);
  });

  it("throws when the read fails", async () => {
    const { db } = createFakeSupabase({ employees: [] }, ["employees"]);

    await assert.rejects(() => listActiveEmployees(db), { message: "connection reset" });
  });
});
