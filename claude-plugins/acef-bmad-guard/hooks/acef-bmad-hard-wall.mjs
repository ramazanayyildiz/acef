#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const require = createRequire(import.meta.url);
const hookDir = path.dirname(fileURLToPath(import.meta.url));

function readStdin() {
  return new Promise((resolve) => {
    let data = "";
    process.stdin.setEncoding("utf8");
    process.stdin.on("data", (chunk) => {
      data += chunk;
    });
    process.stdin.on("end", () => resolve(data));
  });
}

function resolvePath(value, base) {
  if (!value || typeof value !== "string") return "";
  const home = process.env.HOME || "";
  const expanded = value.replace(/^~(?=\/|$)/, home);
  return path.resolve(path.isAbsolute(expanded) ? expanded : path.join(base || process.cwd(), expanded));
}

function exists(filePath) {
  try {
    return fs.existsSync(filePath);
  } catch {
    return false;
  }
}

function runAuthorization(repoRoot, options = {}) {
  const candidates = [
    path.join(repoRoot, ".acef", "bin", "lib", "acef-run-authorization.js"),
    path.resolve(hookDir, "../../../scripts/lib/acef-run-authorization.js"),
  ];
  const libraryPath = candidates.find(exists);
  if (!libraryPath) {
    return {
      ok: false,
      mode: "typed",
      blockers: ["ACEF run authorization library is not installed"],
    };
  }
  try {
    const { inspectRunAuthorization } = require(libraryPath);
    return inspectRunAuthorization(repoRoot, {
      allowDirect: true,
      requireWorkerScope: options.requireWorkerScope === true,
      requireScopeRunId: options.requireScopeRunId === true,
    });
  } catch (error) {
    return {
      ok: false,
      mode: "typed",
      blockers: [`ACEF run authorization failed: ${error.message}`],
    };
  }
}

function loadModelRouting(repoRoot) {
  const candidates = [
    path.join(repoRoot, ".acef", "bin", "lib", "acef-model-routing.js"),
    path.resolve(hookDir, "../../../scripts/lib/acef-model-routing.js"),
  ];
  const libraryPath = candidates.find(exists);
  if (!libraryPath) throw new Error("ACEF model routing library is not installed");
  const library = require(libraryPath);
  const policy = library.loadModelRoutingPolicy(repoRoot).record;
  const selectionPath = path.join(path.dirname(libraryPath), "acef-routing-selection.js");
  if (!exists(selectionPath)) throw new Error(`ACEF routing compatibility gate ${selectionPath} is not installed; run update-acef-installation`);
  const { routingSelectionFor } = require(selectionPath);
  // An installed floors library from before family aliases (2026-12-21) has no matcher; its policy names exact ids.
  const floorsPath = path.join(path.dirname(libraryPath), "acef-review-floors.js");
  const floorsLibrary = exists(floorsPath) ? require(floorsPath) : {};
  return {
    policy,
    resolveActorRuntime: library.resolveActorRuntime,
    routingSelectionFor,
    dispatchModelMatches: floorsLibrary.dispatchModelMatches || ((expected, model) => model === expected.model),
    modelIdSource: library.MODEL_ID_SOURCE || "[A-Za-z0-9._-]+",
  };
}

function readActiveRunRecord(repoRoot) {
  const filePath = path.join(repoRoot, "docs", "ai", "ACEF_ACTIVE_RUN.json");
  try {
    return exists(filePath) ? JSON.parse(fs.readFileSync(filePath, "utf8")) : null;
  } catch {
    return null;
  }
}

function under(filePath, dirPath) {
  const rel = path.relative(dirPath, filePath);
  return rel === "" || (!!rel && !rel.startsWith("..") && !path.isAbsolute(rel));
}

function ancestors(startPath) {
  const dirs = [];
  let current = fs.existsSync(startPath) && fs.statSync(startPath).isDirectory()
    ? startPath
    : path.dirname(startPath);

  while (current && current !== path.dirname(current)) {
    dirs.push(current);
    current = path.dirname(current);
  }
  dirs.push(current);
  return dirs;
}

function hasLaneMarker(dirPath) {
  return [
    ".acef-lane",
    ".acef-lightweight-lane",
    ".acef-bmad-lane",
    path.join("docs", "ai", "ACEF_ACTIVE_RUN.json"),
    path.join("docs", "ai", "ACEF_LIGHTWEIGHT_RUN.json"),
    path.join("docs", "ai", "ACEF_DIRECT_RUN.json"),
  ].some((name) => exists(path.join(dirPath, name)));
}

// The marker selects this Git boundary, never a stored or redirected filesystem path.
// Keep this self-contained: hooks are also installed as standalone files.
function canonicalRootMarker(dirPath) {
  const marker = path.join(dirPath, ".acef", "CANONICAL_ROOT");
  let stat;
  try { stat = fs.lstatSync(marker); }
  catch (error) {
    if (error.code === "ENOENT") return false;
    throw new Error(`ACEF canonical root: cannot read ${marker}: ${error.message}`);
  }
  try {
    if (!stat.isFile() || stat.isSymbolicLink()) throw new Error("marker must be a regular file");
    if (fs.lstatSync(path.dirname(marker)).isSymbolicLink()) throw new Error(".acef must not redirect to another directory");
    const record = JSON.parse(fs.readFileSync(marker, "utf8"));
    if (!record || Array.isArray(record) || record.schema !== "acef.canonical-root.v1"
      || Object.keys(record).some((key) => !["schema", "note"].includes(key))
      || (record.note !== undefined && typeof record.note !== "string")) {
      throw new Error("expected acef.canonical-root.v1 with no target path");
    }
    return true;
  } catch (error) {
    throw new Error(`ACEF canonical root: invalid ${marker}: ${error.message}`);
  }
}

function discoverRoot(candidate, home, matches) {
  const dirs = ancestors(candidate);
  const boundaryIndex = dirs.findIndex((dir) => fs.existsSync(path.join(dir, ".git")));
  const boundary = boundaryIndex >= 0 ? dirs[boundaryIndex] : "";
  if (boundary && boundary !== home && canonicalRootMarker(boundary)) {
    return matches(boundary) ? boundary : "";
  }
  for (const [index, dir] of dirs.entries()) {
    if (dir === home) continue;
    // Do not enter another canonical repository through an independent nested Git boundary.
    // Unmarked legacy installations retain their existing first-match behavior.
    if (boundaryIndex >= 0 && index > boundaryIndex
      && fs.existsSync(path.join(dir, ".acef", "CANONICAL_ROOT"))) return "";
    if (matches(dir)) return dir;
  }
  return "";
}

function findActiveRoot(paths, includeProjectFallback = true) {
  const home = process.env.HOME ? path.resolve(process.env.HOME) : "";
  for (const candidate of paths.filter(Boolean)) {
    const root = discoverRoot(candidate, home, hasLaneMarker);
    if (root) return root;
  }
  const projectDir = process.env.CLAUDE_PROJECT_DIR || process.env.CODEX_PROJECT_DIR || process.env.OPENCODE_PROJECT_DIR;
  if (includeProjectFallback && projectDir) {
    return discoverRoot(resolvePath(projectDir), home, (dir) => exists(path.join(dir, ".acef-bmad-hard-wall")));
  }
  return "";
}

function findInstalledRoot(paths) {
  const home = process.env.HOME ? path.resolve(process.env.HOME) : "";
  const installed = (dir) => exists(path.join(dir, ".acef", "hooks", "acef-bmad-hard-wall.mjs"))
    || exists(path.join(dir, ".acef", "bin", "acef-native-test"));
  for (const candidate of paths.filter(Boolean)) {
    const root = discoverRoot(candidate, home, installed);
    if (root) return root;
  }
  return "";
}

function actionableLane(repoRoot) {
  const records = [
    path.join(repoRoot, "docs", "ai", "ACEF_ACTIVE_RUN.json"),
    path.join(repoRoot, "docs", "ai", "ACEF_LIGHTWEIGHT_RUN.json"),
    path.join(repoRoot, "docs", "ai", "ACEF_DIRECT_RUN.json"),
  ];
  for (const filePath of records) {
    if (!exists(filePath)) continue;
    try {
      const record = JSON.parse(fs.readFileSync(filePath, "utf8"));
      if (record.status === "active") return true;
    } catch {
      return true;
    }
  }
  return [".acef-lane", ".acef-lightweight-lane", ".acef-bmad-lane"]
    .some((name) => exists(path.join(repoRoot, name)));
}

