// Kept out of the "use server" action module so tests can read it.
// No visit page is listed: revalidating a deleted visit re-renders it into notFound().
export const DELETE_REVALIDATED_PATHS = [
  "/solutions/appointments",
  "/solutions/dashboard",
  "/solutions/time-tracking",
  "/solutions/time-sheets",
];
