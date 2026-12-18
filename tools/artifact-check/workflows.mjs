import { parseDocument, visit } from 'yaml';

const workflowFile = /^\.github\/workflows\/[\w.-]+\.ya?ml$/;
const workflowCandidate = /^\.github\/workflows\/[^/]+\.ya?ml$/;
const actionDirectory = /^(?:[\w-][\w.-]*\/)*[\w-][\w.-]*$/;
export const sha = /^[a-f0-9]{40}$/;
const remoteReference = /^([\w.-]+\/[\w.-]+)(?:\/([\w./-]+))?@([a-f0-9]{40})$/;
const dockerReference = /^docker:\/\/[\w./:-]+@sha256:[a-f0-9]{64}$/;
const governedPolicy = /^\$\{\{\s*vars\.SUBZERODEV_ARTIFACT_POLICY\s*\}\}$/;
const githubToken = /^\$\{\{\s*github\.token\s*\}\}$/;
const jobStatus = /^\$\{\{\s*job\.status\s*\}\}$/;
const nativeUploads = new Set(['actions/upload-artifact', 'actions/upload-pages-artifact']);
const approvalKinds = new Set(['action', 'workflow', 'managed-workflow', 'upload', 'cleanup']);
const templateRepository = 'the-running-dev/subzerodev.github.actiontemplates';
const localAdapter = 'actions/artifact-upload/action.yml';

function bad(location, problem) {
  throw new Error(`${location}: ${problem}`);
}

function mapping(value, location) {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) bad(location, 'expected a mapping');
  return value;
}

function document(source, path) {
  if (source === undefined) bad(path, 'file is missing from the reviewed commit');
  const parsed = parseDocument(source, { schema: 'core', strict: true, uniqueKeys: true });
  if (parsed.errors.length || parsed.warnings.length) bad(path, 'invalid or ambiguous YAML');
  visit(parsed, {
    Alias() { bad(path, 'resolve YAML aliases before review'); },
    Pair(_key, pair) {
      if (typeof pair.key?.value !== 'string' || pair.key.value === '<<') bad(path, 'mapping keys must be literal strings');
    },
  });
  return mapping(parsed.toJS({ maxAliasCount: 0 }), path);
}

function suppliedInputs(node, location) {
  return Object.hasOwn(node, 'with') ? mapping(node.with, `${location}.with`) : {};
}

