import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { gitSnapshot } from './check.mjs';
import { checkWorkflows } from './workflows.mjs';

const workflow = '.github/workflows/test.yml';
const exact = '1234567890abcdef1234567890abcdef12345678';
const tree = '9876543210abcdef9876543210abcdef98765432';
const uploader = `The-Running-Dev/SubZeroDev.GitHub.ActionTemplates/actions/artifact-upload@${exact}`;
const checkout = `actions/checkout@${exact}`;
const docker = `docker/build-push-action@${exact}`;
const cleanup = `The-Running-Dev/SubZeroDev.GitHub.ActionTemplates/actions/artifact-cleanup@${exact}`;
const template = `The-Running-Dev/SubZeroDev.GitHub.ActionTemplates/.github/workflows/dotnet.yml@${exact}`;
const references = { [uploader]: 'upload', [cleanup]: 'cleanup', [checkout]: 'action', [docker]: 'action', [template]: 'managed-workflow' };
const classes = new Set(['IntermediateHandoff', 'AcceptanceEvidence']);
const steps = (body) => `on: pull_request\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n${body}`;

function verify(files, options = {}) {
  const sources = new Map(Object.entries(files));
  const snapshot = { tree, paths: [...sources.keys()], has: (path) => sources.has(path), read: (path) => sources.get(path) };
  return checkWorkflows({ snapshot, approvals: { references, workflowPathInputs: { [template]: ['artifacts'] }, ...options.approvals }, classes,
    readApprovedWorkflow: () => options.approvedWorkflow });
}

const governedUpload = `      - uses: ${uploader}
        with:
          classification: IntermediateHandoff
          name: msi
          paths: out/installer.msi
          status: \${{ job.status }}
          managed-policy: \${{ vars.SUBZERODEV_ARTIFACT_POLICY }}`;

test('no workflows and a governed workflow both report a result', () => {
  assert.deepEqual(verify({ 'README.md': 'Documentation' }), { workflows: 0, inspectedFiles: 0 });
  assert.deepEqual(verify({ [workflow]: steps(governedUpload) }), { workflows: 1, inspectedFiles: 1 });
});

test('direct native transports and malformed steps are refused when parsed as YAML', () => {
  assert.throws(() => verify({ [workflow]: steps(`      - { uses: "actions/upload-artifact@${exact}" }`) }), /governed artifact adapter/);
  assert.throws(() => verify({ [workflow]: steps(`      - uses: actions/upload-pages-artifact@${exact}`) }), /governed artifact adapter/);
  assert.throws(() => verify({ [workflow]: steps(`      - uses: ${checkout}\n        uses: ${uploader}`) }), /ambiguous YAML/);
  assert.throws(() => verify({ [workflow]: steps(`      - uses: ${checkout}\n        run: echo hello`) }), /exactly one/);
});

test('moving and unapproved references and unverified executable steps fail closed', () => {
  assert.throws(() => verify({ [workflow]: steps('      - uses: actions/checkout@main') }), /immutable reference/);
  assert.throws(() => verify({ [workflow]: steps(`      - uses: example/opaque@${exact}`) }), /exact revision/);
  assert.throws(() => verify({ [workflow]: steps('      - run: echo hello') }), /reviewed repository tree/);
  assert.throws(() => verify({ [workflow]: steps(`      - uses: ${checkout}\n        with:\n          persist-credentials: false`) }), /opaque action/);
  assert.doesNotThrow(() => verify({ [workflow]: steps('      - run: echo hello') }, { approvals: { reviewedTree: tree } }));
});

test('managed uploads require the central variable, clear class and safe paths', () => {
  assert.throws(() => verify({ [workflow]: steps(governedUpload.replace('vars.SUBZERODEV_ARTIFACT_POLICY', 'inputs.policy')) }), /central artifact policy/);
  assert.throws(() => verify({ [workflow]: steps(governedUpload.replace('IntermediateHandoff', 'Unknown')) }), /classification/);
  assert.throws(() => verify({ [workflow]: steps(governedUpload.replace('out/installer.msi', '../outside.msi')) }), /workspace-relative/);
  assert.throws(() => verify({ [workflow]: steps(`${governedUpload}\n          managed: false`) }), /central retention/);
  assert.throws(() => verify({ [workflow]: steps(`${governedUpload}\n          transport: \${{ inputs.transport }}`) }), /approved transport/);
  assert.throws(() => verify({ [workflow]: steps(governedUpload.replace('out/installer.msi', '|\n            public\n            dist') + '\n          transport: pages') }), /one site path/);
  assert.throws(() => verify({ [workflow]: steps(governedUpload.replace('        with:', '        continue-on-error: true\n        with:')) }), /cannot ignore failure/);
  assert.throws(() => verify({ [workflow]: steps(governedUpload).replace('    steps:', '    continue-on-error: true\n    steps:') }), /cannot ignore managed artifact failures/);
});

