# 0018. Manifest validation: flate renders, kubeconform validates

- Status: Accepted
- Date: 2026-12-12

## Context

Flux applies whatever merges to `main`, and a manifest that does not render or does not match its schema is only discovered when a Kustomization or HelmRelease fails on the cluster. Most of what Flux applies is not in plain files: HelmReleases render charts fetched from OCI and Helm repositories, Kustomizations pull CRDs from upstream Git repositories, and `postBuild` substitutes variables from the SOPS-encrypted `cluster-settings` Secret. Validating the files in git alone misses all of that.

## Decision

- [flate](https://github.com/home-operations/flate) renders every Flux Kustomization and HelmRelease offline, the way the controllers would, fetching their sources. `flate test` fails on any render error, including undefined substitutions (`--strict-substitutions`).
- [kubeconform](https://github.com/yannh/kubeconform) validates the rendered objects in strict mode (unknown fields are errors) against the Kubernetes schemas for the cluster's minor version and CRD schemas from the [Datree CRDs catalog](https://github.com/datreeio/CRDs-catalog). A kind with no schema fails the check rather than being skipped.
- `scripts/manifests/validate.sh` runs both; it is a step of the required `checks` job and `just validate` locally. Both tools are pinned by version and SHA-256, and both schema sources by commit.
- `scripts/manifests/cluster-settings.yaml` supplies placeholder values for the encrypted settings, and the script passes Helm the API versions of the CRDs the cluster installs, which charts read through `.Capabilities.APIVersions`.

## Alternatives considered

- **`kustomize build` and `kubeconform` per directory**: no HelmRelease rendering and no substitutions, so most of the applied objects go unchecked.
- **flux-local**: the established tool for this, now deprecated in favour of flate.
- **`flux build kustomization` and `helm template` scripted per object**: reimplements what flate does and drifts from Flux's behaviour.
- **A server-side dry run against the cluster**: the most faithful, but CI would need credentials for the home cluster.

## Consequences

- Render failures, undefined variables and schema violations fail the pull request instead of a reconciliation.
- A new substituted variable needs a placeholder in `cluster-settings.yaml`, and a new CRD that charts test for needs adding to the API version list.
- A Kubernetes minor upgrade or a CRD version bump updates the pinned schema version or commits in `validate.sh`.
- Validation depends on GitHub, the chart registries and the upstream Git sources being reachable from CI.
