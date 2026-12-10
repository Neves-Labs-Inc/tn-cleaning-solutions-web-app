import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { buildCrewOptions } from "../../src/lib/appointments/crew-options.ts";

const ana = { id: "a", full_name: "Ana Souza" };
const bea = { id: "b", full_name: "Bea Lima" };

function crewMember(
  overrides: Partial<{ id: string; full_name: string; is_active: boolean; is_archived: boolean }>,
) {
  return { id: "c", full_name: "Cora Dias", is_active: true, is_archived: false, ...overrides };
}

describe("buildCrewOptions", () => {
  it("offers only the active employees when the crew is empty", () => {
    assert.deepEqual(buildCrewOptions([bea, ana], []), [ana, bea]);
  });

  it("includes an inactive crew member labelled (inactive)", () => {
    const crew = [crewMember({ id: "x", full_name: "Ana Souza", is_active: false })];
    assert.deepEqual(buildCrewOptions([bea], crew), [
      { id: "x", full_name: "Ana Souza (inactive)" },
      bea,
    ]);
  });

  it("labels an archived crew member (inactive)", () => {
    const crew = [crewMember({ id: "x", full_name: "Zed", is_archived: true })];
    assert.deepEqual(buildCrewOptions([], crew), [{ id: "x", full_name: "Zed (inactive)" }]);
  });

  it("does not duplicate an active crew member and keeps her plain name", () => {
    const crew = [crewMember({ id: "a", full_name: "Ana Souza" })];
    assert.deepEqual(buildCrewOptions([ana, bea], crew), [ana, bea]);
  });

  it("sorts by displayed name", () => {
    const crew = [crewMember({ id: "x", full_name: "Bia", is_active: false })];
    const result = buildCrewOptions([{ id: "z", full_name: "Zoe" }, ana], crew);
    assert.deepEqual(result.map((option) => option.full_name), ["Ana Souza", "Bia (inactive)", "Zoe"]);
  });
});
