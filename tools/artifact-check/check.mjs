import { execFileSync } from 'node:child_process';
import { readFileSync, realpathSync } from 'node:fs';
import { isAbsolute, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkWorkflows, sha } from './workflows.mjs';

const utf8 = new TextDecoder('utf-8', { fatal: true });
const limit = 1024 * 1024;
const digest = /^[a-f0-9]{64}$/;
const repositoryName = /^[\w.-]+\/[\w.-]+$/;
const overridePath = '.github/artifact-policy.json';

function safeGit(directory, args, maxBuffer = 12 * limit) {
  return execFileSync('git', ['--no-replace-objects', '--no-lazy-fetch', '-C', directory, ...args], {
    maxBuffer, timeout: 15_000, stdio: ['ignore', 'pipe', 'pipe'],
  });
}

export function gitSnapshot(directory, commit) {
  if (!sha.test(commit)) throw new Error('Review requires an exact head commit SHA');
  if (utf8.decode(safeGit(directory, ['cat-file', '-t', commit])).trim() !== 'commit') {
    throw new Error('The review SHA must identify a Git commit');
  }
  const tree = utf8.decode(safeGit(directory, ['rev-parse', '--verify', `${commit}^{tree}`])).trim();
  if (!sha.test(tree)) throw new Error('Cannot identify the requested Git tree');
  const listing = utf8.decode(safeGit(directory, ['ls-tree', '-r', '-z', '--full-tree', tree]));
  const entries = new Map();
  for (const entry of listing.split('\0').filter(Boolean)) {
    const header = /^([0-7]{6}) (blob|commit) ([a-f0-9]{40})\t/.exec(entry);
    if (!header) throw new Error('Unexpected Git tree record');
    const path = entry.slice(header[0].length);
    if (entries.has(path)) throw new Error('Duplicate Git tree path');
    if (/^\.github(?:\/workflows)?$/i.test(path)) throw new Error('Workflow directories must be Git trees');
    if (/^\.github\/(?:workflows\/[^/]+\.ya?ml|artifact-policy\.json)$/i.test(path) &&
        !/^\.github\/(?:workflows\/[^/]+\.ya?ml|artifact-policy\.json)$/.test(path)) {
      throw new Error('Use the canonical casing for workflow paths and policy overrides');
    }
    entries.set(path, { mode: header[1], oid: header[3] });
  }
  return {
    tree,
    paths: [...entries.keys()],
    has: (path) => entries.has(path),
    read(path) {
      const entry = entries.get(path);
      if (!entry) return undefined;
      if (!['100644', '100755'].includes(entry.mode)) throw new Error('Workflow and policy sources must be regular Git files');
      return utf8.decode(safeGit(directory, ['cat-file', 'blob', entry.oid], limit));
    },
  };
}

function approvedPolicy(profile, policy, override) {
  if (!policy) throw new Error('The live repository artifact policy variable is missing');
  const verifier = fileURLToPath(new URL('./resolve-policy.ps1', import.meta.url));
  let result;
  try {
    result = execFileSync('pwsh', ['-NoLogo', '-NoProfile', '-NonInteractive', '-File', verifier], {
      input: JSON.stringify({ policy, override, repository: profile.repository, id: profile.repositoryId }),
      encoding: 'utf8', maxBuffer: limit, timeout: 15_000, stdio: ['pipe', 'pipe', 'pipe'],
    });
  } catch (error) {
    const problem = String(error.stderr ?? '').trim();
    throw new Error(`Policy validation failed${problem ? `: ${problem}` : ''}`);
  }
  const resolved = JSON.parse(result);
  if (resolved.digest !== profile.expectedPolicyDigest) throw new Error('The live policy digest differs from the approved binding');
  return resolved;
}

function readProfile(path, repository, id) {
  const profile = JSON.parse(readFileSync(path, 'utf8'));
  if (!repositoryName.test(repository) || !/^[1-9][0-9]*$/.test(id) || profile.repository !== repository ||
      profile.repositoryId !== id || !digest.test(profile.expectedPolicyDigest) ||
      !profile.references || typeof profile.references !== 'object' || Array.isArray(profile.references) ||
      (profile.reviewedTree !== undefined && !sha.test(profile.reviewedTree))) {
    throw new Error('The trusted review profile must identify the target repository and approved policy digest');
  }
  return profile;
}

async function loadWorkflow(ref) {
  const [address, commit] = ref.split('@');
  const [owner, repository, ...path] = address.split('/');
  const url = `https://raw.githubusercontent.com/${owner}/${repository}/${commit}/${path.join('/')}`;
  const response = await fetch(url, { signal: AbortSignal.timeout(10_000), redirect: 'error' });
  if (!response.ok || !response.body) throw new Error(`Cannot verify approved workflow ${ref} (HTTP ${response.status})`);
  const chunks = [];
  let size = 0;
  for await (const chunk of response.body) {
    size += chunk.length;
    if (size > limit) throw new Error(`Approved workflow ${ref} exceeds the size limit`);
    chunks.push(chunk);
  }
  return utf8.decode(Buffer.concat(chunks));
}

export async function inspectCommit(args, livePolicy) {
  const [directory, commit, profilePath, repository, id, ...extra] = args;
  if (!directory || !commit || !profilePath || !repository || !id || extra.length) {
    throw new Error('Usage: node cli.mjs <git-directory> <head-sha> <trusted-profile.json> <owner/repo> <repo-id>');
  }
  const gitDirectory = realpathSync(directory);
  const trustedPath = realpathSync(profilePath);
  const fromGitDirectory = relative(gitDirectory, trustedPath);
  if (!isAbsolute(fromGitDirectory) && !fromGitDirectory.startsWith(`..${sep}`)) {
    throw new Error('The trusted review profile must be outside the candidate directory');
  }
  const profile = readProfile(trustedPath, repository, id);
  const snapshot = gitSnapshot(gitDirectory, commit);
  const policy = approvedPolicy(profile, livePolicy, snapshot.read(overridePath));
  const workflows = new Map();
  for (const [ref, approval] of Object.entries(profile.references)) {
    if (['workflow', 'managed-workflow'].includes(approval)) {
      if (!/^[\w.-]+\/[\w.-]+\/\.github\/workflows\/[\w.-]+\.ya?ml@[a-f0-9]{40}$/.test(ref) ||
          !ref.split('/').slice(0, 2).every((part) => part !== '.' && part !== '..')) {
        throw new Error('A trusted workflow approval requires its public repository, path and exact commit');
      }
      workflows.set(ref, await loadWorkflow(ref));
    }
  }
  const checked = checkWorkflows({ snapshot, approvals: profile, classes: new Set(policy.classes),
    readApprovedWorkflow: (ref) => workflows.get(ref) });
  return { repository, repositoryId: id, commit, policy: policy.digest, effectivePolicy: policy.effectiveDigest, ...checked };
}
