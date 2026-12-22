"use strict";

// Compatibility gate between routing consumers (acef-state, acef-supervisor, acef-next, acef-process-validator, the
// BMAD hard-wall) and the installed routing library. update-acef-installation keeps a host-modified library, so a
// refreshed consumer can meet an older acef-model-routing.js. This file is new, so it is always installed fresh next
// to whatever library the host kept. When the library is too old for what the run or policy asks, it throws
// ACEF_ROUTING_LIBRARY_STALE; it never drops per-role routing silently.

const path = require("node:path");
const routing = require("./acef-model-routing");
const floorsLibrary = require("./acef-review-floors");
const { REVIEW_ROLES, loadReviewFloors, policyFloorViolations, formatViolations } = floorsLibrary;

const REQUIRED_LIBRARY_VERSION = 3;

function libraryIsCurrent(library = routing) {
  return typeof library.runRoutingSelection === "function"
    && Number(library.ROUTING_LIBRARY_VERSION || 0) >= REQUIRED_LIBRARY_VERSION;
}

function staleLibraryError(reason) {
  const error = new Error(`installed routing library ${path.join(__dirname, "acef-model-routing.js")} predates per-role models `
    + `(needs ROUTING_LIBRARY_VERSION ${REQUIRED_LIBRARY_VERSION}) but ${reason}; restore the ACEF copy and run update-acef-installation`);
  error.code = "ACEF_ROUTING_LIBRARY_STALE";
  return error;
}

function hasEntries(value) {
  return Boolean(value && typeof value === "object" && Object.values(value).some((entry) => entry !== null && entry !== undefined));
}

// Throws when the run carries per-role routing fields and the library cannot honor them.
function requireRunRoutingSupport(activeRun, library = routing) {
  if (libraryIsCurrent(library)) return;
  if (hasEntries(activeRun?.routingRoleModels)) throw staleLibraryError("the active run records routingRoleModels");
  if (hasEntries(activeRun?.routingRoleModelExemptions)) throw staleLibraryError("the active run records routingRoleModelExemptions");
}

// The selection every consumer passes to resolveRoleRuntime / resolveActorRuntime. With a current library this is
// runRoutingSelection(activeRun). With an older one it is the provider string, and only when nothing per-role is in
// play for the selected provider and every review role the older library resolves meets the ACEF floor (checked
// here, since the older library cannot); otherwise it throws.
function routingSelectionFor(policyRecord, activeRun, library = routing, floorsLoader = () => loadReviewFloors().record) {
  if (libraryIsCurrent(library)) return library.runRoutingSelection(activeRun);
  requireRunRoutingSupport(activeRun, library);
  const provider = activeRun?.routingProvider || policyRecord?.activeProvider;
  if (hasEntries(policyRecord?.providers?.[provider]?.roleModels)) {
    throw staleLibraryError(`the routing policy names per-role models for provider ${provider}`);
  }
  let floors;
  try {
    floors = floorsLoader();
  } catch (error) {
    throw staleLibraryError(`the ACEF review floors cannot be read (${error.message})`);
  }
  if (floors.providers?.[provider]) {
    const resolved = { ...policyRecord, providers: { [provider]: { ...policyRecord.providers[provider], roleModels: {} } } };
    for (const role of REVIEW_ROLES) {
      if (!policyRecord.roles?.[role] || typeof library.resolveRoleRuntime !== "function") continue;
      resolved.providers[provider].roleModels[role] = library.resolveRoleRuntime(policyRecord, role, activeRun?.routingProvider || null).model;
    }
    const violations = policyFloorViolations(resolved, { ...floors, providers: { [provider]: floors.providers[provider] } });
    if (violations.length) {
      throw staleLibraryError(`it would resolve review roles below the ACEF floor:\n${formatViolations(violations)}`);
    }
  }
  return activeRun?.routingProvider || null;
}

// The family-alias functions of acef-review-floors.js (2026-12-21), which a host may have kept in an older version. Next
// to an older copy an exact Sonnet or OpenAI id still works and a family alias throws here instead of being guessed. An
// exact Opus pin on Patch Assurance or a Judge fails earlier: the older copy cannot rank it against the opus floor.
function aliasFunction(name, forExactId, library = floorsLibrary) {
  if (typeof library[name] === "function") return library[name];
  return (runtime, model) => {
    if (loadReviewFloors().record.providers?.[runtime.provider]?.familyFloors?.[runtime.model]) {
      const error = new Error(`installed floors library ${path.join(__dirname, "acef-review-floors.js")} predates family aliases `
        + `but the run routes to ${runtime.model}; restore the ACEF copy and run update-acef-installation`);
      error.code = "ACEF_ROUTING_LIBRARY_STALE";
      throw error;
    }
    return forExactId(runtime, model);
  };
}

module.exports = {
  REQUIRED_LIBRARY_VERSION,
  dispatchModelMatches: aliasFunction("dispatchModelMatches", (runtime, model) => model === runtime.model),
  familyFloor: aliasFunction("familyFloor", () => null),
  recordModelArgument: aliasFunction("recordModelArgument", (runtime) => runtime.model),
  recordedModelProblem: aliasFunction("recordedModelProblem", (runtime, model) => (model === runtime.model ? null : `${model || "no model"} is not ${runtime.model}`)),
  libraryIsCurrent,
  requireRunRoutingSupport,
  routingSelectionFor,
};
