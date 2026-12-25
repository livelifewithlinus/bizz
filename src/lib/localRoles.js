// Local-first roles and staff roster used when the workspace runs without cloud sync.
// It mirrors the Phase 4 role contract (biztrack.core_roles / biztrack.permissions)
// so the same /staff console works in both modes.

export const CORE_ROLES = [
  { code: "OWNER", name: "Owner", scope: "workspace", assignable: false, summary: "Highest workspace authority. Derived from business ownership and never assignable." },
  { code: "SALESPERSON", name: "Salesperson", scope: "workspace", assignable: true, summary: "Default employee role for recording sales, personal sales history and Quick Entry." },
  { code: "DEVELOPER", name: "Developer", scope: "platform", assignable: true, summary: "Platform-level technical role. Grants no workspace data without a separate owner-authorized, scoped and audited grant." },
];

export const PERMISSION_CATALOGUE = [
  { permission_key: "sales.create", description: "Record sales", category: "Sales" },
  { permission_key: "sales.read_own", description: "View own sales history", category: "Sales" },
  { permission_key: "sales.read_all", description: "View all sales", category: "Sales" },
  { permission_key: "sales.correct", description: "Correct sales", category: "Sales" },
  { permission_key: "sales.reverse", description: "Reverse sales", category: "Sales" },
  { permission_key: "payments.create", description: "Create payments", category: "Sales" },
  { permission_key: "products.read", description: "View products and selling prices", category: "Products" },
  { permission_key: "products.create", description: "Register products", category: "Products" },
  { permission_key: "products.edit", description: "Edit products", category: "Products" },
  { permission_key: "products.archive", description: "Archive products", category: "Products" },
  { permission_key: "inventory.read", description: "View stock on hand", category: "Inventory" },
  { permission_key: "inventory.receive", description: "Receive stock", category: "Inventory" },
  { permission_key: "inventory.adjust", description: "Adjust stock", category: "Inventory" },
  { permission_key: "inventory.read_history", description: "View stock movement history", category: "Inventory" },
  { permission_key: "inventory.manage", description: "Manage inventory", category: "Inventory" },
  { permission_key: "expenses.create", description: "Record expenses", category: "Expenses" },
  { permission_key: "expenses.read_own", description: "View own expenses", category: "Expenses" },
  { permission_key: "expenses.read_all", description: "View all expenses", category: "Expenses" },
  { permission_key: "expenses.correct", description: "Correct expenses", category: "Expenses" },
  { permission_key: "expenses.delete", description: "Delete or void expenses", category: "Expenses" },
  { permission_key: "reports.revenue.read", description: "View revenue", category: "Revenue" },
  { permission_key: "reports.costs.read", description: "View product costs", category: "Costs" },
  { permission_key: "reports.profit.read", description: "View gross profit", category: "Profit" },
  { permission_key: "reports.read", description: "Access dashboards and date-range reports", category: "Reports" },
  { permission_key: "staff.invite", description: "Invite employees", category: "Staff" },
  { permission_key: "staff.suspend", description: "Suspend and reactivate employees", category: "Staff" },
  { permission_key: "staff.manage", description: "Manage employees", category: "Staff" },
  { permission_key: "members.manage", description: "Manage employees and invitations", category: "Staff" },
  { permission_key: "settings.manage", description: "Manage workspace configuration", category: "Settings" },
  { permission_key: "entries.create", description: "Create quick entries", category: "Quick Entry" },
  { permission_key: "entries.read_own", description: "Read own quick entries", category: "Quick Entry" },
  { permission_key: "entries.read_all", description: "Read all quick entries", category: "Quick Entry" },
  { permission_key: "entries.correct", description: "Correct quick entries", category: "Quick Entry" },
  { permission_key: "forms.submit", description: "Submit assigned forms", category: "Forms" },
];

export const SALESPERSON_DEFAULT_PERMISSIONS = [
  "sales.create", "sales.read_own", "products.read", "inventory.read",
  "entries.create", "entries.read_own", "forms.submit", "payments.create",
];

const STORAGE_KEY = "biztrack.localRoles.v1";
const OWNER_ROLE_ID = "core-owner";
const SALESPERSON_ROLE_ID = "core-salesperson";
const RESERVED_NAMES = ["owner", "salesperson", "developer"];
const PERMISSION_KEYS = new Set(PERMISSION_CATALOGUE.map(permission => permission.permission_key));

