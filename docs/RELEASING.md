# Releasing Camera Light Tray

Releases are GitHub Releases only. The manually dispatched **Release** workflow
builds a Native AOT x64 + ARM64 `.msixbundle`, signs it with Azure Artifact
Signing, attests every asset and publishes an immutable GitHub Release. There is
no Microsoft Store submission and no auto-update channel; users download the
bundle from the release page (see the README's [Install](../README.md#install)).

## What a release contains

| Asset | Purpose |
|---|---|
| `CameraLightTray-<version>.msixbundle` | Signed x64 + ARM64 app package. Depends on `Microsoft.WindowsAppRuntime.2` (2.5.1 or later), which users install separately |
| `CameraLightTray-<version>-symbols.zip` | Native symbols (PDBs) for both architectures |
| `SHA256SUMS` | SHA-256 of the other assets |
| `release.json` | Version, source commit, workflow run, identity, preview flag and `signed: true` |

Every asset is covered by a GitHub artifact attestation. Once published, the
release (tag and assets) is immutable, so a bad release is superseded by a new
version, never edited.

## One-time setup

### Azure Artifact Signing

1. Create an Artifact Signing account and a **Public Trust** certificate profile
   whose validated subject matches `MSIX_PUBLISHER` below exactly. A bundle is
   only installable when its manifest `Publisher` equals the signing certificate
   subject.
2. Create a Microsoft Entra application (or user-assigned managed identity) for
   the workflow and assign it **Artifact Signing Certificate Profile Signer** on
   the certificate profile.
3. Add a federated credential (issuer `https://token.actions.githubusercontent.com`,
   audience `api://AzureADTokenExchange`) with this subject. The repository uses
   immutable subject claims, so the subject includes the owner and repository IDs:

   ```text
   repo:DamianEdwards@249088/camera-light-tray@1443705570:environment:release
   ```

No client secret or certificate is stored in GitHub; the workflow signs with a
short-lived OIDC token.

### GitHub repository

- **Environment `release`**: required reviewer `DamianEdwards` (self-review
  allowed), deployment branches limited to `main`.
- **Environment variables** on `release` (they are not secret):

  | Variable | Value |
  |---|---|
  | `MSIX_IDENTITY_NAME` | `DamianEdwards.CameraLightTray` |
  | `MSIX_PUBLISHER` | `CN=Damian Edwards, O=Damian Edwards, L=Issaquah, S=Washington, C=US` |
  | `MSIX_PUBLISHER_DISPLAY_NAME` | `Damian Edwards` |

- **Environment secrets** on `release`:

  ```powershell
  foreach ($name in 'AZURE_CLIENT_ID', 'AZURE_TENANT_ID', 'AZURE_SUBSCRIPTION_ID',
      'AZURE_SIGNING_ENDPOINT', 'AZURE_SIGNING_ACCOUNT', 'AZURE_CERT_PROFILE') {
      gh secret set $name --env release --repo DamianEdwards/camera-light-tray
  }
  ```

  `AZURE_SIGNING_ENDPOINT` is the regional endpoint of the signing account, for
  example `https://eus.codesigning.azure.net`.
- **Immutable releases** enabled (Settings > General, or
  `gh api -X PUT repos/DamianEdwards/camera-light-tray/immutable-releases`). The
  workflow's last step, `gh release verify`, fails if a published release is not
  immutable, so enable this before the first release.
- A branch ruleset on `main` that requires the **Verification** check.
- Actions are pinned to full commit SHAs (the repository requires it);
  Dependabot proposes updates.

The package identity name and publisher are permanent for users: changing either
is treated by Windows as a different app, with separate data and no in-place
upgrade. The package family name is `DamianEdwards.CameraLightTray_<hash>`.

## Cut a release

1. Merge changes to `main` and wait for **Verify** to pass on the exact commit
   you want to release. The workflow refuses to run unless the latest Verify run
   for that commit, including its **Verification** job, succeeded.
2. Prefer a **preview first** for anything that changes the package, signing or
   package-identity behavior: the hosted runners cannot exercise camera sensors,
   the Windows startup task or package enumeration on real hardware, so install
   the signed preview and run through the README's first-run steps before
   cutting a stable release.
3. Run **Actions > Release > Run workflow** from `main`:

   | Input | Choices | Default |
   |---|---|---|
   | `bump` | `Major`, `Minor`, `Patch` | `Minor` |
   | `prerelease` | true / false | false |

4. The **Select version** job prints the plan in its summary. Approve the
   **Build, sign and publish** job in the `release` environment when you are
   satisfied.

### Versioning

- The baseline is the **highest published release** (previews included, drafts
  excluded). With no release, the baseline is `0.0.0`.
- `Major` increments the first component and resets the rest, `Minor`
  increments the second and resets the third, `Patch` increments the third.
  Tags are `v<major>.<minor>.<patch>`; the MSIX version is `<major>.<minor>.<patch>.0`.
- Each component must be at most 65535 (an MSIX limit).
- A selection is refused when any existing tag, release, draft or preview has
  the same or a higher version. Previews count toward the baseline, so a stable
  release after `v0.3.0` (preview) is `v0.3.1` or higher.
- The plan is saved as the `release-plan-<run id>` artifact before anything is
  built. Reruns of the same run reuse it and never recompute versions.

### What the workflow does

1. **Select version**: validates the inputs, computes and saves the plan.
2. **Build, sign and publish** (after approval):
   1. Checks it is running on `main`, that the identity variables and signing
      secrets are present, that the development identity is not used, that the
      source commit passed Verify, and that the tag and release are free.
   2. Builds the Native AOT bundle with the release identity
      (`tools\package.ps1`) and validates it.
   3. Signs the bundle with Azure Artifact Signing (SHA-256, RFC 3161
      timestamp) and re-validates the package with `signtool verify`.
   4. Writes `release.json` and `SHA256SUMS` and attests every asset.
   5. Tags the source commit, creates a **draft** release, uploads the assets,
      downloads them again and checks hashes, attestations and the signature.
   6. Publishes the release (as a preview with `latest` unchanged when
      `prerelease` is true) and verifies the immutable release attestation.

### If a run fails

- Before publication: re-run the failed or all jobs of the same run. The saved
  plan is reused, an existing tag at the same commit and the draft are
  resumed, and uploads are replaced. Never edit a draft by hand.
- To abandon a failed run, delete the draft release and its tag
  (`gh release delete v<version> --cleanup-tag --yes`) and dispatch a new run.
  A new dispatch is otherwise refused because the tag already exists.
- After publication, re-running all jobs only confirms the release was
  published by that run and skips the build; re-running just the failed job is
  refused because the release is already public. A published release cannot be
  altered; publish a newer version instead.

## Verify a release

```powershell
gh release verify v<version> --repo DamianEdwards/camera-light-tray
gh release verify-asset v<version> .\CameraLightTray-<version>.msixbundle --repo DamianEdwards/camera-light-tray
gh attestation verify .\CameraLightTray-<version>.msixbundle --repo DamianEdwards/camera-light-tray
(Get-AuthenticodeSignature .\CameraLightTray-<version>.msixbundle).SignerCertificate.Subject
```

`gh attestation verify` also works for the symbols archive, `SHA256SUMS` and
`release.json`. The signer subject should match `MSIX_PUBLISHER`.

## Rehearse locally

```powershell
.\tools\verify.ps1 -NativeTests
.\tools\package.ps1 -Version 0.1.0
```

This produces an **unsigned** bundle with the development identity in
`artifacts\release`; it cannot be installed. Use `-Architecture x64` when the
ARM64 build tools are not installed. See the README's Development section for
the packaged smoke test.