function isWorker(payload) {
  const agentId = (payload && (payload.agent_id || payload.agentId)) || "";
  const agentType = (payload && (payload.agent_type || payload.agentType)) || "";

  if (agentId || agentType) {
    const identity = `${agentId} ${agentType}`;
    if (/(^|[\s_@-])(conductor|dispatcher|orchestrator|coordinator|main-agent|main)([\s_@-]|$)/i.test(identity)) {
      return false;
    }
    return true;
  }

  const values = [
    process.env.ACEF_BMAD_WORKER,
    process.env.ACEF_ROLE,
    process.env.ACEF_WORKER_ID,
    process.env.CLAUDE_AGENT_NAME,
    process.env.CLAUDE_SUBAGENT_NAME,
    process.env.OPENCODE_AGENT_NAME,
    process.env.AGENT_NAME,
  ].filter(Boolean).join(" ");

  if (/(^|[\s_-])(conductor|dispatcher|orchestrator|coordinator|main-agent|main)([\s_-]|$)/i.test(values)) {
    return false;
  }

  // ACEF_WORKER_ID is an explicit, conductor-set worker binding (env only — never a
  // worker-writable file). It restores per-actor enforcement when the harness does not
  // propagate a persona env var. It cannot widen authority: guarded writes still require
  // a matching conductor-written scope.workerId (see scopeAppliesToWorker), so a forged
  // ACEF_WORKER_ID that does not match the active scope is denied.
  if ((process.env.ACEF_WORKER_ID || "").trim()) return true;

  return /(^|\s)(1|true)(\s|$)/i.test(process.env.ACEF_BMAD_WORKER || "")
    || /(^|[\s_-])(bmad-agent-(pm|ux-designer|architect|dev|tester|qa|reviewer)|pm-worker|planner|ux-worker|architect-worker|test-author|tester|developer|dev-story|implementing-actor|code-reviewer|reviewer|judge|verify-patch|test-reviewer|process-judge|documentation-maintainer)([\s_-]|$)/i.test(values);
}

function allow(systemMessage) {
  const payload = {
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "allow"
    }
  };
  if (systemMessage) payload.systemMessage = systemMessage;
  process.stdout.write(JSON.stringify(payload));
}

function deny(reason) {
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny"
    },
    systemMessage: reason
  }));
}

function toolFilePath(input, cwd) {
  const value = input.file_path || input.filePath || input.path || input.notebook_path || "";
  return value ? resolvePath(value, cwd) : "";
}

function inputText(input) {
  if (!input) return "";
  if (typeof input === "string") return input;
  if (typeof input !== "object") return "";
  return [
    input.patch,
    input.patchText,
    input.diff,
    input.content,
    input.text,
    input.input,
    input.command,
    input.cmd,
  ].filter((value) => typeof value === "string").join("\n");
}

function patchTouchedPaths(input, cwd) {
  const text = inputText(input);
  if (!text) return [];

  const paths = new Set();
  const patterns = [
    /^\*\*\* (?:Add|Update|Delete) File:\s+(.+?)\s*$/gm,
    /^diff --git a\/(.+?) b\/(.+?)$/gm,
    /^\+\+\+ b\/(.+?)$/gm,
    /^--- a\/(.+?)$/gm,
  ];

  for (const pattern of patterns) {
    for (const match of text.matchAll(pattern)) {
      for (let index = 1; index < match.length; index += 1) {
        const value = String(match[index] || "").trim();
        if (value && value !== "/dev/null") paths.add(resolvePath(value, cwd));
      }
    }
  }

  return [...paths];
}

function isShellTool(toolName) {
  return /^(Bash|Shell|shell|local_shell|shell_command|exec_command|functions\.exec_command)$/i.test(toolName || "");
}

function isWriteTool(toolName) {
  return /^(Write|Edit|MultiEdit|NotebookEdit|write|edit|multi_edit|notebook_edit)$/i.test(toolName || "");
}

function isReadOrWriteTool(toolName) {
  return /^(Read|Write|Edit|MultiEdit|NotebookEdit|read|write|edit|multi_edit|notebook_edit)$/i.test(toolName || "");
}

function shellCommand(input) {
  if (!input) return "";
  if (typeof input === "string") return input;
  return input.command || input.cmd || input.script || "";
}

