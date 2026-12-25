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

const roles = await import("../src/lib/localRoles.js");

test("a fresh local workspace starts with the core roles and default Salesperson permissions", () => {
  globalThis.localStorage = memoryStorage();
  const snapshot = roles.loadLocalRoleSnapshot();
  assert.deepEqual(snapshot.roles.map(role => role.name), ["Owner", "Salesperson"]);
  const owner = snapshot.roles.find(role => role.name === "Owner");
  assert.equal(owner.is_owner, true);
  const ownerKeys = snapshot.rolePermissions.filter(link => link.role_id === owner.id).map(link => link.permission_id);
  assert.equal(ownerKeys.length, roles.PERMISSION_CATALOGUE.length);
  const salesperson = snapshot.roles.find(role => role.name === "Salesperson");
  const salesKeys = snapshot.rolePermissions.filter(link => link.role_id === salesperson.id).map(link => link.permission_id).sort();
  assert.deepEqual(salesKeys, [...roles.SALESPERSON_DEFAULT_PERMISSIONS].sort());
});

test("custom roles reject reserved and duplicate names, and core roles cannot be renamed or archived", () => {
  globalThis.localStorage = memoryStorage();
  assert.throws(() => roles.createLocalRole("Owner"), /reserved/);
  assert.throws(() => roles.createLocalRole("developer"), /reserved/);
  assert.throws(() => roles.createLocalRole("salesperson"), /reserved/);
  assert.throws(() => roles.createLocalRole("X"), /between 2 and 60/);
  const cashierId = roles.createLocalRole("Cashier");
  assert.throws(() => roles.createLocalRole("cashier"), /already exists/);
  const salesperson = roles.loadLocalRoleSnapshot().roles.find(role => role.name === "Salesperson");
  assert.throws(() => roles.renameLocalRole(salesperson.id, "Teller"), /protected/);
  assert.throws(() => roles.archiveLocalRole(salesperson.id), /protected/);
  roles.renameLocalRole(cashierId, "Front desk");
  assert.ok(roles.loadLocalRoleSnapshot().roles.some(role => role.id === cashierId && role.name === "Front desk"));
});

test("role permissions are stored, ownership is always full, and a role in use cannot be archived", () => {
  globalThis.localStorage = memoryStorage();
  const cashierId = roles.createLocalRole("Cashier");
  roles.setLocalRolePermissions(cashierId, ["sales.create", "sales.read_own", "not.a.real.permission"]);
  let snapshot = roles.loadLocalRoleSnapshot();
  let keys = snapshot.rolePermissions.filter(link => link.role_id === cashierId).map(link => link.permission_id).sort();
  assert.deepEqual(keys, ["sales.create", "sales.read_own"]);

  const memberId = roles.addLocalMember("Amina Wanjiru", [cashierId]);
  assert.throws(() => roles.archiveLocalRole(cashierId), /Reassign this role/);
  roles.assignLocalMemberRoles(memberId, [cashierId, snapshot.roles.find(role => role.name === "Salesperson").id]);
  assert.throws(() => roles.assignLocalMemberRoles(memberId, []), /at least one role/);

  snapshot = roles.loadLocalRoleSnapshot();
  const member = snapshot.members.find(item => item.id === memberId);
  assert.equal(member.roleIds.length, 2);
  assert.equal(member.status, "active");

  roles.setLocalMemberPermission(memberId, "sales.read_all", "deny");
  roles.setLocalMemberPermission(memberId, "reports.read", "allow");
  snapshot = roles.loadLocalRoleSnapshot();
  assert.deepEqual(snapshot.memberOverrides[memberId], { "sales.read_all": "deny", "reports.read": "allow" });
  roles.setLocalMemberPermission(memberId, "sales.read_all", "inherit");
  assert.deepEqual(roles.loadLocalRoleSnapshot().memberOverrides[memberId], { "reports.read": "allow" });

  roles.setLocalMemberStatus(memberId, "suspended");
  assert.equal(roles.loadLocalRoleSnapshot().members.find(item => item.id === memberId).status, "suspended");

  roles.removeLocalMember(memberId);
  roles.archiveLocalRole(cashierId);
  snapshot = roles.loadLocalRoleSnapshot();
  assert.ok(!snapshot.roles.some(role => role.id === cashierId));
  assert.ok(snapshot.audit.length >= 6);
  assert.equal(snapshot.audit[0].action, "role.archived");
});

test("duplicating Owner creates an editable custom role with the full permission set", () => {
  globalThis.localStorage = memoryStorage();
  const snapshot = roles.loadLocalRoleSnapshot();
  const owner = snapshot.roles.find(role => role.is_owner);
  const copyId = roles.duplicateLocalRole(owner.id, "Business partner");
  const copy = roles.loadLocalRoleSnapshot().roles.find(role => role.id === copyId);
  assert.equal(copy.is_core, false);
  const spawned = roles.loadLocalRoleSnapshot();
  const copyKeys = spawned.rolePermissions.filter(link => link.role_id === copyId);
  assert.equal(copyKeys.length, roles.PERMISSION_CATALOGUE.length);
});