function seedState() {
  return {
    roles: [{
      id: SALESPERSON_ROLE_ID,
      name: "Salesperson",
      is_core: true,
      is_default: true,
      is_archived: false,
      permissionKeys: [...SALESPERSON_DEFAULT_PERMISSIONS],
      createdAt: new Date().toISOString(),
    }],
    members: [],
    audit: [],
  };
}

function readState() {
  try {
    const parsed = JSON.parse(localStorage.getItem(STORAGE_KEY));
    if (parsed && Array.isArray(parsed.roles) && Array.isArray(parsed.members) && Array.isArray(parsed.audit)) {
      return {
        roles: parsed.roles.filter(role => role && role.id && !role.is_archived).map(role => ({ ...role, permissionKeys: (role.permissionKeys || []).filter(key => PERMISSION_KEYS.has(key)) })),
        members: parsed.members.filter(member => member && member.id && Array.isArray(member.roleIds)).map(member => ({ ...member, overrides: member.overrides || {} })),
        audit: parsed.audit.filter(event => event && event.id),
      };
    }
  } catch {
    // Fall through to a fresh seed when local data is missing or unreadable.
  }
  const fresh = seedState();
  writeState(fresh);
  return fresh;
}

function writeState(state) {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
}

function logAudit(state, action, entityType, entityId, metadata = {}) {
  state.audit = [{
    id: crypto.randomUUID(),
    action,
    entity_type: entityType,
    entity_id: entityId,
    metadata,
    created_at: new Date().toISOString(),
    actorName: "Workspace owner",
  }, ...state.audit].slice(0, 100);
}

function assertRoleName(name, state, ignoreId) {
  const trimmed = String(name || "").trim();
  if (trimmed.length < 2 || trimmed.length > 60) throw new Error("Role names must be between 2 and 60 characters.");
  if (RESERVED_NAMES.includes(trimmed.toLowerCase())) throw new Error(`“${trimmed}” is reserved for a core role. Choose a different name.`);
  if (state.roles.some(role => role.id !== ignoreId && !role.is_archived && role.name.toLowerCase() === trimmed.toLowerCase())) {
    throw new Error("A role with that name already exists in this workspace.");
  }
  return trimmed;
}

function activeRole(state, roleId) {
  const role = state.roles.find(item => item.id === roleId && !item.is_archived);
  if (!role) throw new Error("Role not found in this workspace.");
  return role;
}

function validRoleIds(state, roleIds) {
  const unique = [...new Set(roleIds || [])];
  if (!unique.length) throw new Error("Each employee must have at least one role.");
  if (unique.some(id => !state.roles.some(role => role.id === id && !role.is_archived))) {
    throw new Error("One of the selected roles is no longer available.");
  }
  return unique;
}

export function loadLocalRoleSnapshot() {
  const state = readState();
  const roles = [
    { id: OWNER_ROLE_ID, name: "Owner", is_core: true, is_default: false, is_owner: true, is_archived: false },
    ...state.roles.filter(role => !role.is_archived).sort((a, b) => (Number(b.is_core) - Number(a.is_core)) || a.name.localeCompare(b.name)),
  ];
  const rolePermissions = [];
  for (const role of roles) {
    const keys = role.is_owner ? PERMISSION_CATALOGUE.map(permission => permission.permission_key) : role.permissionKeys || [];
    for (const key of keys) rolePermissions.push({ role_id: role.id, permission_id: key });
  }
  const memberOverrides = {};
  const members = state.members.map(member => {
    memberOverrides[member.id] = member.overrides || {};
    return {
      id: member.id,
      status: member.status,
      joined_at: member.joinedAt,
      profile: { full_name: member.name },
      roleIds: member.roleIds.filter(id => roles.some(role => role.id === id)),
      role_id: member.roleIds[0],
    };
  });
  return {
    roles,
    permissions: PERMISSION_CATALOGUE.map(permission => ({ id: permission.permission_key, ...permission })),
    rolePermissions,
    members,
    memberOverrides,
    audit: state.audit,
    invitations: [],
  };
}

export function createLocalRole(name) {
  const state = readState();
  const cleanName = assertRoleName(name, state);
  const role = {
    id: crypto.randomUUID(),
    name: cleanName,
    is_core: false,
    is_default: false,
    is_archived: false,
    permissionKeys: [],
    createdAt: new Date().toISOString(),
  };
  state.roles.push(role);
  logAudit(state, "role.created", "role", role.id, { name: cleanName });
  writeState(state);
  return role.id;
}

