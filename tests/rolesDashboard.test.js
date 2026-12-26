import test from "node:test";
import assert from "node:assert/strict";

function memoryStorage() {
  const data = new Map();
  return {
    getItem: key => (data.has(key) ? data.get(key) : null),
    setItem: (key, value) => data.set(key, String(value)),
    removeItem: key => data.delete(key),
  };
}
globalThis.localStorage = memoryStorage();

const localRoles = await import("../src/lib/localRoles.js");
const { buildRolesDashboard, describeAuditEvent } = await import("../src/lib/rolesDashboard.js");

test("a fresh local workspace shows full owner coverage, salesperson defaults and no alerts", () => {
  globalThis.localStorage = memoryStorage();
  const snapshot = localRoles.loadLocalRoleSnapshot();
  const model = buildRolesDashboard({ ...snapshot, owner: { name: "Joy Mwangi" } });

  assert.equal(model.summary.activeMembers, 0);
  assert.equal(model.summary.roleCount, 2);
  assert.equal(model.summary.assignableRoleCount, 1);
  assert.equal(model.summary.customRoleCount, 0);
  assert.equal(model.summary.permissionTotal, localRoles.PERMISSION_CATALOGUE.length);

  const owner = model.roles.find(role => role.kind === "owner");
  assert.equal(owner.permissionCount, localRoles.PERMISSION_CATALOGUE.length);
  assert.deepEqual(owner.memberNames, ["Joy Mwangi"]);

  const salesperson = model.roles.find(role => role.name === "Salesperson");
  assert.equal(salesperson.kind, "core");
  assert.equal(salesperson.permissionCount, localRoles.SALESPERSON_DEFAULT_PERMISSIONS.length);

  const salesCategory = model.categories.find(category => category.title === "Sales");
  assert.equal(salesCategory.counts[owner.id], salesCategory.total);
  const expectedSales = salesCategory.counts[salesperson.id];
  const salespersonSales = localRoles.PERMISSION_CATALOGUE
    .filter(permission => permission.category === "Sales")
    .filter(permission => localRoles.SALESPERSON_DEFAULT_PERMISSIONS.includes(permission.permission_key)).length;
  assert.equal(expectedSales, salespersonSales);

  assert.deepEqual(model.attention, []);
  assert.deepEqual(model.recentAudit, []);
});

test("the dashboard summarises roles, staff and overrides and flags access gaps", () => {
  globalThis.localStorage = memoryStorage();
  const cashierId = localRoles.createLocalRole("Cashier");
  localRoles.setLocalRolePermissions(cashierId, ["sales.create", "sales.read_own"]);
  const stockId = localRoles.createLocalRole("Stock keeper");
  const salespersonId = localRoles.loadLocalRoleSnapshot().roles.find(role => role.name === "Salesperson").id;

  const aminaId = localRoles.addLocalMember("Amina Wanjiru", [cashierId, salespersonId]);
  const brianId = localRoles.addLocalMember("Brian Otieno", [stockId]);
  localRoles.setLocalMemberStatus(brianId, "suspended");
  localRoles.setLocalMemberPermission(aminaId, "reports.read", "allow");
  localRoles.setLocalMemberPermission(aminaId, "sales.read_all", "deny");

  const snapshot = localRoles.loadLocalRoleSnapshot();
  const model = buildRolesDashboard({ ...snapshot, owner: { name: "Joy Mwangi" } });

  assert.equal(model.summary.activeMembers, 1);
  assert.equal(model.summary.suspendedMembers, 1);
  assert.equal(model.summary.totalMembers, 2);
  assert.equal(model.summary.customRoleCount, 2);
  assert.equal(model.summary.overrideCount, 2);
  assert.equal(model.summary.allowOverrides, 1);
  assert.equal(model.summary.denyOverrides, 1);

  const cashier = model.roles.find(role => role.id === cashierId);
  assert.equal(cashier.kind, "custom");
  assert.equal(cashier.permissionCount, 2);
  assert.equal(cashier.memberCount, 1);
  assert.deepEqual(cashier.memberNames, ["Amina Wanjiru"]);

  const ids = model.attention.map(item => item.id);
  assert.ok(ids.includes("suspended"));
  assert.ok(ids.includes("empty-roles"));
  assert.ok(ids.includes("denials"));
  assert.equal(model.attention.find(item => item.id === "empty-roles").action.roleId, stockId);
  assert.equal(model.attention.find(item => item.id === "suspended").action.filter.status, "suspended");

  const sales = model.categories.find(category => category.title === "Sales");
  assert.equal(sales.counts[cashierId], 2);
  assert.equal(sales.counts[model.roles.find(role => role.kind === "owner").id], sales.total);

  assert.equal(model.recentAudit[0].label, "Permission override changed");
  assert.ok(model.recentAudit.some(event => event.label === "Employee status changed"));
});

test("expiring invitations are flagged and audit events are described", () => {
  const now = Date.parse("2026-12-26T12:00:00Z");
  const snapshot = {
    roles: [{ id: "r1", name: "Salesperson", is_core: true }],
    permissions: [
      { id: "p1", permission_key: "sales.create", category: "Sales" },
      { id: "p2", permission_key: "reports.read", category: "Reports" },
    ],
    rolePermissions: [{ role_id: "r1", permission_id: "p1" }],
    members: [],
    memberOverrides: {},
    invitations: [
      { id: "i1", email: "amina@example.com", role_name: "Salesperson", expires_at: "2026-12-27T10:00:00Z" },
      { id: "i2", email: "brian@example.com", role_name: "Salesperson", expires_at: "2027-01-02T10:00:00Z" },
    ],
    audit: [{
      id: "a1",
      action: "role.permissions_changed",
      metadata: { name: "Cashier", added: ["sales.create"], removed: [] },
      created_at: "2026-12-26T09:00:00Z",
      actorName: "Joy",
    }],
  };

  const model = buildRolesDashboard(snapshot, { now });
  assert.equal(model.summary.pendingInvitations, 2);
  assert.equal(model.summary.expiringInvitations, 1);
  const expiring = model.attention.find(item => item.id === "expiring-invitations");
  assert.match(expiring.detail, /amina@example\.com/);
  assert.doesNotMatch(expiring.detail, /brian@example\.com/);
  assert.equal(model.recentAudit[0].label, "Role permissions updated");
  assert.equal(model.recentAudit[0].detail, "Cashier · +1 added");
  assert.equal(model.recentAudit[0].actor, "Joy");

  assert.deepEqual(
    describeAuditEvent({ id: "x", action: "member.status_changed", metadata: { name: "Brian", status: "suspended" } }),
    { id: "x", action: "member.status_changed", label: "Employee status changed", detail: "Brian · now suspended", actor: "Workspace system", createdAt: undefined }
  );
});
