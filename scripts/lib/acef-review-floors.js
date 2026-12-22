"use strict";

// Review-role floors (owner decision 2026-10-27, Ram): code-review, patch-assurance, process-judge and
// epic-process-judge never run below the ACEF floor unless an owner exemption is recorded. The floors and the model
// ranks live in an ACEF-owned file (method/model-review-floors-v1.json, installed as .acef/model-review-floors.json and
// reset on every update). They are loaded independently of the routing policy, so neither a host-merged
// .acef/model-routing-policy.json nor a whole-file docs/ai/ACEF_MODEL_ROUTING_POLICY.json override can remove or
// lower them. A host may only add exemptions (providers.<id>.roleModelExemptions in its policy).
//
// This module has no dependency on acef-model-routing.js: the routing library, the compatibility gate
// (acef-routing-selection.js) and the installer preflight all use it, including next to an older routing library.

const fs = require("node:fs");
const path = require("node:path");

const REVIEW_ROLES = Object.freeze(["code-review", "patch-assurance", "process-judge", "epic-process-judge"]);
const FLOORS_SCHEMA = "acef.model-review-floors.v1";
const MODEL_ID = /^[A-Za-z0-9._:/-]+$/;
// An exact id: <prefix>-<major>[-<minor>][-<yyyymmdd>]. A date never reads as a minor version. Versions carry no leading
// zero and the date must exist in the calendar; anything else is not an exact id.
const VERSIONED_ID = /^(.+?)-([1-9]\d?)(?:-(0|[1-9]\d?))?(?:-(\d{4})(\d{2})(\d{2}))?$/;

function floorError(message, details = {}) {
  const error = new Error(message);
  error.code = "ACEF_REVIEW_FLOOR";
  Object.assign(error, details);
  return error;
}

