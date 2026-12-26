import test from "node:test";
import assert from "node:assert/strict";
import { defaultScreen, employeeScreens, hasPermission, normalizeAccess, roleLabel, screenLabel } from "../src/lib/access.js";

const salesperson = normalizeAccess({
  isOwner: false,
  status: "active",
  roleNames: ["Salesperson"],
  permissions: [
    "entries.create", "entries.read_own", "forms.submit", "inventory.read",
    "payments.create", "products.read", "sales.create", "sales.read_own",
  ],
});

test("Salesperson lands on the Sales Counter and sees only their work", () => {
  assert.equal(defaultScreen(salesperson), "Inventory");
  assert.equal(screenLabel("Inventory", salesperson), "Sales Counter");
  assert.deepEqual(employeeScreens(salesperson).map(screen => screen.name), ["Inventory", "Entries", "Forms"]);
  assert.equal(roleLabel(salesperson), "Salesperson");
  assert.equal(hasPermission(salesperson, "reports.revenue.read"), false);
  assert.equal(hasPermission(salesperson, "sales.create"), true);
});

test("Custom roles unlock exactly the screens their permissions allow", () => {
  const cashier = normalizeAccess({
    isOwner: false,
    status: "active",
    roleNames: ["Cashier"],
    permissions: ["sales.create", "products.read"],
  });
  assert.deepEqual(employeeScreens(cashier).map(screen => screen.name), ["Inventory"]);
  assert.equal(defaultScreen(cashier), "Inventory");

  const accountant = normalizeAccess({
    isOwner: false,
    status: "active",
    roleNames: ["Accountant", "Stock Clerk"],
    permissions: ["reports.revenue.read", "reports.costs.read", "entries.read_all"],
  });
  assert.deepEqual(employeeScreens(accountant).map(screen => screen.name), ["Entries", "Reports", "Overview"]);
  assert.equal(defaultScreen(accountant), "Entries");
  assert.equal(roleLabel(accountant), "Accountant + Stock Clerk");
});

test("Owner access resolves every screen regardless of stored permission keys", () => {
  const owner = normalizeAccess({ isOwner: true, status: "active", roleNames: ["Owner"], permissions: [] });
  assert.equal(defaultScreen(owner), "Overview");
  assert.equal(hasPermission(owner, "settings.manage"), true);
  assert.equal(screenLabel("Inventory", owner), "Inventory");
  assert.equal(roleLabel(owner), "Owner");
});

test("Members with no actionable permission get no screens", () => {
  const empty = normalizeAccess({ isOwner: false, status: "active", roleNames: ["Trainee"], permissions: [] });
  assert.deepEqual(employeeScreens(empty), []);
  assert.equal(defaultScreen(empty), "");
});