test('container actions outside the pinned adapter require record uploads to be disabled', () => {
  assert.throws(() => verify({ [workflow]: steps(`      - uses: ${docker}`) }), /disable the build-record/);
  assert.doesNotThrow(() => verify({ [workflow]: steps(`      - uses: ${docker}\n        env:\n          DOCKER_BUILD_RECORD_UPLOAD: 'false'`) }));
});

test('recursively validates same-commit composite actions and workflow contracts', () => {
  const helper = '.github/workflows/shared.yml';
  const caller = `on: pull_request\njobs:\n  nested:\n    uses: ./${helper}`;
  const called = steps('      - uses: $/actions/stage').replace('on: pull_request', 'on: workflow_call');
  const action = 'actions/stage/action.yml';
  const composite = `runs:\n  using: composite\n  steps:\n    - uses: ${checkout}`;
  const snapshot = { [workflow]: caller, [helper]: called, [action]: composite };
  assert.deepEqual(verify(snapshot), { workflows: 2, inspectedFiles: 3 });
  assert.throws(() => verify({ ...snapshot, [helper]: `${called}\n        continue-on-error: true` }), /local composite actions cannot ignore failure/);
  assert.throws(() => verify({ ...snapshot, [action]: composite.replace(checkout, '$/actions/stage') }), /cyclic/);
  assert.throws(() => verify({ ...snapshot, [action]: composite.replace(checkout, `actions/upload-artifact@${exact}`) }), /governed artifact adapter/);
  assert.throws(() => verify({ ...snapshot, [workflow]: `${caller}\n    with:\n      missing: true` }), /unknown reusable workflow input/);
});

test('approved managed workflow calls are validated against the reviewed workflow declaration', () => {
  const base = `on: pull_request\njobs:\n  checked:\n    uses: ${template}\n    with:`;
  const approvedWorkflow = 'on:\n  workflow_call:\n    inputs:\n      artifact-managed:\n        type: boolean\n        required: true\n      artifacts:\n        type: string\n      script:\n        type: string';
  assert.doesNotThrow(() => verify({ [workflow]: `${base}\n      artifact-managed: true` }, { approvedWorkflow }));
  assert.throws(() => verify({ [workflow]: `${base}\n      artifact-managed: false` }, { approvedWorkflow }), /artifact-managed to true/);
  assert.throws(() => verify({ [workflow]: `${base}\n      artifact-managed: 'true'` }, { approvedWorkflow }), /wrong type/);
  const compliant = `${base}\n      artifact-managed: true\n      artifacts: out/packages`;
  assert.doesNotThrow(() => verify({ [workflow]: compliant }, { approvedWorkflow }));
  assert.throws(() => verify({ [workflow]: compliant }, { approvedWorkflow, approvals: { workflowPathInputs: {} } }), /reviewed list/);
  assert.throws(() => verify({ [workflow]: compliant.replace('out/packages', '${{ inputs.path }}') }, { approvedWorkflow }), /workspace-relative/);
  assert.throws(() => verify({ [workflow]: `${compliant}\n      script: build` }, { approvedWorkflow }), /exact reviewed tree/);
});

test('only the exact reviewed template tree may contain the native transport inside its upload adapter', () => {
  const adapter = 'actions/artifact-upload/action.yml';
  const source = readFileSync(new URL(`../../${adapter}`, import.meta.url), 'utf8');
  const pins = Object.fromEntries([...source.matchAll(/uses: (actions\/[^@\s]+@[a-f0-9]{40})/g)].map(([, ref]) => [ref, 'action']));
  const trusted = { repository: 'The-Running-Dev/SubZeroDev.GitHub.ActionTemplates', reviewedTree: tree,
    allowLocalArtifactAdapter: true, references: pins };
  const snapshot = { [workflow]: steps('      - uses: $/actions/artifact-upload'), [adapter]: source };
  assert.doesNotThrow(() => verify(snapshot, { approvals: trusted }));
  assert.throws(() => verify(snapshot, { approvals: { ...trusted, repository: 'owner/repo' } }), /governed artifact adapter/);
  assert.throws(() => verify({ ...snapshot, [workflow]: steps(`      - uses: actions/upload-artifact@${exact}`) }, { approvals: trusted }), /governed artifact adapter/);
});

