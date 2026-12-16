# Canonical templates repository bootstrap

| Item | Reviewed baseline |
|---|---|
| Governance | `The-Running-Dev/SubZeroDev.GitHub` S1 merge `9ef8796a7f8ed801b387423720f3e057cd7711f6` |
| Target | Public `The-Running-Dev/SubZeroDev.GitHub.ActionTemplates`, owner ID `403682` |
| Source | Public `The-Running-Dev/GitHub-ActionTemplates`, repository ID `1049812876` |
| Seed | `refs/heads/main` at `242f7aa5b78fa9c0975b5936433505678e548472` |
| Legacy policy PR | [#74](https://github.com/The-Running-Dev/GitHub-ActionTemplates/pull/74) at `266a2d2764a040b3fe7caae2015f613202ee3198` |

The authenticated inventory returned HTTP 404 for the exact target on 2026-12-16.
Reconfirm vacancy and create permission with the state-host identity before planning.
GitHub requires Actions consumers to use the exact providing repository name. The old
endpoint keeps its branches, tags, issues, PRs and releases. Seed only the canonical
`main` ref with its existing commit ancestry. The legacy inventory below includes
peeled annotated tag targets. [GitHub repository rename behavior](https://docs.github.com/en/repositories/creating-and-managing-repositories/renaming-a-repository)

## Preparation and approval

1. Use the existing encrypted SubZeroDev.GitHub state on its recorded host. Verify clean
   governance main at S1 or a subsequently approved SHA, state backup and recovery
   access, active personal owner ID and correct GitHub provider identity. Run
   `npm run check:adoption` and inspect the target across definitions, adoptions,
   exclusions, progress records and GitHub. Read actual native retention and account
   ceilings before any policy binding.
2. Verify a fresh, isolated seed checkout has exactly the SHA above at local
   `refs/heads/main`. Clone only the `main` branch with `--single-branch --no-tags`,
   then remove the seed checkout's `origin` remote. Review the inherited push workflows
   for that commit before any push. Keep the S2 slice checkout separate.
   The seed's `lint.yml` and `self-test.yml` run on the initial `main` push. The
   inherited weekly `drift.yml` requires a canonical `vX.Y.Z` tag, so its reports
   are unavailable until a separately approved release establishes that baseline.
   Use governance's read-only policy inventory during bootstrap. The release
   workflow runs on new version tags and updates the canonical major tag. The seed
   itself carries no tag and does not trigger a release.
3. Before planning creation, verify the trusted S3 check context and integration
   and the sequence for publishing the approved policy binding. Use a clean
   governance revision with the reviewed bootstrap commands. Run the creation
   preview against the isolated seed checkout on the state host.

   ```powershell
   $seedSha = '242f7aa5b78fa9c0975b5936433505678e548472'
   node scripts/new-repository.ts --name SubZeroDev.GitHub.ActionTemplates --owner The-Running-Dev --visibility public --description 'Shared GitHub Actions and reusable workflows' --required-check $trustedContextAndIntegration --path $seedCheckout --seed-head $seedSha --save-plan
   ```

4. Present the exact target, retained plan digest, prerequisite evidence and
   recovery steps to Ben. After approval, repeat the creation command with
   `--apply-plan $approvedCreationSha` in place of `--save-plan`. The guard
   verifies vacancy and applies the retained plan, creates the disabled Main
   ruleset, and seeds only the approved `main` ref. Record the assigned repository
   and ruleset IDs and confirm the readbacks for identity, visibility and SHA.
5. Submit the definition and adoption record via the governance guard. Confirm the
   trusted check and the approved policy binding on the seeded repository. Preview
   activation and present this separate retained plan for approval.

   ```powershell
   node scripts/new-repository.ts --name SubZeroDev.GitHub.ActionTemplates --owner The-Running-Dev --activate-main --seed-head $canonicalMainSha --save-plan
   ```

   After approval replace `--save-plan` with `--apply-plan $approvedActivationSha`.
   Verify that the exact Main ruleset is active with the approved check, then submit
   the S2 slice as an ordinary PR in the canonical repository.
6. Design the canonical CI bootstrap with S3. Use a fixture-only canary to exercise the
   exact S2 implementation and the trusted checker before production binding. The
   canonical self-test expects managed policy based on repository identity. The
   approved binding and protected check must take effect together at first activation.
   Record the exact hosted template ref and evidence before migrating any caller.
   Legacy adoption and native retention changes each need their own reviewed scope.

## Verification and recovery

- Verify both current owner IDs, the target repository and ruleset IDs, the committed
  definitions and adoption record, native retention readbacks and the central digest.
  Run the existing fixture workflows on their supported platforms, including npm and
  Electron dry runs, .NET and PowerShell, Pages, Node handoffs and the tested image.
  Exercise the optional paths with explicit dispatch on fixture data only.
- Confirm repo initialization, required checks and policy activation as separate
  results. Resolve every PR review conversation and use the exact-head merge guard.
  Pin consumers only to the independently reviewed canonical commit.
- On partial provisioning, stop at the known step, read back the remote and state,
  and record progress. Preserve the existing repository identities, both endpoints
  and the seed. Recover the exact missing guarded step from fresh evidence. If later
  consumer rollout needs reversal, revert that consumer's change through review to
  its prior approved immutable pin and preserve existing required protections.
- Keep cleanup disabled in all workflows until a trusted checker can prove contract
  and receipt provenance and the FileManager pilot has separate authorization.

## Legacy ref inventory

Measured on 2026-12-16. Only the listed legacy `refs/heads/main` maps to canonical
`refs/heads/main` for the seed. All refs shown remain at their original endpoint.

```text
266a2d2764a040b3fe7caae2015f613202ee3198 refs/heads/ci/artifact-retention-policy
a37225f9e3479bfdf112cb77c7267c5a6a01902e refs/heads/feat/electron-package
61ee45a45e9b70f2636bf693115e97125d3e4d89 refs/heads/feat/npm-verify-published
242f7aa5b78fa9c0975b5936433505678e548472 refs/heads/main
087525015b9cebd4606da4997377d5d1e489b83c refs/heads/release-2.6.0
d36aa98c2baaf4b5600dcea0a0007f4aa2b0b098 refs/heads/release-2.7.0
1fb5c5888477f21d1c3d86cfc9fac9fb537c11d1 refs/tags/v0
8e8080e1e9a3f0dfbbd977acc4ffb731656b197b refs/tags/v0.1.0
9122fb227f6a476d603e607428b353bd7210d25d refs/tags/v0.1.0^{}
e261e205e47c818e0c9ca45c00aeed96239d3b17 refs/tags/v0.2.0
8c4b40012d72abffdee971d854193db33463d940 refs/tags/v0.2.0^{}
5f5c5f262976513e28da6df03da262fe387aa5e5 refs/tags/v0.3.0
418b054eec6ac39d39b8d4a6c61e249795d872aa refs/tags/v0.4.0
b36876c866b69612d27d1eba9aa104d6a7359a01 refs/tags/v0.5.0
87922f17e4c776cc36a7de8f2730dbe33937601a refs/tags/v0.5.0^{}
93d36a9eff882b10923b26c97549629790ef0ac7 refs/tags/v0.5.1
d09ede6f01299aea5d0395ca454da21ac900bcc0 refs/tags/v0.6.0
17a9814b3f3e58699be0a36440aa0516dce064fe refs/tags/v0.6.0^{}
06d6be135c91fbd16122b12f81e0707424f6fa08 refs/tags/v0.7.0
1fb4a493682377f1d0c591e828c865c92735597e refs/tags/v0.7.0^{}
9dd317bd904ad7a7c0b2cc5c735593fb0bddf756 refs/tags/v0.7.1
66ebd958c4e1372e80c5cfe30df4170e9728850b refs/tags/v0.8.0
17147facf1bb977c5060369f2f143b7c3ae1cf1e refs/tags/v0.8.1
7d10cfca4f0cc0776cca955bebd452ecb6182a8c refs/tags/v0.8.2
94f12f4a47f8e744b8ba333f4df7639192457b64 refs/tags/v0.8.3
1fb5c5888477f21d1c3d86cfc9fac9fb537c11d1 refs/tags/v0.8.4
a37fe8c931321d1865cdaeed1eededb5f9f2f6e8 refs/tags/v1
fca11222d4af2e316450a16de4c5804b3858f2a0 refs/tags/v1.0.0
a37fe8c931321d1865cdaeed1eededb5f9f2f6e8 refs/tags/v1.1.0
242f7aa5b78fa9c0975b5936433505678e548472 refs/tags/v2
1c3b5f76554aca455cd4a284c4e473edd21c0d72 refs/tags/v2.0.0
3af51439be4ca455ebeb297ab2f5c2feb5c442ce refs/tags/v2.1.0
c71f9720badd37b94b96da0c77633acc3a113647 refs/tags/v2.2.0
f75753f45f87d22d9bf869e379e51a5563b99a7f refs/tags/v2.3.0
7397104b4461c2e143e2d84ca264640ffe732013 refs/tags/v2.4.0
a5f124ede36c9e823fc8a7092c791a662cb5b016 refs/tags/v2.4.1
ffa76bffcfe6277cfb136c263efa8c1eec34158d refs/tags/v2.5.0
27aea850ab70f5af29d7258245944ef9c0b56876 refs/tags/v2.6.0
242f7aa5b78fa9c0975b5936433505678e548472 refs/tags/v2.7.0
```
