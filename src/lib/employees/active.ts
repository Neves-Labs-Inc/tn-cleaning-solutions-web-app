import type { SupabaseClient } from "@supabase/supabase-js";

import type { Database } from "@/types/database";

export type EmployeeOption = { id: string; full_name: string };

// The one app-side definition of an active employee.
export function isActiveEmployee(row: {
  is_active: boolean;
  is_archived: boolean;
}): boolean {
  return row.is_active && !row.is_archived;
}

// Active employees, A to Z by full_name. Throws on a failed read.
// The query filter must agree with isActiveEmployee.
export async function listActiveEmployees(
  db: SupabaseClient<Database>,
): Promise<EmployeeOption[]> {
  const { data, error } = await db
    .from("employees")
    .select("id, full_name")
    .eq("is_active", true)
    .eq("is_archived", false)
    .order("full_name", { ascending: true });
  if (error) throw error;

  return (data ?? []).map((row) => ({ id: row.id, full_name: row.full_name }));
}
