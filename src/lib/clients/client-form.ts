import { isCalendarDate } from "../dates/calendar.ts";

export type ClientFieldErrors = {
  name?: string;
  email?: string;
  start_date?: string;
};

export type ParsedClientInput = {
  name: string;
  email: string | null;
  phone: string | null;
  notes: string | null;
  is_active: boolean;
  start_date: string | null;
  address: string;
};

export type ClientFormResult =
  | { success: true; data: ParsedClientInput }
  | { success: false; error: string; fieldErrors: ClientFieldErrors };

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function parseClientFormData(formData: FormData): ClientFormResult {
  const name = String(formData.get("name") ?? "").trim();
  const emailRaw = String(formData.get("email") ?? "").trim();
  const phoneRaw = String(formData.get("phone") ?? "").trim();
  const notesRaw = String(formData.get("notes") ?? "").trim();
  const startDateRaw = String(formData.get("start_date") ?? "").trim();
  const isActive = formData.get("is_active") === "on";

  const fieldErrors: ClientFieldErrors = {};
  if (!name) {
    fieldErrors.name = "Name is required.";
  }
  if (emailRaw && !EMAIL_PATTERN.test(emailRaw)) {
    fieldErrors.email = "Enter a valid email address.";
  }
  // Any real date is fine, past or future: the admin may know of a start we haven't reached.
  if (startDateRaw && !isCalendarDate(startDateRaw)) {
    fieldErrors.start_date = "Enter a valid date.";
  }

  let result: ClientFormResult;
  if (Object.keys(fieldErrors).length > 0) {
    result = {
      success: false,
      error: "Please correct the highlighted fields.",
      fieldErrors,
    };
  } else {
    result = {
      success: true,
      data: {
        name,
        email: emailRaw || null,
        phone: phoneRaw || null,
        notes: notesRaw || null,
        is_active: isActive,
        start_date: startDateRaw || null,
        address: "",
      },
    };
  }
  return result;
}