test('cleanup requires the exact reviewed contract and receipt sources', () => {
  const step = `      - uses: ${cleanup}
        with:
          managed-policy: \${{ vars.SUBZERODEV_ARTIFACT_POLICY }}
          token: \${{ github.token }}
          contract: fixture contract
          receipts: fixture receipts`;
  assert.doesNotThrow(() => verify({ [workflow]: steps(step) }, { approvals: { reviewedTree: tree } }));
  assert.throws(() => verify({ [workflow]: steps(step.replace('        with:', '        continue-on-error: true\n        with:')) }, {
    approvals: { reviewedTree: tree },
  }), /managed artifact operations cannot ignore failure/);
  assert.throws(() => verify({ [workflow]: steps(step.replace('fixture contract', 'changed contract')) }, {
    approvals: { reviewedTree: exact },
  }), /exact reviewed tree/);
});

function canonical(value) {
  return typeof value === 'object' && value !== null
    ? Object.fromEntries(Object.keys(value).sort().map((key) => [key, canonical(value[key])]))
    : value;
}

test('CLI validates an exact committed tree, live policy and local override as data', (t) => {
  const fixture = mkdtempSync(join(tmpdir(), 'subzerodev-artifact-check-'));
  t.after(() => rmSync(fixture, { recursive: true, force: true }));
  const dir = join(fixture, 'candidate');
  mkdirSync(dir);
  const git = (...args) => execFileSync('git', ['-C', dir, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  git('init', '--quiet');
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'fixture@example.com');
  git('config', 'commit.gpgsign', 'false');
  mkdirSync(join(dir, '.github', 'workflows'), { recursive: true });
  const override = join(dir, '.github', 'artifact-policy.json');
  const policy = readFileSync(new URL('../../tests/fixtures/artifact-policy.json', import.meta.url), 'utf8');
  const expectedPolicyDigest = createHash('sha256').update(JSON.stringify(canonical(JSON.parse(policy)))).digest('hex');
  const profile = join(fixture, 'profile.json');
  const writeProfile = (expected) => writeFileSync(profile, JSON.stringify({ repository: 'owner/repo', repositoryId: '123',
    expectedPolicyDigest: expected, references: { [uploader]: 'upload' } }));
  writeProfile(expectedPolicyDigest);
  writeFileSync(join(dir, workflow), steps(governedUpload));
  writeFileSync(override, JSON.stringify({ SchemaVersion: 1, Classes: { IntermediateHandoff: { RetentionDays: 2 } } }));
  git('add', workflow, '.github/artifact-policy.json');
  git('commit', '--quiet', '-m', 'Compliant fixture');
  const first = git('rev-parse', 'HEAD');
  assert.deepEqual(gitSnapshot(dir, first).paths, ['.github/artifact-policy.json', workflow]);
  assert.throws(() => gitSnapshot(dir, git('rev-parse', 'HEAD^{tree}')), /identify a Git commit/);
  writeFileSync(override, JSON.stringify({ SchemaVersion: 1, Classes: { IntermediateHandoff: { RetentionDays: 90 } } }));
  git('add', '.github/artifact-policy.json');
  git('commit', '--quiet', '-m', 'Invalid fixture override');
  const second = git('rev-parse', 'HEAD');
  const cli = fileURLToPath(new URL('./cli.mjs', import.meta.url));
  const invoke = (commit, livePolicy, trustedProfile = profile) => spawnSync(process.execPath, [cli, dir, commit, trustedProfile, 'owner/repo', '123'], {
    encoding: 'utf8', env: { ...process.env, SUBZERODEV_ARTIFACT_POLICY: livePolicy },
  });
  const green = invoke(first, policy);
  assert.equal(green.status, 0, green.stderr);
  const result = JSON.parse(green.stdout);
  assert.equal(result.commit, first);
  assert.equal(result.repositoryId, '123');
  assert.notEqual(result.policy, result.effectivePolicy);
  assert.match(invoke(first, policy, override).stderr, /outside the candidate directory/);
  assert.match(invoke(second, policy).stderr, /outside the centrally approved bounds/);
  assert.match(invoke(first, '').stderr, /repository artifact policy variable is missing/);
  writeProfile('0'.repeat(64));
  assert.match(invoke(first, policy).stderr, /differs from the approved binding/);
});
