// Builds the owner's roles dashboard model from a role snapshot.
// Shared by the local store and the cloud console so both modes summarise access the same way.

export const CATEGORY_ORDER = ["Sales","Products","Inventory","Expenses","Revenue","Costs","Profit","Reports","Staff","Settings","Quick Entry","Forms","Other"];

const categoryRank = category => {
  const index = CATEGORY_ORDER.indexOf(category);
  return index === -1 ? CATEGORY_ORDER.length : index;
};

export function groupPermissionsByCategory(permissions = []) {
  const byCategory = new Map();
  for (const permission of permissions) {
    const category = permission.category || "Other";
    if (!byCategory.has(category)) byCategory.set(category, []);
    byCategory.get(category).push(permission);
  }
  return [...byCategory.entries()]
    .sort(([a], [b]) => categoryRank(a) - categoryRank(b) || a.localeCompare(b))
    .map(([title, items]) => ({ title, items: [...items].sort((a, b) => a.permission_key.localeCompare(b.permission_key)) }));
}

const AUDIT_LABELS = {
  "role.created": "Role created",
  "role.duplicated": "Role duplicated",
  "role.renamed": "Role renamed",
  "role.archived": "Role archived",
  "role.permissions_changed": "Role permissions updated",
  "member.added": "Employee added",
  "member.roles_changed": "Employee roles updated",
  "member.status_changed": "Employee status changed",
  "member.permission_changed": "Permission override changed",
  "member.removed": "Employee removed",
  "invitation.created": "Invitation created",
  "invitation.revoked": "Invitation revoked",
  "invitation.accepted": "Invitation accepted",
};

export function describeAuditEvent(event = {}) {
  const metadata = event.metadata || {};
  const action = event.action || "";
  const fallback = action ? action.replaceAll(".", " ").replace(/^./, c => c.toUpperCase()) : "Access update";
  const label = AUDIT_LABELS[action] || fallback;
  let detail = metadata.name || metadata.email || "";
  if (action === "role.permissions_changed") {
    const added = metadata.added?.length || 0;
    const removed = metadata.removed?.length || 0;
    detail = [metadata.name, added ? `+${added} added` : null, removed ? `−${removed} removed` : null].filter(Boolean).join(" · ");
  } else if (action === "member.status_changed" && metadata.status) {
    detail = [metadata.name || "Employee", `now ${metadata.status}`].filter(Boolean).join(" · ");
  } else if (action === "member.permission_changed") {
    detail = [metadata.name, metadata.permission, metadata.value].filter(Boolean).join(" · ");
  } else if (action === "member.roles_changed" && Array.isArray(metadata.roles)) {
    detail = [metadata.name, `${metadata.roles.length} role${metadata.roles.length === 1 ? "" : "s"}`].filter(Boolean).join(" · ");
  }
  return {
    id: event.id,
    action,
    label,
    detail,
    actor: event.actorName || "Workspace system",
    createdAt: event.created_at,
  };
}