function restrictedPath(filePath, repoRoot) {
  if (!filePath || !repoRoot || !under(filePath, repoRoot)) return false;

  const rel = path.relative(repoRoot, filePath);
  if (/^node_modules\//.test(rel)) return false;
  if (/^\.bmad(\/|$)/.test(rel)) return false;
  if (/^\.bmad-core(\/|$)/.test(rel)) return false;
  if (/^_bmad(\/|$)/.test(rel)) return false;
  if (/^\.claude\/skills\/bmad-[^/]+(\/|$)/.test(rel)) return false;
  if (/^docs\/ai\/ACEF_[A-Za-z0-9_-]+_DISPATCH\.md$/.test(rel)) return false;

  return [
    /^_bmad-output(\/|$)/,
    /^docs\/ai(\/|$)/,
    /^docs\/prd\.md$/,
    /^docs\/architecture\.md$/,
    /^docs\/stories(\/|$)/,
    /^app(\/|$)/,
    /^src(\/|$)/,
    /^modules(\/|$)/,
    /^shared(\/|$)/,
    /^lib(\/|$)/,
    /^components(\/|$)/,
    /^hooks(\/|$)/,
    /^services(\/|$)/,
    /^stores(\/|$)/,
    /^utils(\/|$)/,
    /^constants(\/|$)/,
    /^types(\/|$)/,
    /(^|\/)(__tests__|tests?)(\/|$)/,
    /(^|\/)(package\.json|yarn\.lock|package-lock\.json|pnpm-lock\.yaml|bun\.lockb|jest\.config\.[jt]s|babel\.config\.[jt]s|tsconfig\.json|app\.config\.ts)$/,
  ].some((rx) => rx.test(rel));
}

function runControlPath(filePath, repoRoot) {
  if (!filePath || !repoRoot || !under(filePath, repoRoot)) return false;
  const rel = path.relative(repoRoot, filePath);
  return /^docs\/ai\/ACEF_ACTIVE_LEDGER$/.test(rel)
    || /^docs\/ai\/ACEF_PREFLIGHT\.md$/.test(rel)
    || /^docs\/ai\/ACEF_CURRENT_CONTEXT\.md$/.test(rel)
    || /^docs\/ai\/ACEF_[A-Za-z0-9_-]+_DELIVERY_AUDIT\.md$/.test(rel);
}

function ledgerPath(filePath, repoRoot) {
  if (!filePath || !repoRoot || !under(filePath, repoRoot)) return false;
  const rel = path.relative(repoRoot, filePath);
  return /^docs\/ai\/ACEF_ACTIVE_LEDGER$/.test(rel)
    || /^docs\/ai\/ACEF_PREFLIGHT\.md$/.test(rel)
    || /^docs\/ai\/ACEF_[A-Za-z0-9_-]+_DELIVERY_AUDIT\.md$/.test(rel)
    || /^docs\/ai\/ACEF_.*\.md$/.test(rel);
}

function implementationPath(filePath, repoRoot) {
  if (!filePath || !repoRoot || !under(filePath, repoRoot)) return false;
  const rel = path.relative(repoRoot, filePath);
  return [
    /^app(\/|$)/,
    /^src(\/|$)/,
    /^modules(\/|$)/,
    /^shared(\/|$)/,
    /^lib(\/|$)/,
    /^components(\/|$)/,
    /^hooks(\/|$)/,
    /^services(\/|$)/,
    /^stores(\/|$)/,
    /^utils(\/|$)/,
    /^constants(\/|$)/,
    /^types(\/|$)/,
    /(^|\/)(__tests__|tests?)(\/|$)/,
    /(^|\/)(package\.json|yarn\.lock|package-lock\.json|pnpm-lock\.yaml|bun\.lockb|jest\.config\.[jt]s|babel\.config\.[jt]s|tsconfig\.json|app\.config\.ts)$/,
  ].some((rx) => rx.test(rel));
}

function bashIsRestricted(command, cwd, repoRoot) {
  if (!command || !repoRoot || !cwd || !under(cwd, repoRoot)) return false;

  return /\b(yarn\s+(add|install)|npm\s+(install|i)|pnpm\s+(add|install)|expo\s+install|bun\s+add)\b/i.test(command)
    || /(>|>>)\s*(app|src|modules|shared|lib|components|hooks|services|stores|utils|constants|types|_bmad-output|docs\/ai|docs\/prd\.md|docs\/architecture\.md)/.test(command)
    || /\b(touch|mkdir|cp|mv|rm)\b.*\b(app|src|modules|shared|lib|_bmad-output|docs\/ai|docs\/prd\.md|docs\/architecture\.md)\b/.test(command);
}

function bashTouchesImplementation(command, cwd, repoRoot) {
  if (!command || !repoRoot || !cwd || !under(cwd, repoRoot)) return false;

  return /\b(yarn\s+(add|install)|npm\s+(install|i)|pnpm\s+(add|install)|expo\s+install|bun\s+add)\b/i.test(command)
    || /(>|>>)\s*(app|src|modules|shared|lib|components|hooks|services|stores|utils|constants|types)/.test(command)
    || /\b(touch|mkdir|cp|mv|rm)\b.*\b(app|src|modules|shared|lib|components|hooks|services|stores|utils|constants|types)\b/.test(command);
}

function bashTouchesLedger(command, cwd, repoRoot) {
  if (!command || !repoRoot || !cwd || !under(cwd, repoRoot)) return false;
  return /(>|>>)\s*docs\/ai\/ACEF_/.test(command)
    || /\b(touch|mkdir|cp|mv|rm)\b.*\bdocs\/ai\/ACEF_/.test(command);
}

function bashIsCommit(command) {
  return /\bgit\s+commit\b/i.test(command || "");
}

function bashSpawnsAgent(command) {
  return /\b(claude|codex)\b.*\b(agent|subagent|task)\b/i.test(command || "")
    || /\b(spawn|dispatch|launch)\b.*\b(agent|subagent|worker)\b/i.test(command || "");
}

function structuredSpawnTool(toolName) {
  return /(?:^|\.)(?:Task|Agent|spawn_agent)$/i.test(toolName || "");
}

// Shell dispatches carry the model as a flag; the id grammar comes from the routing library (MODEL_ID_SOURCE) so a
// model the policy accepts can be read back here. The narrow fallback only serves an older library.
function spawnRuntime(toolName, input, command, modelIdSource = "[A-Za-z0-9._-]+") {
  if (structuredSpawnTool(toolName)) {
    return {
      model: String(input?.model || "").trim(),
      effort: String(input?.reasoning_effort || input?.reasoningEffort || input?.effort || input?.thinking || "").trim(),
    };
  }
  const model = String(command || "").match(new RegExp(`(?:^|\\s)(?:--model|-m)\\s+(${modelIdSource})|(?:^|\\s)model=(${modelIdSource})`, "i"));
  const effort = String(command || "").match(/(?:^|\s)--(?:reasoning-effort|effort)\s+([A-Za-z0-9._-]+)|(?:^|\s)(?:reasoning_effort|effort)=([A-Za-z0-9._-]+)/i);
  return {
    model: String(model?.[1] || model?.[2] || "").trim(),
    effort: String(effort?.[1] || effort?.[2] || "").trim(),
  };
}

function admittedModelRoutingRestricted(repoRoot, payload, toolName, input, command) {
  if (isWorker(payload)) return "";
  if (!structuredSpawnTool(toolName) && !(isShellTool(toolName) && bashSpawnsAgent(command))) return "";
  const activeRun = readActiveRunRecord(repoRoot);
  if (!activeRun || activeRun.status !== "active" || activeRun.modelRoutingContract !== "admitted-role-routing-v1") return "";
  try {
    const { policy, resolveActorRuntime, routingSelectionFor, dispatchModelMatches, modelIdSource } = loadModelRouting(repoRoot);
    // The library resolves the per-role model (run override, policy roleModels, class) and enforces review floors;
    // the compatibility gate throws instead of dropping per-role routing when the installed library is older.
    const expected = resolveActorRuntime(policy, activeRun.workerRole || "", activeRun.activePhase || "", routingSelectionFor(policy, activeRun));
    const actual = spawnRuntime(toolName, input, command, modelIdSource);
    if (!dispatchModelMatches(expected, actual.model) || actual.effort !== expected.reasoningEffort) {
      return `ACEF model routing: ${activeRun.workflowId} ${expected.role} dispatch must set model=${expected.model} and reasoning_effort=${expected.reasoningEffort}; received model=${actual.model || "inherited/unspecified"} reasoning_effort=${actual.effort || "inherited/unspecified"}.`;
    }
  } catch (error) {
    return `ACEF model routing: cannot authorize admitted worker dispatch: ${error.message}`;
  }
  return "";
}

function parseTargetEpicNumber(command) {
  const explicit = process.env.ACEF_TARGET_EPIC || process.env.ACEF_EPIC_NUMBER || process.env.BMAD_EPIC_NUMBER || "";
  if (/^\d+$/.test(explicit)) return Number(explicit);

  const patterns = [
    /(?:--epic(?:=|\s+)|\bepic[\s_-]*)(\d+)/i,
    /\bE(\d+)[-.]\d+\b/i,
    /\bGIFT-(\d+)[-.]\d+\b/i,
    /\bstory\s+(\d+)[-.]\d+\b/i,
  ];

  for (const pattern of patterns) {
    const match = command.match(pattern);
    if (match) return Number(match[1]);
  }

  return 0;
}

function parseEpicNumberFromStory(value) {
  const text = String(value || "");
  const patterns = [
    /\b(?:Epic|E)\s*[-_ ]?(\d+)\b/i,
    /\b(?:Story\s*)?(\d+)[-.]\d+\b/i,
  ];

  for (const pattern of patterns) {
    const match = text.match(pattern);
    if (match) return Number(match[1]);
  }

  return 0;
}

function fileContainsPass(filePath, epicNumber) {
  try {
    if (!fs.statSync(filePath).isFile()) return false;
    const text = fs.readFileSync(filePath, "utf8");
    const hasEpic = new RegExp(`Epic\\s+${epicNumber}\\s+Process\\s+Judge`, "i").test(text)
      || new RegExp(`epic[-_ ]${epicNumber}[-_ ]process[-_ ]judge`, "i").test(filePath);
    const hasPass = /\b(Verdict|Status)\s*:\s*PASS\b/i.test(text)
      || /\|\s*Epic\s+\d+\s+Process\s+Judge\s*\|[^|\n]*\|\s*PASS\b/i.test(text);
    return hasEpic && hasPass;
  } catch {
    return false;
  }
}

function epicGatePassed(repoRoot, epicNumber) {
  const candidates = [
    path.join(repoRoot, "docs", "ai", `ACEF_EPIC_${epicNumber}_PROCESS_JUDGE_PASS.md`),
    path.join(repoRoot, "docs", "ai", `ACEF_EPIC_${epicNumber}_PROCESS_JUDGE.md`),
    path.join(repoRoot, "docs", "ai", `epic-${epicNumber}-process-judge.md`),
    path.join(repoRoot, "_bmad-output", `epic-${epicNumber}-process-judge.md`),
  ];

  if (candidates.some((candidate) => fileContainsPass(candidate, epicNumber))) return true;

  const dirs = [
    path.join(repoRoot, "docs", "ai"),
    path.join(repoRoot, "_bmad-output"),
    path.join(repoRoot, "_bmad-output", "planning-artifacts"),
    path.join(repoRoot, "_bmad-output", "implementation-artifacts"),
  ];

  for (const dir of dirs) {
    try {
      for (const name of fs.readdirSync(dir)) {
        const filePath = path.join(dir, name);
        if (fileContainsPass(filePath, epicNumber)) return true;
      }
    } catch {
      // Ignore absent artifact directories.
    }
  }

  return false;
}

function explicitEpicApprovalQuote(text, targetEpic) {
  const genericContinuation = /\b(go on|continue|devam|tamamla|bunları tamamla|proceed|ilerle)\b/i;
  const epicMention = new RegExp(`\\b(?:Epic|E)\\s*[-_ ]?${targetEpic}\\b`, "i");
  const approvalVerb = /\b(start|begin|launch|approve|approved|approval|başla|basla|başlat|baslat|geç|gec|onay|onayla|onaylandı|onaylandi)\b/i;

  for (const line of text.split(/\r?\n/)) {
    if (!epicMention.test(line)) continue;
    if (!/\b(user_quote|user quote|human quote|approval quote|approved by user|human approval|transition approval|epic transition approval)\b/i.test(line)) continue;
    if (!approvalVerb.test(line)) continue;
    if (genericContinuation.test(line) && !approvalVerb.test(line.replace(genericContinuation, ""))) continue;
    return line.trim();
  }

  return "";
}

function epicTransitionApproved(repoRoot, targetEpic) {
  if (!targetEpic || targetEpic <= 1) return true;
  const text = allLedgerText(repoRoot);
  const statusApproved = /\b(status|verdict|decision)\s*:\s*(?:APPROVED|PASS)\b/i.test(text)
    || /\bEpic\s*[-_ ]?\d+\s+Transition\s+Approval\b[^\n]*\b(APPROVED|PASS)\b/i.test(text);
  return statusApproved && Boolean(explicitEpicApprovalQuote(text, targetEpic));
}

function epicBoundaryRestricted(command, repoRoot) {
  if (!/\b(bmad-create-story|create-story|dev-story|start-story|dispatch-story)\b/i.test(command)) return "";

  const targetEpic = parseTargetEpicNumber(command);
  if (!targetEpic || targetEpic <= 1) return "";

  const priorEpic = targetEpic - 1;
  if (epicGatePassed(repoRoot, priorEpic)) return "";

  return `ACEF/BMAD epic boundary: cannot start Epic ${targetEpic} before Epic ${priorEpic} Process Judge is PASS. Seed/run the Epic ${priorEpic} gate first.`;
}

function epicTransitionRestricted(targetEpic, repoRoot) {
  if (!targetEpic || targetEpic <= 1) return "";
  if (epicTransitionApproved(repoRoot, targetEpic)) return "";
  return `ACEF/BMAD epic transition gate: Epic ${targetEpic} requires explicit human approval recorded in the active ledger (for example: Epic ${targetEpic} Transition Approval, status APPROVED, user_quote: "Start Epic ${targetEpic}"). Generic continuation phrases such as "go on", "continue", "devam", or "tamamla" are not valid.`;
}

function phaseCommand(command) {
  const match = command.match(/\b(acef-adapter|map-codebase|bmad-prd|bmad-ux|bmad-create-architecture|bmad-create-epics-and-stories|bmad-check-implementation-readiness|bmad-create-story|create-story|bmad-dev-story|dev-story|bmad-code-review|code-review|verify-patch|test-review|process-judge)\b/i);
  return match ? match[1].toLowerCase() : "";
}

function escapeRegex(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function listTextFiles(dirPath) {
  const out = [];
  function walk(current) {
    let entries = [];
    try {
      entries = fs.readdirSync(current, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      const filePath = path.join(current, entry.name);
      if (entry.isDirectory()) walk(filePath);
      else if (entry.isFile() && /\.(md|txt|json)$/i.test(entry.name)) out.push(filePath);
    }
  }
  walk(dirPath);
  return out;
}

function allLedgerText(repoRoot) {
  const active = activeLedgerPath(repoRoot);
  const files = active ? [active] : ledgerFiles(repoRoot);
  return files.map((filePath) => {
    try {
      return fs.readFileSync(filePath, "utf8");
    } catch {
      return "";
    }
  }).join("\n");
}

function ledgerFiles(repoRoot) {
  return [
    ...listTextFiles(path.join(repoRoot, "docs", "ai")),
    ...listTextFiles(path.join(repoRoot, "_bmad-output")),
  ].filter((filePath) => /delivery|audit|ledger/i.test(path.basename(filePath)));
}

function activeLedgerPath(repoRoot) {
  const envPath = process.env.ACEF_ACTIVE_LEDGER ? resolvePath(process.env.ACEF_ACTIVE_LEDGER, repoRoot) : "";
  if (envPath && under(envPath, repoRoot) && exists(envPath)) return envPath;

  const markerPath = path.join(repoRoot, "docs", "ai", "ACEF_ACTIVE_LEDGER");
  if (!exists(markerPath)) return "";
  try {
    const value = fs.readFileSync(markerPath, "utf8").trim();
    if (!value || /^none$/i.test(value)) return "";
    const filePath = resolvePath(value, repoRoot);
    if (under(filePath, repoRoot) && exists(filePath)) return filePath;
  } catch {
    return "";
  }
  return "";
}

function activeLedgerRestricted(repoRoot) {
  if (activeLedgerPath(repoRoot)) return "";
  const files = ledgerFiles(repoRoot);
  if (files.length <= 1) return "";
  return `ACEF conformance gate: ${files.length} delivery ledgers found; set ACEF_ACTIVE_LEDGER or docs/ai/ACEF_ACTIVE_LEDGER before implementation write.`;
}

function ledgerEntryStarted(repoRoot, commandName) {
  const files = [
    ...listTextFiles(path.join(repoRoot, "docs", "ai")),
    ...listTextFiles(path.join(repoRoot, "_bmad-output")),
  ];
  const commandPattern = new RegExp(escapeRegex(commandName), "i");
  const startedPattern = /\b(IN PROGRESS|STARTED|PASS)\b/i;

  for (const filePath of files) {
    try {
      const text = fs.readFileSync(filePath, "utf8");
      if (commandPattern.test(text) && startedPattern.test(text)) return true;
    } catch {
      // Ignore unreadable artifacts.
    }
  }

  return false;
}

function ledgerBeforeToolRestricted(command, repoRoot) {
  const commandName = phaseCommand(command);
  if (!commandName) return "";
  if (ledgerEntryStarted(repoRoot, commandName)) return "";
  return `ACEF step-ledger gate: start a delivery-ledger row for ${commandName} with IN PROGRESS before running the phase/tool command.`;
}

function patternRegistryPath(repoRoot) {
  const filePath = path.join(repoRoot, "docs", "ai", "pattern-registry.json");
  return exists(filePath) ? filePath : "";
}

function readPatternRegistry(repoRoot) {
  const filePath = patternRegistryPath(repoRoot);
  if (!filePath) return null;
  try {
    return JSON.parse(fs.readFileSync(filePath, "utf8"));
  } catch {
    return null;
  }
}

function registryTerms(registry) {
  const terms = new Set();
  for (const pattern of registry?.patterns || []) {
    for (const term of pattern.reuseProbe || []) terms.add(String(term));
    for (const neighbor of pattern.goldenNeighbors || []) {
      if (neighbor?.path) terms.add(String(neighbor.path));
    }
  }
  return [...terms].filter(Boolean);
}

function doNotCopyEntries(registry) {
  const entries = [];
  for (const entry of registry?.doNotCopy || []) entries.push(String(entry.id || ""));
  for (const pattern of registry?.patterns || []) {
    for (const id of pattern.doNotCopy || []) entries.push(String(id || ""));
  }
  return [...new Set(entries.filter(Boolean))];
}

function ledgerField(text, name) {
  const match = text.match(new RegExp(`^\\s*${name}\\s*:\\s*([^\\n#|]+)`, "im"));
  return match ? match[1].trim().replace(/[`"'.,;]+$/g, "") : "";
}

function stripFencedCodeLines(text) {
  const out = [];
  let fence = null;
  for (const line of String(text || "").split(/\r?\n/)) {
    const m = line.match(/^ {0,3}(`{3,}|~{3,})(.*)$/);
    if (fence === null) {
      if (m && !(m[1][0] === "`" && m[2].includes("`"))) {
        fence = m[1];
      } else {
        out.push(line);
      }
    } else if (m && m[1][0] === fence[0] && m[1].length >= fence.length && !m[2].trim()) {
      fence = null;
    }
  }
  return out;
}

const RISK_ACCEPTANCE_LINE_RE = /^\s*(?:[-*]\s*)?(?:human risk acceptance|risk acceptance|explicit human acceptance|human accepted risk|user accepted risk)\s*:\s*(.+?)\s*$/i;
const RISK_ACCEPTANCE_DENY_RE = /\b(denied|rejected|refused|revoked|declined|pending|required|needed|missing|none|no|false|unapproved|blocked|todo|tbd|yok|hayır|reddedildi)\b|\bnot\s+(?:accepted|approved|granted|confirmed)\b/i;

function hasHumanRiskAcceptance(text) {
  const lines = stripFencedCodeLines(text);
  let lastValue = null;
  for (const line of lines) {
    const match = line.match(RISK_ACCEPTANCE_LINE_RE);
    if (match) lastValue = match[1];
  }
  if (lastValue === null) return false;
  const cleaned = lastValue.replace(/^[`"'\s]+|[`"'\s]+$/g, "");
  if (!cleaned || /^[-—–.…]+$/.test(cleaned) || /<[^>]*>/.test(cleaned)) return false;
  if (cleaned.replace(/\s+/g, "").length < 3) return false;
  if (RISK_ACCEPTANCE_DENY_RE.test(cleaned)) return false;
  return true;
}

function activeWorkerScopePath(repoRoot) {
  const envPath = process.env.ACEF_ACTIVE_WORKER_SCOPE ? resolvePath(process.env.ACEF_ACTIVE_WORKER_SCOPE, repoRoot) : "";
  if (envPath && under(envPath, repoRoot) && exists(envPath)) return envPath;

  const markerPath = path.join(repoRoot, "docs", "ai", "ACEF_ACTIVE_WORKER_SCOPE.json");
  return exists(markerPath) ? markerPath : "";
}

function readActiveWorkerScope(repoRoot) {
  const filePath = activeWorkerScopePath(repoRoot);
  if (!filePath) return null;
  try {
    const parserPath = path.join(repoRoot, ".acef", "bin", "lib", "acef-state-parser.js");
    if (exists(parserPath)) return require(parserPath).parseWorkerScope(filePath);
    const parsed = JSON.parse(fs.readFileSync(filePath, "utf8"));
    const valid = parsed
      && typeof parsed === "object"
      && parsed.activeStory
      && parsed.phase
      && parsed.workerId
      && parsed.baseRef
      && Number.isInteger(parsed.maxCommits)
      && parsed.maxCommits > 0
      && Array.isArray(parsed.allowedPaths)
      && parsed.allowedPaths.length > 0
      && parsed.canEditLedger === false
      && parsed.canSpawnAgents === false;
    return valid ? parsed : { invalid: true };
  } catch {
    return { invalid: true };
  }
}

function readReviewPatchGate(repoRoot) {
  const filePath = path.join(repoRoot, "docs", "ai", "ACEF_REVIEW_PATCH_REQUIRED.json");
  if (!exists(filePath)) return null;
  try {
    const parsed = JSON.parse(fs.readFileSync(filePath, "utf8"));
    return parsed && typeof parsed === "object" ? parsed : { invalid: true };
  } catch {
    return { invalid: true };
  }
}

function normalizedScopePhase(scope) {
  return String(scope?.phase || scope?.activePhase || "").toLowerCase().replace(/[^a-z0-9]+/g, "");
}

function canonicalV3WorkerPhase(scope) {
  const phase = normalizedScopePhase(scope);
  const aliases = {
    atdd: "atdd", testauthor: "atdd", tester: "atdd",
    dev: "development", developer: "development", development: "development", devstory: "development",
    implementation: "development", implementing: "development", implement: "development", impl: "development",
    codereview: "code-review", codereviewer: "code-review", review: "code-review", reviewer: "code-review",
    patchassurance: "patch-assurance", patchassurancereviewer: "patch-assurance", assurance: "patch-assurance",
    processjudge: "process-judge", storyprocessjudge: "process-judge", storyjudge: "process-judge", judge: "process-judge",
    epicprocessjudge: "epic-process-judge",
  };
  return aliases[phase] || "unknown";
}

function testEnvelopePath(filePath, repoRoot) {
  if (!filePath || !repoRoot || !under(filePath, repoRoot)) return false;
  const rel = path.relative(repoRoot, filePath).replaceAll(path.sep, "/");
  return /(^|\/)(?:__tests__|tests?|specs?)(\/|$)|(?:\.|-)(?:test|spec)\.[cm]?[jt]sx?$|Test\.(?:php|py|rb|cs)$/i.test(rel);
}

function v3ReportPath(filePath, repoRoot, phase) {
  if (!filePath || !repoRoot || !under(filePath, repoRoot)) return false;
  const rel = path.relative(repoRoot, filePath).replaceAll(path.sep, "/");
  if (["code-review", "patch-assurance"].includes(phase)) return /^docs\/ai\/reports\//.test(rel);
  if (["process-judge", "epic-process-judge"].includes(phase)) return /^docs\/ai\/(?:reports|judges)\//.test(rel);
  return false;
}

function activeFullFlowContract(repoRoot) {
  const filePath = path.join(repoRoot, "docs", "ai", "ACEF_ACTIVE_RUN.json");
  if (!exists(filePath)) return "six-actor-v2";
  try {
    const activeRun = JSON.parse(fs.readFileSync(filePath, "utf8"));
    return activeRun.fullFlowContract || "six-actor-v2";
  } catch {
    return "invalid";
  }
}

function reviewPatchRestricted(repoRoot, payload) {
  const gate = readReviewPatchGate(repoRoot);
  if (!gate) return "";
  if (gate.invalid) return "ACEF review-patch gate: docs/ai/ACEF_REVIEW_PATCH_REQUIRED.json is not valid JSON.";

  const status = String(gate.status || "REQUIRED").toUpperCase();
  if (/^(?:PASS|CLEARED|CLOSED|DONE)$/i.test(status)) return "";

  const scope = readActiveWorkerScope(repoRoot);
  const phase = normalizedScopePhase(scope);
  const gateStory = String(gate.activeStory || gate.story || "").trim();
  const scopeStory = String(scope?.activeStory || scope?.story || "").trim();
  const fullFlowContract = activeFullFlowContract(repoRoot);
  const repairPhase = fullFlowContract === "four-actor-v3" ? /^development$/ : /^verifypatch$/;
  const repairWorker = isWorker(payload)
    && scope
    && !scope.invalid
    && repairPhase.test(phase)
    && (!gateStory || gateStory === scopeStory)
    && scopeAppliesToWorker(payload, scope);

  if (repairWorker) return "";

  const repairRole = fullFlowContract === "four-actor-v3" ? "reactivated development" : "verify-patch";
  return `ACEF review-patch gate: reviewer returned ${gate.reviewVerdict || status}; only a scoped ${repairRole} worker may edit implementation for ${gateStory || "the active story"}. Conductor must stop after summarizing findings.`;
}

function payloadWorkerIdentity(payload) {
  const values = [
    payload?.agent_id,
    payload?.agentId,
    payload?.agent_type,
    payload?.agentType,
    process.env.ACEF_ROLE,
    process.env.ACEF_WORKER_ID,
    process.env.CLAUDE_AGENT_NAME,
    process.env.CLAUDE_SUBAGENT_NAME,
    process.env.OPENCODE_AGENT_NAME,
    process.env.AGENT_NAME,
  ].filter(Boolean);
  if (/^(1|true)$/i.test(process.env.ACEF_BMAD_WORKER || "")) values.push("ACEF_BMAD_WORKER");
  return values.join(" ");
}

function globToRegex(glob) {
  let out = "^";
  for (let i = 0; i < glob.length; i += 1) {
    const char = glob[i];
    if (char === "*") {
      if (glob[i + 1] === "*") {
        out += ".*";
        i += 1;
      } else {
        out += "[^/]*";
      }
    } else {
      out += escapeRegex(char);
    }
  }
  return new RegExp(`${out}$`);
}

function allowedByScopePath(filePath, repoRoot, scope) {
  const allowedPaths = Array.isArray(scope?.allowedPaths) ? scope.allowedPaths : [];
  if (!allowedPaths.length) return false;

  const rel = path.relative(repoRoot, filePath).replaceAll(path.sep, "/");
  return allowedPaths.some((entry) => {
    if (!entry || typeof entry !== "string") return false;
    const normalized = entry.replaceAll(path.sep, "/").replace(/^\.\//, "");
    return globToRegex(normalized).test(rel);
  });
}

function scopeAppliesToWorker(payload, scope) {
  const expected = String(scope?.workerId || scope?.worker || "").trim();
  if (!expected) return true;
  return payloadWorkerIdentity(payload).includes(expected);
}

function workerScopeRecoveryHint(scope, repoRoot, requestedPaths = []) {
  const story = String(scope?.activeStory || scope?.story || "unknown").trim();
  const phase = String(scope?.phase || "unknown").trim();
  const workerId = String(scope?.workerId || scope?.worker || "unknown").trim();
  const allowedPaths = Array.isArray(scope?.allowedPaths) ? scope.allowedPaths.filter(Boolean) : [];
  const requested = requestedPaths
    .filter(Boolean)
    .map((filePath) => path.relative(repoRoot, filePath).replaceAll(path.sep, "/"))
    .join(", ");
  const allowed = allowedPaths.length ? allowedPaths.join(", ") : "none";
  return [
    `Active worker scope: activeStory=${story}; phase=${phase}; workerId=${workerId}; allowedPaths=${allowed}.`,
    requested ? `Requested implementation path(s): ${requested}.` : "",
    "If this is not an active ACEF run, close the stale lane marker or reset docs/ai/ACEF_ACTIVE_WORKER_SCOPE.json before editing. If it is an ACEF run, dispatch a worker whose identity and allowedPaths match this task.",
  ].filter(Boolean).join(" ");
}

function countCommitsSince(repoRoot, baseRef) {
  if (!baseRef) return 0;
  try {
    const output = execFileSync("git", ["rev-list", "--count", `${baseRef}..HEAD`], {
      cwd: repoRoot,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    }).trim();
    return Number(output || "0") || 0;
  } catch {
    return 0;
  }
}

function workerScopeRestricted(payload, toolName, input, cwd, repoRoot, filePath) {
  if (!isWorker(payload)) return "";

  if (structuredSpawnTool(toolName)) {
    return "ACEF worker scope fence: worker cannot spawn Agent/subagent tools. Return a final report and STOP.";
  }

  const command = shellCommand(input);
  if (isShellTool(toolName) && bashSpawnsAgent(command)) {
    return "ACEF worker scope fence: worker cannot spawn or dispatch additional agents/subagents.";
  }

  const writesLedger = isWriteTool(toolName)
    ? ledgerPath(filePath, repoRoot)
    : isShellTool(toolName) && bashTouchesLedger(command, cwd, repoRoot);
  if (writesLedger) {
    return "ACEF worker scope fence: workers cannot edit ACEF run-control/ledger files. Conductor or ledger-worker only.";
  }

  const v3Contract = activeFullFlowContract(repoRoot) === "four-actor-v3";
  const commandWrites = isShellTool(toolName)
    && (bashIsCommit(command) || bashIsRestricted(command, cwd, repoRoot)
      || bashTouchesImplementation(command, cwd, repoRoot) || bashTouchesLedger(command, cwd, repoRoot));
  const writeTargets = isWriteTool(toolName) && filePath
    ? [filePath]
    : /^apply_patch$/i.test(toolName) ? patchTouchedPaths(input, cwd) : [];
  let v3Scope = null;
  if (v3Contract && (writeTargets.length || commandWrites)) {
    v3Scope = readActiveWorkerScope(repoRoot);
    if (!v3Scope) return "ACEF v3 write authority: missing active worker scope.";
    if (v3Scope.invalid) return "ACEF v3 write authority: active worker scope is invalid.";
    if (!scopeAppliesToWorker(payload, v3Scope)) return "ACEF v3 write authority: active worker scope belongs to a different worker.";
    const authority = canonicalV3WorkerPhase(v3Scope);
    if (authority === "unknown") return `ACEF v3 write authority: unknown phase alias '${v3Scope.phase}' fails closed.`;
    if (["code-review", "patch-assurance", "process-judge", "epic-process-judge"].includes(authority)) {
      if (commandWrites || !writeTargets.length || writeTargets.some((target) => !v3ReportPath(target, repoRoot, authority))) {
        return `ACEF v3 write authority: ${v3Scope.phase} is report-only; app/test, commit, shell mutation, and non-report writes are denied.`;
      }
      if (writeTargets.some((target) => !allowedByScopePath(target, repoRoot, v3Scope))) {
        return `ACEF v3 write authority: report path is outside allowedPaths for ${v3Scope.phase}.`;
      }
      return "";
    }
    if (authority === "atdd" && writeTargets.some((target) => !testEnvelopePath(target, repoRoot))) {
      return "ACEF v3 write authority: ATDD may write only the scoped test envelope.";
    }
    if (authority === "development" && writeTargets.some((target) => !implementationPath(target, repoRoot))) {
      return "ACEF v3 write authority: Developer may write only scoped application/test paths.";
    }
  }

  const touchesImplementation = isWriteTool(toolName)
    ? implementationPath(filePath, repoRoot)
    : /^apply_patch$/i.test(toolName)
      ? patchTouchedPaths(input, cwd).some((patchPath) => implementationPath(patchPath, repoRoot))
    : isShellTool(toolName) && (bashTouchesImplementation(command, cwd, repoRoot) || bashIsCommit(command));
  if (!touchesImplementation) return "";

  const scope = v3Scope || readActiveWorkerScope(repoRoot);
  if (!scope) {
    return "ACEF worker scope fence: missing docs/ai/ACEF_ACTIVE_WORKER_SCOPE.json before worker implementation write/commit.";
  }
  if (scope.invalid) {
    return "ACEF worker scope fence: docs/ai/ACEF_ACTIVE_WORKER_SCOPE.json is not valid JSON.";
  }
  if (!scopeAppliesToWorker(payload, scope)) {
    return `ACEF worker scope fence: active worker scope is assigned to a different worker identity. ${workerScopeRecoveryHint(scope, repoRoot, filePath ? [filePath] : [])}`;
  }
  const workerPhase = normalizedScopePhase(scope);
  const reportOnlyPhase = v3Contract
    ? ["code-review", "patch-assurance", "process-judge", "epic-process-judge"].includes(canonicalV3WorkerPhase(scope))
    : /^(?:codereview|review|reviewer|testreview)$/.test(workerPhase);
  if (reportOnlyPhase) {
    return `ACEF worker scope fence: ${scope.phase} is report-only and cannot edit implementation/test paths even when allowedPaths includes them.`;
  }

  const targetEpic = parseEpicNumberFromStory(scope.activeStory || scope.story || scope.scope || "");
  const transitionReason = epicTransitionRestricted(targetEpic, repoRoot);
  if (transitionReason) return transitionReason;

  if (isWriteTool(toolName) && !allowedByScopePath(filePath, repoRoot, scope)) {
    const story = scope.activeStory || "current story";
    return `ACEF worker scope fence: ${path.relative(repoRoot, filePath)} is outside allowedPaths for Story ${story}. ${workerScopeRecoveryHint(scope, repoRoot, [filePath])}`;
  }

  if (/^apply_patch$/i.test(toolName)) {
    const outOfScope = patchTouchedPaths(input, cwd).filter((patchPath) => implementationPath(patchPath, repoRoot) && !allowedByScopePath(patchPath, repoRoot, scope));
    if (outOfScope.length) {
      const story = scope.activeStory || "current story";
      return `ACEF worker scope fence: ${outOfScope.map((patchPath) => path.relative(repoRoot, patchPath)).join(", ")} outside allowedPaths for Story ${story}. ${workerScopeRecoveryHint(scope, repoRoot, outOfScope)}`;
    }
  }

  if (isShellTool(toolName) && bashIsCommit(command)) {
    const activeStory = String(scope.activeStory || "").trim();
    if (activeStory && !new RegExp(escapeRegex(activeStory), "i").test(command)) {
      return `ACEF worker scope fence: git commit command must cite activeStory ${activeStory}.`;
    }

    const maxCommits = Number(scope.maxCommits || 0);
    if (maxCommits > 0 && scope.baseRef && countCommitsSince(repoRoot, scope.baseRef) >= maxCommits) {
      return `ACEF worker scope fence: maxCommits ${maxCommits} already reached for active worker scope.`;
    }
  }

  return "";
}

function identityValues(payload) {
  return [
    payload?.agent_id,
    payload?.agentId,
    payload?.agent_type,
    payload?.agentType,
    process.env.ACEF_BMAD_WORKER,
    process.env.ACEF_ROLE,
    process.env.ACEF_WORKER_ID,
    process.env.CLAUDE_AGENT_NAME,
    process.env.CLAUDE_SUBAGENT_NAME,
    process.env.OPENCODE_AGENT_NAME,
    process.env.AGENT_NAME,
  ].filter((value) => typeof value === "string" && value.trim());
}

function identityPresent(payload) {
  return identityValues(payload).length > 0;
}

function phasePermitsImplementation(scope) {
  const phase = normalizedScopePhase(scope);
  return /^(dev|development|devstory|implementation|implementing|implement|impl)$/.test(phase);
}

// Identity-absent graceful degradation.
//
// The Claude Code subagent harness does not propagate worker identity into hook env
// (ACEF_ROLE / CLAUDE_SUBAGENT_NAME / AGENT_NAME are empty), so a correctly dispatched
// developer worker is otherwise misread as the conductor and hard-walled off every
// guarded write. When NO identity is present we cannot prove the actor, so we degrade
// from per-actor enforcement to SCOPE-LEVEL enforcement: a guarded operation is judged
// only against the conductor-written active worker scope.
//
//   - guarded write / restricted apply_patch: ALLOW only when the active scope is in an
//     implementation phase AND every target path is inside allowedPaths; otherwise DENY.
//   - restricted read / restricted shell: ALLOW only when an active implementation-phase
//     scope exists (a developer worker must read neighbors and run build/install steps);
//     otherwise DENY.
//   - anything that does not touch the conductor hard-wall surface: pass through to the
//     normal conductor checks.
//
// KNOWN LIMITATION (see method/TRUST_MODEL.md): without harness identity propagation this
// cannot separate a developer worker from the conductor; it is scope-phase+path proof,
// not per-actor proof. The trust anchor remains the conductor-written scope file, which a
// worker cannot forge.
function scopeFallbackDecision(toolName, input, cwd, repoRoot, filePath, patchPaths) {
  const command = shellCommand(input);
  const restrictedWrite = isWriteTool(toolName)
    && restrictedPath(filePath, repoRoot) && !runControlPath(filePath, repoRoot);
  const restrictedRead = isReadOrWriteTool(toolName) && !isWriteTool(toolName)
    && restrictedPath(filePath, repoRoot) && !runControlPath(filePath, repoRoot);
  const restrictedPatchPaths = (/^apply_patch$/i.test(toolName) ? patchPaths : [])
    .filter((patchPath) => restrictedPath(patchPath, repoRoot) && !runControlPath(patchPath, repoRoot));
  const restrictedShell = isShellTool(toolName) && bashIsRestricted(command, cwd, repoRoot);

  if (!restrictedWrite && !restrictedRead && !restrictedPatchPaths.length && !restrictedShell) {
    return { action: "pass" };
  }

  const note = "worker identity not propagated by harness; gating on active scope phase+allowedPaths (scope-level enforcement)";
  const targets = restrictedWrite || restrictedRead
    ? (filePath ? [filePath] : [])
    : restrictedPatchPaths.length ? restrictedPatchPaths
    : [];
  const targetLabel = targets.length
    ? targets.map((target) => path.relative(repoRoot, target).replaceAll(path.sep, "/")).join(", ")
    : "the requested guarded operation";
  const denyReason = (detail) =>
    `ACEF/BMAD hard wall (identity fallback): no development-phase worker scope authorizes a write to ${targetLabel}; `
    + `set a developer scope via 'acef-state worker-scope' (or set ACEF_WORKER_ID=<id>). ${detail} ${note}.`;

  const scope = readActiveWorkerScope(repoRoot);
  if (!scope) {
    return { action: "deny", reason: denyReason("No active docs/ai/ACEF_ACTIVE_WORKER_SCOPE.json is set.") };
  }
  if (scope.invalid) {
    return { action: "deny", reason: denyReason("docs/ai/ACEF_ACTIVE_WORKER_SCOPE.json is not valid worker-scope JSON.") };
  }
  const v3Contract = activeFullFlowContract(repoRoot) === "four-actor-v3";
  const v3Authority = v3Contract ? canonicalV3WorkerPhase(scope) : "";
  if (v3Contract && v3Authority === "unknown") {
    return { action: "deny", reason: denyReason(`Unknown v3 phase alias '${scope.phase}' fails closed.`) };
  }
  if (v3Contract && ["code-review", "patch-assurance", "process-judge", "epic-process-judge"].includes(v3Authority)) {
    const reportOnly = !restrictedShell && targets.length > 0
      && targets.every((target) => v3ReportPath(target, repoRoot, v3Authority) && allowedByScopePath(target, repoRoot, scope));
    if (!reportOnly) return { action: "deny", reason: denyReason(`${scope.phase} is report-only and the requested target is not an allowed report artifact.`) };
    return { action: "allow", note: `ACEF/BMAD hard wall (identity fallback): report-only ${scope.phase} artifact authorized by active scope.` };
  }
  const phaseAllowsTarget = v3Contract && v3Authority === "atdd"
    ? targets.length > 0 && targets.every((target) => testEnvelopePath(target, repoRoot))
    : phasePermitsImplementation(scope);
  if (!phaseAllowsTarget) {
    return {
      action: "deny",
      reason: denyReason(`Active scope phase '${scope.phase}' does not permit implementation writes. ${workerScopeRecoveryHint(scope, repoRoot, targets)}`),
    };
  }

  // The epic-transition gate still applies in fallback mode, mirroring the worker path.
  const targetEpic = parseEpicNumberFromStory(scope.activeStory || scope.story || scope.scope || "");
  const transitionReason = epicTransitionRestricted(targetEpic, repoRoot);
  if (transitionReason) return { action: "deny", reason: transitionReason };

  if (restrictedWrite && !allowedByScopePath(filePath, repoRoot, scope)) {
    const story = scope.activeStory || "current story";
    return {
      action: "deny",
      reason: denyReason(`Target is outside allowedPaths for Story ${story}. ${workerScopeRecoveryHint(scope, repoRoot, [filePath])}`),
    };
  }
  if (restrictedPatchPaths.length) {
    const outOfScope = restrictedPatchPaths.filter((patchPath) => !allowedByScopePath(patchPath, repoRoot, scope));
    if (outOfScope.length) {
      const story = scope.activeStory || "current story";
      return {
        action: "deny",
        reason: denyReason(`Patched path(s) ${outOfScope.map((patchPath) => path.relative(repoRoot, patchPath)).join(", ")} are outside allowedPaths for Story ${story}. ${workerScopeRecoveryHint(scope, repoRoot, outOfScope)}`),
      };
    }
  }

  return {
    action: "allow",
    note: `ACEF/BMAD hard wall (identity fallback): ${note}. Authorized by active worker scope phase '${scope.phase}' for Story ${scope.activeStory || "current story"}.`,
  };
}

function activeAssuranceProfile(repoRoot, ledgerText) {
  const activeRunPath = path.join(repoRoot, "docs", "ai", "ACEF_ACTIVE_RUN.json");
  if (exists(activeRunPath)) {
    try {
      const activeRun = JSON.parse(fs.readFileSync(activeRunPath, "utf8"));
      if (activeRun.assuranceProfile === "guarded") return "guarded";
      if (activeRun.assuranceProfile === "baseline") return "baseline";
      if (activeRun.lane === "guarded") return "guarded";
    } catch {
      return "invalid";
    }
  }
  return ledgerField(ledgerText, "track").toLowerCase() === "guarded" ? "guarded" : "baseline";
}

function partialWorkshapeRestricted(repoRoot, registry, ledgerText) {
  if (String(registry?.status || "").toUpperCase() !== "PARTIAL") return "";

  const assurance = activeAssuranceProfile(repoRoot, ledgerText);
  const workShape = ledgerField(ledgerText, "workShape");
  const accepted = hasHumanRiskAcceptance(ledgerText);
  if (!workShape) return "ACEF conformance gate: PARTIAL registry requires ledger field workShape: <name> before implementation write.";

  const covered = new Set((registry.patterns || []).map((pattern) => String(pattern.workShape || "").trim()).filter(Boolean));
  if (assurance === "guarded" && !accepted) {
    return `ACEF conformance gate: PARTIAL registry blocks guarded workShape ${workShape} without human risk acceptance.`;
  }
  if (!covered.has(workShape) && !accepted) {
    return `ACEF conformance gate: PARTIAL registry does not cover workShape ${workShape}; human risk acceptance required before implementation write.`;
  }

  return "";
}

function p1ConformanceRestricted(repoRoot) {
  const registry = readPatternRegistry(repoRoot);
  if (!registry) {
    return "ACEF conformance gate: missing readable docs/ai/pattern-registry.json before implementation write.";
  }

  const activeLedgerReason = activeLedgerRestricted(repoRoot);
  if (activeLedgerReason) return activeLedgerReason;

  const ledgerText = allLedgerText(repoRoot);
  const partialReason = partialWorkshapeRestricted(repoRoot, registry, ledgerText);
  if (partialReason) return partialReason;

  if (!/reuse[- ]before[- ]create|reuse probe|reuse check|nearest neighbor|golden neighbor/i.test(ledgerText)) {
    return "ACEF conformance gate: missing reuse-before-create / golden-neighbor ledger evidence before implementation write.";
  }

  const matched = registryTerms(registry).filter((term) => ledgerText.includes(term));
  if (!matched.length) {
    return "ACEF conformance gate: reuse ledger does not cite a registry probe term or golden neighbor before implementation write.";
  }

  for (const id of doNotCopyEntries(registry)) {
    const pattern = new RegExp(`\\b${escapeRegex(id)}\\b`, "i");
    const badLine = ledgerText.split(/\r?\n/).find((line) => pattern.test(line)
      && !/\b(avoid|avoided|blocked|reject|rejected|do not copy|not copied|do-not-copy)\b/i.test(line));
    if (badLine) {
      return `ACEF conformance gate: do-not-copy entry ${id} is mentioned without rejection context before implementation write.`;
    }
  }

  return "";
}

(async () => {
  let payload = {};
  try {
    const raw = await readStdin();
    payload = raw.trim() ? JSON.parse(raw) : {};
  } catch {
    allow();
    return;
  }

  const toolName = payload.tool_name || payload.toolName || payload.name || "";
  const input = payload.tool_input || payload.toolInput || payload.input || {};
  const cwd = resolvePath(payload.cwd || input.cwd || input.workdir || process.env.CLAUDE_PROJECT_DIR || process.env.CODEX_PROJECT_DIR || process.env.OPENCODE_PROJECT_DIR || process.cwd());
  const filePath = toolFilePath(input, cwd);
  const patchPaths = patchTouchedPaths(input, cwd);
  const rootCandidates = [
    filePath,
    ...patchPaths,
    cwd,
    process.env.CLAUDE_PROJECT_DIR ? resolvePath(process.env.CLAUDE_PROJECT_DIR) : "",
    process.env.CODEX_PROJECT_DIR ? resolvePath(process.env.CODEX_PROJECT_DIR) : "",
    process.env.OPENCODE_PROJECT_DIR ? resolvePath(process.env.OPENCODE_PROJECT_DIR) : "",
  ];
  // An explicit file inside an independent repository must not fall back to the caller's outer cwd.
  const targetCandidates = [filePath, ...patchPaths].filter(Boolean)
    .filter((candidate) => ancestors(candidate).some((dir) => exists(path.join(dir, ".git"))));
  const candidates = targetCandidates.length ? targetCandidates : rootCandidates;
  let repoRoot;
  try { repoRoot = findActiveRoot(candidates, !targetCandidates.length) || findInstalledRoot(candidates); }
  catch (error) {
    deny(error.message);
    return;
  }

  if (!repoRoot) {
    allow();
    return;
  }

  if (!actionableLane(repoRoot)) {
    // Installation is not admission. With no active lifecycle, ACEF is inert:
    // it must not govern agents, shell commands, tests, or repository-native work.
    allow();
    return;
  }

  const command = isShellTool(toolName) ? shellCommand(input) : "";
  const touchesImplementation = isWriteTool(toolName)
    ? implementationPath(filePath, repoRoot)
    : /^apply_patch$/i.test(toolName)
      ? patchPaths.some((patchPath) => implementationPath(patchPath, repoRoot))
      : isShellTool(toolName) && bashTouchesImplementation(command, cwd, repoRoot);
  const spawnsWorker = structuredSpawnTool(toolName)
    || (isShellTool(toolName) && bashSpawnsAgent(command));
  if (touchesImplementation || spawnsWorker) {
    const authorization = runAuthorization(repoRoot, {
      requireWorkerScope: true,
      requireScopeRunId: true,
    });
    if (!authorization.ok) {
      deny(`ACEF run authorization: ${authorization.blockers.join("; ")}`);
      return;
    }
    if (authorization.mode === "direct") {
      if (spawnsWorker) {
        deny("ACEF direct lane forbids worker or subagent spawning; complete the contained task in the current session or promote it");
        return;
      }
      allow("ACEF direct run authorized by ACEF_DIRECT_RUN.json");
      return;
    }
  }

  const modelRoutingReason = admittedModelRoutingRestricted(repoRoot, payload, toolName, input, command);
  if (modelRoutingReason) {
    deny(modelRoutingReason);
    return;
  }

  const workerScopeReason = workerScopeRestricted(payload, toolName, input, cwd, repoRoot, filePath);
  if (workerScopeReason) {
    deny(workerScopeReason);
    return;
  }

  if (isShellTool(toolName)) {
    const ledgerReason = ledgerBeforeToolRestricted(command, repoRoot);
    if (ledgerReason) {
      deny(ledgerReason);
      return;
    }

    const boundaryReason = epicBoundaryRestricted(command, repoRoot);
    if (boundaryReason) {
      deny(boundaryReason);
      return;
    }

    const transitionReason = epicTransitionRestricted(parseTargetEpicNumber(command), repoRoot);
    if (transitionReason) {
      deny(transitionReason);
      return;
    }
  }

  const needsP1Conformance = isWriteTool(toolName)
    ? implementationPath(filePath, repoRoot)
    : /^apply_patch$/i.test(toolName)
      ? patchPaths.some((patchPath) => implementationPath(patchPath, repoRoot))
    : isShellTool(toolName) && bashTouchesImplementation(shellCommand(input), cwd, repoRoot);

  if (needsP1Conformance) {
    const reviewPatchReason = reviewPatchRestricted(repoRoot, payload);
    if (reviewPatchReason) {
      deny(reviewPatchReason);
      return;
    }

    const p1Reason = p1ConformanceRestricted(repoRoot);
    if (p1Reason) {
      deny(p1Reason);
      return;
    }
  }

  if (isWorker(payload)) {
    allow();
    return;
  }

  // No identity was propagated by the harness. Rather than fail-closed on every guarded
  // write (which blocks a correctly set-up developer worker), degrade to scope-level
  // gating. See scopeFallbackDecision for the full rationale and limitation note.
  if (!identityPresent(payload)) {
    const fallback = scopeFallbackDecision(toolName, input, cwd, repoRoot, filePath, patchPaths);
    if (fallback.action === "deny") {
      deny(fallback.reason);
      return;
    }
    if (fallback.action === "allow") {
      allow(fallback.note);
      return;
    }
    // action === "pass": not a guarded surface; fall through to the normal checks below.
  }

  // Identity is present and the actor is a non-worker persona (conductor/dispatcher):
  // the original per-actor hard wall applies unchanged.
  if (isReadOrWriteTool(toolName)
    && restrictedPath(filePath, repoRoot)
    && !runControlPath(filePath, repoRoot)) {
    deny(`ACEF/BMAD hard wall: dispatcher/conductor agent cannot ${toolName} ${filePath}. Dispatch a dedicated persona worker instead.`);
    return;
  }

  const restrictedPatchPaths = patchPaths.filter((patchPath) => restrictedPath(patchPath, repoRoot) && !runControlPath(patchPath, repoRoot));
  if (/^apply_patch$/i.test(toolName) && restrictedPatchPaths.length) {
    deny(`ACEF/BMAD hard wall: dispatcher/conductor agent cannot apply_patch restricted path(s): ${restrictedPatchPaths.map((patchPath) => path.relative(repoRoot, patchPath)).join(", ")}. Dispatch a dedicated persona worker instead.`);
    return;
  }

  if (isShellTool(toolName) && bashIsRestricted(shellCommand(input), cwd, repoRoot)) {
    deny("ACEF/BMAD hard wall: dispatcher/conductor agent cannot run implementation/install/write Bash commands in an active BMAD lane. Dispatch the dedicated persona worker/operator path.");
    return;
  }

  allow();
})();