function isCalendarDate(year, month, day) {
  const date = new Date(`${year}-${month}-${day}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(`${year}-${month}-${day}`);
}

function versionedId(model) {
  const match = VERSIONED_ID.exec(String(model || ""));
  if (!match || (match[4] && !isCalendarDate(match[4], match[5], match[6]))) return null;
  return { prefix: match[1], major: Number(match[2]), minor: Number(match[3] || 0) };
}

function olderVersion(left, right) {
  return left.major !== right.major ? left.major < right.major : left.minor < right.minor;
}

// The model family (its alias in modelRank) an exact id counts as: the id has the prefix of that family's oldest
// accepted id and is not older than it (familyFloors, owner decision 2026-12-21).
function familyOf(entry, model) {
  const exact = versionedId(model);
  if (!exact) return null;
  const match = Object.entries(entry?.familyFloors || {}).find(([, oldestId]) => {
    const oldest = versionedId(oldestId);
    return oldest.prefix === exact.prefix && !olderVersion(exact, oldest);
  });
  return match ? match[0] : null;
}

function validateReviewFloors(record) {
  if (!record || typeof record !== "object" || Array.isArray(record)) throw new Error("review floors must be an object");
  if (record.schema !== FLOORS_SCHEMA) throw new Error(`review floors schema must be ${FLOORS_SCHEMA}`);
  if (!record.providers || typeof record.providers !== "object" || Array.isArray(record.providers)) throw new Error("review floors need providers");
  for (const [providerId, entry] of Object.entries(record.providers)) {
    const label = `review floors provider ${providerId}`;
    if (!Array.isArray(entry?.modelRank) || !entry.modelRank.length) throw new Error(`${label} needs a non-empty modelRank, weakest first`);
    const seen = new Set();
    for (const model of entry.modelRank) {
      if (typeof model !== "string" || !MODEL_ID.test(model)) throw new Error(`${label} modelRank has an invalid model id`);
      if (seen.has(model)) throw new Error(`${label} modelRank lists ${model} twice`);
      seen.add(model);
    }
    if (entry.familyFloors !== undefined && (!entry.familyFloors || typeof entry.familyFloors !== "object" || Array.isArray(entry.familyFloors))) {
      throw new Error(`${label} familyFloors must be an object`);
    }
    for (const [family, oldestId] of Object.entries(entry.familyFloors || {})) {
      if (!seen.has(family)) throw new Error(`${label} family ${family} must be a model in its modelRank`);
      if (typeof oldestId !== "string" || !MODEL_ID.test(oldestId) || !versionedId(oldestId)) {
        throw new Error(`${label} family ${family} needs its oldest accepted exact model id`);
      }
    }
    if (!entry.reviewModelFloors || typeof entry.reviewModelFloors !== "object") throw new Error(`${label} needs reviewModelFloors`);
    for (const role of REVIEW_ROLES) {
      const floor = entry.reviewModelFloors[role];
      if (!seen.has(floor)) throw new Error(`${label} floor for ${role} must be a model in its modelRank`);
    }
    for (const role of Object.keys(entry.reviewModelFloors)) {
      if (!REVIEW_ROLES.includes(role)) throw new Error(`${label} names ${role}, which is not a review role`);
    }
  }
  return record;
}

// The library-adjacent copy first (.acef/model-review-floors.json for an installed .acef/bin/lib, the ACEF source file
// for scripts/lib), then the target repo's installed copy.
function floorsCandidates(repoRoot = null, libDir = __dirname) {
  return [
    path.resolve(libDir, "..", "..", "model-review-floors.json"),
    path.resolve(libDir, "..", "..", "method", "model-review-floors-v1.json"),
    ...(repoRoot ? [path.join(path.resolve(repoRoot), ".acef", "model-review-floors.json")] : []),
  ];
}

function loadReviewFloors(repoRoot = null, libDir = __dirname) {
  const floorsPath = floorsCandidates(repoRoot, libDir).find((candidate) => fs.existsSync(candidate));
  if (!floorsPath) {
    const error = new Error("ACEF review floors (model-review-floors.json) are not installed; run update-acef-installation");
    error.code = "ACEF_REVIEW_FLOORS_MISSING";
    throw error;
  }
  return { path: floorsPath, record: validateReviewFloors(JSON.parse(fs.readFileSync(floorsPath, "utf8"))) };
}

// The policy's own model for a role: providers.<id>.roleModels (a string), else models[executionClass].
function policyModel(policyRecord, providerId, role) {
  const mapping = policyRecord?.providers?.[providerId];
  const roleModel = mapping?.roleModels?.[role];
  if (typeof roleModel === "string" && roleModel.trim()) return roleModel;
  return mapping?.models?.[policyRecord?.roles?.[role]?.executionClass];
}

function exemptionLine(file, providerId, role) {
  return `${file ? `${file}: ` : ""}"providers": { "${providerId}": { "roleModelExemptions": { "${role}": "<owner, date, reason>" } } }`;
}

// null when `model` reaches `floor` in the provider's modelRank; otherwise the reason it does not. An exact id of a
// ranked family ranks as that family; two exact ids of one family compare by version.
function rankShortfall(floorsRecord, providerId, model, floor) {
  if (model === floor) return null;
  const entry = floorsRecord.providers[providerId];
  const rank = entry.modelRank;
  const position = (id) => rank.indexOf(rank.includes(id) ? id : familyOf(entry, id));
  if (position(model) === -1) {
    const names = rank.map((id) => (entry.familyFloors?.[id] ? `${id} = ${entry.familyFloors[id]} or newer` : id));
    return `${model} is not in the ACEF modelRank for ${providerId} (${names.join(" < ")})`;
  }
  const sameFamily = position(model) === position(floor) && familyOf(entry, model) && familyOf(entry, floor);
  if (position(model) < position(floor) || (sameFamily && olderVersion(versionedId(model), versionedId(floor)))) {
    return `${model} is below the review floor ${floor}`;
  }
  return null;
}

// The oldest accepted exact id when a resolved runtime names a family alias, else null. A run override that names the
// alias over a policy pin on an exact id of that family (runtime.policyModel) keeps the pin as the oldest accepted id.
function familyFloor(runtime, floorsRecord = loadReviewFloors().record) {
  const entry = floorsRecord.providers?.[runtime.provider];
  const oldest = entry?.familyFloors?.[runtime.model];
  if (!oldest) return null;
  return familyOf(entry, runtime.policyModel) === runtime.model ? runtime.policyModel : oldest;
}

// Dispatch: the resolved model itself, or an exact id of the family it names, not older than familyFloor.
function dispatchModelMatches(runtime, model, floorsRecord = undefined) {
  if (model === runtime.model) return true;
  const floors = floorsRecord || loadReviewFloors().record;
  const oldest = familyFloor(runtime, floors);
  return Boolean(oldest) && familyOf(floors.providers[runtime.provider], model) === runtime.model
    && !olderVersion(versionedId(model), versionedId(oldest));
}

// Records (owner decision 2026-12-21): an actor or review record names the exact model id that ran, never the alias.
// null when `model` may be recorded for the resolved runtime, otherwise the reason it may not.
function recordedModelProblem(runtime, model, floorsRecord = undefined) {
  const floors = floorsRecord || loadReviewFloors().record;
  const oldest = familyFloor(runtime, floors);
  if (oldest && model === runtime.model) {
    return `${model} is a family alias; record the exact model id that ran (${oldest} or newer)`;
  }
  if (dispatchModelMatches(runtime, model, floors)) return null;
  return `${model || "no model"} is not ${oldest ? `an exact ${runtime.model} id (${oldest} or newer)` : runtime.model}`;
}

// The --model value for a printed record command: the resolved id, or a placeholder when only the caller knows it.
function recordModelArgument(runtime) {
  return familyFloor(runtime) ? "<exact-model-id-that-ran>" : runtime.model;
}

// Throws ACEF_REVIEW_FLOOR unless `model` is at or above `floor`; `how` names what chose the model and how to exempt it.
function requireAtLeast(floorsRecord, providerId, role, model, floor, how) {
  const shortfall = rankShortfall(floorsRecord, providerId, model, floor);
  if (shortfall) throw floorError(`${how}: ${role}=${shortfall} on provider ${providerId}`, { role, model, floor, provider: providerId });
}

// Every review role on every provider the floors cover whose policy model is below the floor without a policy
// exemption. `file` labels the policy for messages.
function policyFloorViolations(policyRecord, floorsRecord, file = "") {
  const violations = [];
  for (const [providerId, entry] of Object.entries(floorsRecord.providers)) {
    const mapping = policyRecord?.providers?.[providerId];
    if (!mapping) continue;
    for (const role of REVIEW_ROLES) {
      if (!policyRecord.roles?.[role]) continue;
      if (typeof mapping.roleModelExemptions?.[role] === "string" && mapping.roleModelExemptions[role].trim()) continue;
      const model = policyModel(policyRecord, providerId, role);
      const floor = entry.reviewModelFloors[role];
      const shortfall = typeof model === "string" ? rankShortfall(floorsRecord, providerId, model, floor) : `no model resolves`;
      if (shortfall) violations.push({ file, provider: providerId, role, model: model || null, floor, shortfall, exemption: exemptionLine(file, providerId, role) });
    }
  }
  return violations;
}

// The policy model for one review role must meet its floor (or carry a policy exemption). Non-review roles and
// providers the floors do not cover pass.
function checkPolicyFloor(policyRecord, floorsRecord, providerId, role) {
  if (!REVIEW_ROLES.includes(role) || !floorsRecord.providers[providerId]) return;
  const violation = policyFloorViolations({ ...policyRecord, providers: { [providerId]: policyRecord.providers[providerId] } }, floorsRecord)
    .find((entry) => entry.role === role);
  if (violation) {
    throw floorError(`policy model ${role}=${violation.shortfall} on provider ${providerId}; add ${violation.exemption} if the owner approves`,
      { role, model: violation.model, floor: violation.floor, provider: providerId });
  }
}

function formatViolations(violations) {
  return violations.map((entry) => `- ${entry.file || "policy"} provider ${entry.provider} ${entry.role}: ${entry.shortfall}`
    + ` (floor ${entry.floor}); if Ram approves, add ${entry.exemption}`).join("\n");
}

module.exports = {
  FLOORS_SCHEMA,
  REVIEW_ROLES,
  familyFloor,
  checkPolicyFloor,
  dispatchModelMatches,
  floorError,
  floorsCandidates,
  formatViolations,
  loadReviewFloors,
  policyFloorViolations,
  policyModel,
  rankShortfall,
  recordModelArgument,
  recordedModelProblem,
  requireAtLeast,
  validateReviewFloors,
};