export function buildRolesDashboard(snapshot = {}, { now = Date.now() } = {}) {
  const roles = snapshot.roles || [];
  const permissions = snapshot.permissions || [];
  const rolePermissions = snapshot.rolePermissions || [];
  const members = snapshot.members || [];
  const memberOverrides = snapshot.memberOverrides || {};
  const invitations = snapshot.invitations || [];
  const audit = snapshot.audit || [];
  const owner = snapshot.owner || null;

  const permissionById = new Map(permissions.map(permission => [permission.id, permission.permission_key]));
  const allKeys = permissions.map(permission => permission.permission_key);
  const keysByRole = new Map(roles.map(role => [role.id, new Set(role.is_owner ? allKeys : [])]));
  for (const link of rolePermissions) {
    const key = permissionById.get(link.permission_id);
    if (key && keysByRole.has(link.role_id)) keysByRole.get(link.role_id).add(key);
  }

  const membersByRole = new Map(roles.map(role => [role.id, []]));
  for (const member of members) {
    for (const roleId of member.roleIds || []) {
      if (membersByRole.has(roleId)) membersByRole.get(roleId).push(member);
    }
  }

  const roleCards = roles.map(role => {
    const kind = role.is_owner ? "owner" : role.is_core ? "core" : "custom";
    const keys = [...(keysByRole.get(role.id) || [])];
    const assigned = kind === "owner"
      ? [{ id: "owner", name: owner?.name || "Workspace owner", status: "owner" }]
      : (membersByRole.get(role.id) || []).map(member => ({
          id: member.id,
          name: member.profile?.full_name || "Team member",
          status: member.status || "active",
        }));
    return {
      id: role.id,
      name: role.name,
      kind,
      permissionKeys: keys,
      permissionCount: keys.length,
      memberCount: assigned.length,
      memberNames: assigned.map(member => member.name),
      members: assigned,
    };
  });

  const categories = groupPermissionsByCategory(permissions).map(group => ({
    title: group.title,
    total: group.items.length,
    counts: Object.fromEntries(roleCards.map(role => {
      const keys = keysByRole.get(role.id) || new Set();
      return [role.id, group.items.filter(item => keys.has(item.permission_key)).length];
    })),
  }));

  const activeMembers = members.filter(member => member.status === "active").length;
  const suspendedMembers = members.filter(member => member.status === "suspended").length;
  const overrideRows = Object.entries(memberOverrides).flatMap(([membershipId, overrides]) =>
    Object.entries(overrides || {}).map(([permissionKey, value]) => ({ membershipId, permissionKey, value }))
  );
  const allowOverrides = overrideRows.filter(row => row.value === "allow").length;
  const denyOverrides = overrideRows.filter(row => row.value === "deny").length;
  const expiringInvitations = invitations.filter(invitation => {
    const expiresAt = new Date(invitation.expires_at).getTime();
    return Number.isFinite(expiresAt) && expiresAt > now && expiresAt - now <= 48 * 60 * 60 * 1000;
  });

  const customRoles = roleCards.filter(role => role.kind === "custom");
  const attention = [];

  if (suspendedMembers) {
    attention.push({
      id: "suspended",
      tone: "warning",
      title: `${suspendedMembers} suspended ${suspendedMembers === 1 ? "employee" : "employees"}`,
      detail: "Suspended staff keep their roles but cannot use the workspace until reactivated.",
      cta: "Review suspended staff",
      action: { tab: "employees", filter: { kind: "status", status: "suspended" } },
    });
  }

  const emptyRoles = customRoles.filter(role => role.permissionCount === 0);
  if (emptyRoles.length) {
    attention.push({
      id: "empty-roles",
      tone: "warning",
      title: `${emptyRoles.length} custom ${emptyRoles.length === 1 ? "role" : "roles"} with no permissions`,
      detail: `${emptyRoles.map(role => role.name).join(", ")} cannot do anything yet. Grant permissions before assigning ${emptyRoles.length === 1 ? "it" : "them"}.`,
      cta: emptyRoles.length === 1 ? `Edit ${emptyRoles[0].name}` : "Review roles",
      action: { tab: "roles", roleId: emptyRoles.length === 1 ? emptyRoles[0].id : undefined },
    });
  }

  const idleRoles = customRoles.filter(role => role.permissionCount > 0 && role.memberCount === 0);
  if (idleRoles.length) {
    attention.push({
      id: "idle-roles",
      tone: "info",
      title: `${idleRoles.length} custom ${idleRoles.length === 1 ? "role is" : "roles are"} not assigned`,
      detail: `${idleRoles.map(role => role.name).join(", ")} ${idleRoles.length === 1 ? "is" : "are"} ready but no employee holds ${idleRoles.length === 1 ? "this role" : "these roles"} yet.`,
      cta: idleRoles.length === 1 ? "Assign an employee" : "Review staff",
      action: { tab: "employees", filter: idleRoles.length === 1 ? { kind: "role", roleId: idleRoles[0].id } : null },
    });
  }

  const deniedMembers = members.filter(member => Object.values(memberOverrides[member.id] || {}).includes("deny"));
  if (deniedMembers.length) {
    attention.push({
      id: "denials",
      tone: "info",
      title: `${deniedMembers.length} ${deniedMembers.length === 1 ? "employee has" : "employees have"} explicit denials`,
      detail: "An explicit denial overrides every permission granted by roles. Clear it to restore inherited access.",
      cta: "Review overrides",
      action: { tab: "employees", filter: { kind: "overrides" } },
    });
  }

  if (expiringInvitations.length) {
    attention.push({
      id: "expiring-invitations",
      tone: "warning",
      title: `${expiringInvitations.length} ${expiringInvitations.length === 1 ? "invitation expires" : "invitations expire"} within 48 hours`,
      detail: expiringInvitations.map(invitation => invitation.email).join(", "),
      cta: "Review invitations",
      action: { tab: "employees" },
    });
  }

  const recentAudit = [...audit]
    .sort((a, b) => new Date(b.created_at || 0) - new Date(a.created_at || 0))
    .slice(0, 4)
    .map(describeAuditEvent);

  return {
    summary: {
      activeMembers,
      suspendedMembers,
      totalMembers: members.length,
      roleCount: roleCards.length,
      assignableRoleCount: roleCards.filter(role => role.kind !== "owner").length,
      customRoleCount: customRoles.length,
      coreRoleCount: roleCards.filter(role => role.kind === "core").length,
      permissionTotal: permissions.length,
      overrideCount: overrideRows.length,
      allowOverrides,
      denyOverrides,
      pendingInvitations: invitations.length,
      expiringInvitations: expiringInvitations.length,
    },
    roles: roleCards,
    categories,
    attention,
    recentAudit,
  };
}