export function duplicateLocalRole(roleId, name) {
  const state = readState();
  const source = roleId === OWNER_ROLE_ID
    ? { name: "Owner", permissionKeys: PERMISSION_CATALOGUE.map(permission => permission.permission_key) }
    : activeRole(state, roleId);
  const cleanName = assertRoleName(name, state);
  const role = {
    id: crypto.randomUUID(),
    name: cleanName,
    is_core: false,
    is_default: false,
    is_archived: false,
    permissionKeys: [...source.permissionKeys],
    createdAt: new Date().toISOString(),
  };
  state.roles.push(role);
  logAudit(state, "role.duplicated", "role", role.id, { name: cleanName, source: source.name });
  writeState(state);
  return role.id;
}

export function renameLocalRole(roleId, name) {
  const state = readState();
  const role = activeRole(state, roleId);
  if (role.is_core || role.is_default) throw new Error("Core roles are protected and cannot be renamed.");
  const cleanName = assertRoleName(name, state, role.id);
  const previous = role.name;
  role.name = cleanName;
  logAudit(state, "role.renamed", "role", role.id, { from: previous, to: cleanName });
  writeState(state);
}

export function archiveLocalRole(roleId) {
  const state = readState();
  const role = activeRole(state, roleId);
  if (role.is_core || role.is_default) throw new Error("Core roles are protected and cannot be archived.");
  if (state.members.some(member => member.roleIds.includes(role.id))) {
    throw new Error("Reassign this role from every employee before archiving it.");
  }
  role.is_archived = true;
  logAudit(state, "role.archived", "role", role.id, { name: role.name });
  writeState(state);
}

export function setLocalRolePermissions(roleId, permissionKeys) {
  const state = readState();
  const role = activeRole(state, roleId);
  const before = [...role.permissionKeys].sort();
  const after = [...new Set(permissionKeys || [])].filter(key => PERMISSION_KEYS.has(key)).sort();
  role.permissionKeys = after;
  logAudit(state, "role.permissions_changed", "role", role.id, { name: role.name, added: after.filter(key => !before.includes(key)), removed: before.filter(key => !after.includes(key)) });
  writeState(state);
}

export function addLocalMember(name, roleIds) {
  const state = readState();
  const cleanName = String(name || "").trim();
  if (cleanName.length < 2 || cleanName.length > 80) throw new Error("Employee names must be between 2 and 80 characters.");
  const member = {
    id: crypto.randomUUID(),
    name: cleanName,
    roleIds: validRoleIds(state, roleIds),
    status: "active",
    joinedAt: new Date().toISOString(),
    overrides: {},
  };
  state.members.push(member);
  logAudit(state, "member.added", "membership", member.id, { name: cleanName });
  writeState(state);
  return member.id;
}

export function assignLocalMemberRoles(memberId, roleIds) {
  const state = readState();
  const member = state.members.find(item => item.id === memberId);
  if (!member) throw new Error("Employee not found in this workspace.");
  member.roleIds = validRoleIds(state, roleIds);
  logAudit(state, "member.roles_changed", "membership", member.id, { name: member.name, roles: member.roleIds });
  writeState(state);
}

export function setLocalMemberStatus(memberId, status) {
  const state = readState();
  const member = state.members.find(item => item.id === memberId);
  if (!member) throw new Error("Employee not found in this workspace.");
  if (!["active", "suspended"].includes(status)) throw new Error("Unsupported employee status.");
  member.status = status;
  logAudit(state, "member.status_changed", "membership", member.id, { name: member.name, status });
  writeState(state);
}

export function setLocalMemberPermission(memberId, permissionKey, value) {
  if (!PERMISSION_KEYS.has(permissionKey)) throw new Error("Unknown permission.");
  const state = readState();
  const member = state.members.find(item => item.id === memberId);
  if (!member) throw new Error("Employee not found in this workspace.");
  if (value === "inherit") delete member.overrides[permissionKey];
  else if (value === "allow" || value === "deny") member.overrides[permissionKey] = value;
  else throw new Error("Unsupported permission override.");
  logAudit(state, "member.permission_changed", "membership", member.id, { name: member.name, permission: permissionKey, value });
  writeState(state);
}

export function removeLocalMember(memberId) {
  const state = readState();
  const member = state.members.find(item => item.id === memberId);
  if (!member) throw new Error("Employee not found in this workspace.");
  state.members = state.members.filter(item => item.id !== memberId);
  logAudit(state, "member.removed", "membership", member.id, { name: member.name });
  writeState(state);
}

export function resetLocalRoles() {
  localStorage.removeItem(STORAGE_KEY);
}
