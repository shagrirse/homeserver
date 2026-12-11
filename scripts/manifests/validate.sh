#!/usr/bin/env bash
# Render every Flux Kustomization and HelmRelease offline with flate, the way the
# cluster would, then validate the rendered objects against Kubernetes and CRD
# JSON schemas with kubeconform. Needs flate and kubeconform on PATH.
#
# Flux substitutes ${VAR}s from the SOPS-encrypted cluster-settings Secret, which
# flate cannot decrypt; cluster-settings.yaml supplies placeholder values instead.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"

# The k3s version from provision/roles/k3s/defaults/main.yml, without the +k3sN suffix.
kube_version="1.36.6"
# Kubernetes schemas, published per minor release and pinned to a commit of
# github.com/yannh/kubernetes-json-schema.
schema_version="1.36.0"
k8s_schemas="https://raw.githubusercontent.com/yannh/kubernetes-json-schema/8f3a9bddccbbf525cf0ec3580f752659011e1fa8"
# APIs from CRDs the cluster installs, which charts test with .Capabilities.APIVersions.
# Flux's helm-controller reads them from the cluster; flate has no cluster to ask.
api_versions="monitoring.coreos.com/v1,gateway.networking.k8s.io/v1,cert-manager.io/v1,externaldns.k8s.io/v1alpha1"
# CRD schemas, pinned to a commit of github.com/datreeio/CRDs-catalog.
crd_catalog="https://raw.githubusercontent.com/datreeio/CRDs-catalog/d2e317b7e8745be8edec578f8fab731be1a4a345"

flate_args=(
  --path "$root"
  --base=
  --supply "$here/cluster-settings.yaml"
  --strict-substitutions
  --kube-version "$kube_version"
  --api-versions "$api_versions"
)

flate test "${flate_args[@]}"

# kubeconform reads only files ending in .yaml, .yml or .json.
rendered="$(mktemp --suffix=.yaml)"
trap 'rm -f "$rendered"' EXIT
flate build "${flate_args[@]}" > "$rendered"
if ! grep -q '^kind:' "$rendered"; then
  echo "flate build rendered no objects" >&2
  exit 1
fi

kubeconform \
  -strict \
  -summary \
  -kubernetes-version "$schema_version" \
  -schema-location "$k8s_schemas/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json" \
  -schema-location "$crd_catalog/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  "$rendered"