function validatePath(value, location) {
  if (typeof value !== 'string' || !value.trim() || value.split(/\r?\n/).some((line) => {
    const path = line.trim();
    return path && path.split(/[\\/]/).some((part) => !part || part.startsWith('.') || /[\x00-\x1f:*?<>|"{}\[\]$]/.test(part));
  })) bad(location, 'artifact paths must be literal workspace-relative paths');
}

function checkManagedAction(node, kind, classes, treeReviewed, location) {
  const inputs = suppliedInputs(node, location);
  if (typeof inputs['managed-policy'] !== 'string' || !governedPolicy.test(inputs['managed-policy'])) {
    bad(location, 'use the repository’s central artifact policy variable');
  }
  if (allowsFailure(node)) bad(location, 'managed artifact operations cannot ignore failure');
  if (kind === 'cleanup') {
    if (!treeReviewed) bad(location, 'cleanup contract and receipt sources require an exact reviewed tree');
    if (typeof inputs.token !== 'string' || !githubToken.test(inputs.token) ||
        typeof inputs.contract !== 'string' || !inputs.contract.trim() ||
        typeof inputs.receipts !== 'string' || !inputs.receipts.trim()) bad(location, 'cleanup requires its contract, receipts and repository Actions token');
    return;
  }
  if (![undefined, 'true', true].includes(inputs.managed) || Object.hasOwn(inputs, 'legacy-retention-days')) {
    bad(location, 'managed uploads must use central retention');
  }
  if (!classes.has(inputs.classification) || inputs.classification === 'DockerBuildRecord') bad(location, 'declare a supported artifact classification');
  if (typeof inputs.name !== 'string' || !inputs.name.trim() || typeof inputs.status !== 'string' || !jobStatus.test(inputs.status)) {
    bad(location, 'declare an artifact name and pass job.status');
  }
  if (![undefined, 'artifact', 'pages'].includes(inputs.transport) ||
      (inputs.transport === 'pages' && inputs.classification !== 'IntermediateHandoff')) bad(location, 'use the approved transport for the artifact class');
  if (![undefined, 'workspace'].includes(inputs['source-root'])) bad(location, 'use the workspace source for direct uploads');
  validatePath(inputs.paths, location);
  if (inputs.transport === 'pages' && inputs.paths.trim().split(/\r?\n/).length !== 1) bad(location, 'Pages requires one site path');
}

function allowsFailure(node) {
  return ![undefined, false].includes(node['continue-on-error']);
}

function validateWorkflowInputs(node, declaration, location) {
  const inputs = suppliedInputs(node, location);
  for (const [name, value] of Object.entries(inputs)) {
    if (!Object.hasOwn(declaration, name)) bad(location, `unknown reusable workflow input ${name}`);
    if (typeof value === 'string' && value.includes('${{')) continue;
    if (typeof value !== declaration[name].type) bad(location, `wrong type for reusable workflow input ${name}`);
  }
  for (const [name, input] of Object.entries(declaration)) {
    if (input.required === true && !Object.hasOwn(inputs, name)) bad(location, `missing reusable workflow input ${name}`);
  }
}

function validateManagedInputs(node, declaration, contract, treeReviewed, location) {
  const inputs = suppliedInputs(node, location);
  if (inputs['artifact-managed'] !== true) bad(location, 'managed reusable workflow calls must set artifact-managed to true');
  if (!Array.isArray(contract) || !contract.every((name) => typeof name === 'string' &&
    Object.hasOwn(declaration, name) && declaration[name].type === 'string')) {
    bad(location, 'managed workflow requires a reviewed list of caller-controlled path inputs');
  }
  for (const [name, value] of Object.entries(inputs)) {
    if (contract.includes(name)) {
      if (value !== '') validatePath(value, `${location}.with.${name}`);
    } else if (typeof value === 'string' && (value.includes('${{') || !treeReviewed)) {
      bad(location, `managed workflow input ${name} requires a literal and an exact reviewed tree`);
    }
  }
}

function callerInputs(workflow, path) {
  const trigger = workflow.on;
  if (trigger === 'workflow_call' || (Array.isArray(trigger) && trigger.includes('workflow_call'))) return {};
  if (!trigger || typeof trigger !== 'object' || !Object.hasOwn(trigger, 'workflow_call')) bad(path, 'called workflow must declare workflow_call');
  const definitions = trigger.workflow_call?.inputs;
  if (definitions === undefined) return {};
  for (const [name, value] of Object.entries(mapping(definitions, `${path}.on.workflow_call.inputs`))) {
    if (!['boolean', 'number', 'string'].includes(mapping(value, `${path}.inputs.${name}`).type)) bad(path, 'unsupported workflow_call input type');
  }
  return definitions;
}

/** Treat the reviewed repository's Git tree as data. Approvals come from the trusted check source. */
export function checkWorkflows({ snapshot, approvals, classes, readApprovedWorkflow }) {
  for (const [ref, approval] of Object.entries(approvals.references)) {
    if ((!remoteReference.test(ref) && !dockerReference.test(ref)) || !approvalKinds.has(approval)) bad('trusted references', 'invalid reference or approval kind');
  }
  const completed = new Map();
  const active = new Set();
  const treeReviewed = sha.test(approvals.reviewedTree) && approvals.reviewedTree === snapshot.tree;
  const templateTreeReviewed = treeReviewed && approvals.repository?.toLowerCase() === templateRepository;
  const localAdapterApproved = templateTreeReviewed && approvals.allowLocalArtifactAdapter === true;

  function checkUse(node, isWorkflowCall, location, sourcePath) {
    const ref = node.uses;
    if (typeof ref !== 'string' || ref !== ref.trim()) bad(location, 'uses must be a literal reference');
    if (ref.startsWith('./') || ref.startsWith('$/')) {
      const path = ref.slice(2);
      if (isWorkflowCall) {
        if (!workflowFile.test(path)) bad(location, 'invalid local reusable workflow path');
        validateWorkflowInputs(node, callerInputs(checkFile(path, 'workflow'), path), location);
      } else {
        if (ref.startsWith('./') && !treeReviewed) {
          bad(location, 'workspace actions require reviewed tree contents; use a same-commit $/ action or a pinned adapter');
        }
        if (!actionDirectory.test(path)) bad(location, 'invalid local action path');
        const candidates = ['action.yml', 'action.yaml'].map((file) => `${path}/${file}`).filter((file) => snapshot.has(file));
        if (candidates.length !== 1) bad(location, 'local action must have exactly one metadata file');
        if (allowsFailure(node)) bad(location, 'local composite actions cannot ignore failure');
        checkFile(candidates[0], 'composite');
      }
      return;
    }
    const match = remoteReference.exec(ref);
    if (!match && !dockerReference.test(ref)) bad(location, 'use an approved immutable reference');
    const repository = match?.[1].toLowerCase();
    if (nativeUploads.has(repository)) {
      if (localAdapterApproved && sourcePath === localAdapter && !isWorkflowCall && !match[2]) return;
      bad(location, 'use the governed artifact adapter for artifact and Pages uploads');
    }
    const kind = Object.hasOwn(approvals.references, ref) ? approvals.references[ref] : undefined;
    if (isWorkflowCall) {
      if (!match?.[2] || !workflowFile.test(match[2]) || !['workflow', 'managed-workflow'].includes(kind)) {
        bad(location, 'reusable workflow must be approved at its exact commit');
      }
      const approved = document(readApprovedWorkflow(ref), ref);
      const declaration = callerInputs(approved, ref);
      validateWorkflowInputs(node, declaration, location);
      if (kind === 'managed-workflow') {
        if (allowsFailure(node)) bad(location, 'managed workflow calls cannot ignore failure');
        validateManagedInputs(node, declaration, approvals.workflowPathInputs?.[ref], treeReviewed, location);
      } else if (Object.hasOwn(node, 'with') && !treeReviewed) {
        bad(location, 'inputs to an opaque workflow require reviewed tree contents');
      }
      return;
    }
    if (!['action', 'upload', 'cleanup'].includes(kind)) bad(location, 'action must be approved at its exact revision');
    if (repository === 'docker/build-push-action') {
      const managedRecord = templateTreeReviewed && sourcePath === '.github/workflows/container.yml' &&
        node.env?.DOCKER_BUILD_RECORD_UPLOAD === "${{ steps.record-policy.outputs.upload == 'true' && 'true' || 'false' }}";
      if (!managedRecord && ![false, 'false'].includes(node.env?.DOCKER_BUILD_RECORD_UPLOAD)) {
        bad(location, 'disable the build-record upload or use the governed container workflow');
      }
    } else if (kind === 'action' && Object.hasOwn(node, 'with') && !treeReviewed) {
      bad(location, 'inputs to an opaque action require reviewed tree contents or a pinned adapter');
    }
    if (kind === 'upload' || kind === 'cleanup') checkManagedAction(node, kind, classes, treeReviewed, location);
  }

  function checkSteps(steps, location, sourcePath) {
    if (!Array.isArray(steps)) bad(location, 'expected a step list');
    steps.forEach((value, index) => {
      const at = `${location}.steps[${index}]`;
      const step = mapping(value, at);
      if (Object.hasOwn(step, 'env') && !treeReviewed &&
          !(typeof step.uses === 'string' && step.uses.startsWith('docker/build-push-action@') &&
            Object.keys(mapping(step.env, `${at}.env`)).length === 1)) bad(at, 'step environment requires reviewed tree contents');
      if (Object.hasOwn(step, 'uses') === Object.hasOwn(step, 'run')) bad(at, 'a step must use exactly one action or run command');
      if (Object.hasOwn(step, 'uses')) checkUse(step, false, at, sourcePath);
      else if (typeof step.run !== 'string' || !step.run.trim() || !treeReviewed) {
        bad(at, 'run commands require reviewed repository tree contents or a pinned adapter');
      }
    });
  }

  function checkFile(path, kind) {
    if (active.has(path)) bad(path, 'cyclic workflow or action reference');
    if (completed.has(path)) return completed.get(path);
    if (active.size >= 24) bad(path, 'workflow and action nesting exceeds the inspection limit');
    active.add(path);
    const content = document(snapshot.read(path), path);
    if (kind === 'workflow') {
      if (Object.hasOwn(content, 'env') && !treeReviewed) bad(path, 'workflow environment requires reviewed tree contents');
      const jobs = mapping(content.jobs, `${path}.jobs`);
      for (const [name, value] of Object.entries(jobs)) {
        if (!/^[a-zA-Z_][\w-]*$/.test(name)) bad(path, 'invalid job identifier');
        const at = `${path}.jobs.${name}`;
        const job = mapping(value, at);
        if (allowsFailure(job)) bad(at, 'jobs cannot ignore managed artifact failures');
        if (!treeReviewed && ['env', 'environment', 'container', 'services'].some((key) => Object.hasOwn(job, key))) {
          bad(at, 'job environment and custom containers require reviewed tree contents');
        }
        if (Object.hasOwn(job, 'uses')) {
          if (Object.hasOwn(job, 'steps')) bad(at, 'reusable workflow calls cannot also define steps');
          checkUse(job, true, at, path);
        } else checkSteps(job.steps, at, path);
      }
    } else {
      const runs = mapping(content.runs, `${path}.runs`);
      if (runs.using !== 'composite') bad(path, 'local JavaScript and Docker actions require a pinned approved adapter');
      checkSteps(runs.steps, `${path}.runs`, path);
    }
    active.delete(path);
    completed.set(path, content);
    return content;
  }

  const workflows = snapshot.paths.filter((path) => workflowCandidate.test(path));
  for (const path of workflows) {
    if (!workflowFile.test(path)) bad('.github/workflows', 'use supported workflow filenames');
    checkFile(path, 'workflow');
  }
  return { workflows: workflows.length, inspectedFiles: completed.size };
}
