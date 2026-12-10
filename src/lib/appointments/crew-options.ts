import { isActiveEmployee, type EmployeeOption } from "../employees/active.ts";

type CrewMember = {
  id: string;
  full_name: string;
  is_active: boolean;
  is_archived: boolean;
};

const INACTIVE_SUFFIX = " (inactive)";

// Active employees plus the current crew, so an inactive crew member stays visible and removable.
// full_name is the display label.
export function buildCrewOptions(
  activeEmployees: EmployeeOption[],
  crew: CrewMember[],
): EmployeeOption[] {
  const byId = new Map<string, EmployeeOption>(
    activeEmployees.map((employee) => [employee.id, employee]),
  );
  for (const member of crew) {
    if (byId.has(member.id)) continue;
    const label = isActiveEmployee(member) ? member.full_name : `${member.full_name}${INACTIVE_SUFFIX}`;
    byId.set(member.id, { id: member.id, full_name: label });
  }

  return [...byId.values()].sort((a, b) => a.full_name.localeCompare(b.full_name));
}
