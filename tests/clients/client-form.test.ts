import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { parseClientFormData } from "../../src/lib/clients/client-form.ts";

function form(fields: Record<string, string>): FormData {
  const formData = new FormData();
  for (const [name, value] of Object.entries(fields)) {
    formData.set(name, value);
  }
  return formData;
}

describe("parseClientFormData", () => {
  it("reads a blank or whitespace start_date as null", () => {
    for (const startDate of ["", "   "]) {
      const result = parseClientFormData(
        form({ name: "Johnson", start_date: startDate }),
      );
      assert.equal(result.success && result.data.start_date, null);
    }
  });

  it("reads a missing start_date as null", () => {
    const result = parseClientFormData(form({ name: "Johnson" }));
    assert.equal(result.success && result.data.start_date, null);
  });

  it("accepts a normal date, a leap day and a future date", () => {
    for (const startDate of ["2026-10-13", "2028-02-29", "2099-01-01"]) {
      const result = parseClientFormData(
        form({ name: "Johnson", start_date: startDate }),
      );
      assert.equal(result.success && result.data.start_date, startDate);
    }
  });

  it("refuses an impossible or junk start_date under that field", () => {
    for (const startDate of ["2026-02-31", "abc"]) {
      const result = parseClientFormData(
        form({ name: "Johnson", start_date: startDate }),
      );
      assert.equal(result.success, false);
      assert.equal(
        !result.success && result.fieldErrors.start_date,
        "Enter a valid date.",
      );
      assert.equal(
        !result.success && result.error,
        "Please correct the highlighted fields.",
      );
    }
  });

  it("still refuses a missing name and a bad email", () => {
    const result = parseClientFormData(form({ name: " ", email: "nope" }));
    assert.equal(result.success, false);
    assert.equal(!result.success && result.fieldErrors.name, "Name is required.");
    assert.equal(
      !result.success && result.fieldErrors.email,
      "Enter a valid email address.",
    );
  });
});
