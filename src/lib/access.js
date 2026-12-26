export const EMPLOYEE_SCREENS = [
  {
    name: "Inventory",
    permissions: [
      "sales.create", "sales.read_own", "sales.read_all", "sales.reverse",
      "products.read", "products.create", "products.edit", "products.archive",
      "inventory.read", "inventory.receive", "inventory.adjust", "inventory.manage",
    ],
  },
  {
    name: "Entries",
    permissions: [
      "entries.read_all", "entries.read_own", "entries.create",
      "expenses.read_own", "expenses.read_all", "expenses.create",
    ],
  },
  { name: "Forms", permissions: ["forms.submit"] },
  {
    name: "Reports",
    permissions: ["reports.read", "reports.revenue.read", "reports.costs.read", "reports.profit.read"],
  },
  { name: "Overview", permissions: ["entries.read_all"] },
  {
    name: "Staff",
    permissions: ["staff.invite", "staff.suspend", "staff.manage", "members.manage"],
  },
];

export function normalizeAccess(access) {
  const permissions = Array.isArray(access?.permissions) ? access.permissions : [];
  return {
    isOwner: Boolean(access?.isOwner),
    status: access?.status || "none",
    roleNames: Array.isArray(access?.roleNames) ? access.roleNames : [],
    permissions,
    permissionSet: new Set(permissions),
  };
}

export function hasPermission(access, ...keys) {
  if (!access) return false;
  if (access.isOwner) return true;
  const set = access.permissionSet || new Set(access.permissions || []);
  return keys.some(key => set.has(key));
}

export function employeeScreens(access) {
  if (!access) return [];
  return EMPLOYEE_SCREENS.filter(screen => hasPermission(access, ...screen.permissions));
}

export function screenLabel(name, access) {
  if (name !== "Inventory" || access?.isOwner) return name;
  return hasPermission(access, "sales.create", "sales.read_own", "sales.read_all")
    ? "Sales Counter"
    : "Inventory";
}

export function defaultScreen(access) {
  if (!access) return "";
  if (access.isOwner) return "Overview";
  return employeeScreens(access)[0]?.name || "";
}

export function roleLabel(access) {
  if (!access) return "";
  if (access.isOwner) return "Owner";
  return access.roleNames?.length ? access.roleNames.join(" + ") : "Team member";
}
