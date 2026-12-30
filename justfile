# Task runner. `just` lists recipes.
default:
    @just --list

# Run every pre-commit check on the whole tree
lint:
    pre-commit run --all-files

# Render the Flux manifests and validate them against their schemas (needs flate and kubeconform)
validate:
    scripts/manifests/validate.sh

# Scan the full git history for secrets
scan-history:
    git fetch origin '+refs/pull/*/head:refs/remotes/origin/pr/*'
    pre-commit run --hook-stage manual gitleaks-history

# Run the regression test of the secret checks
test-secrets:
    pre-commit run --hook-stage manual secrets-selftest

# Plan or apply the Grafana Cloud configuration (action: plan or apply)
grafana-cloud action:
    sops exec-env grafana-cloud/secrets.sops.env 'scripts/grafana-cloud/run.sh {{ action }}'

# Test that the Grafana Cloud wrapper prints no private values
test-grafana-cloud:
    scripts/grafana-cloud/test.sh

# Install the Ansible collections the playbooks need
provision-deps:
    cd provision && ansible-galaxy collection install -r requirements.yml

# Fail fast instead of letting Ansible match no hosts and exit 0
[private]
require-inventory:
    @test -f provision/inventory.yml || { echo "provision/inventory.yml is missing; copy inventory.example.yml and fill it in" >&2; exit 1; }

# Dry-run the node provisioning
provision-check *args: require-inventory
    cd provision && ansible-playbook playbooks/site.yml --check --diff {{ args }}

# Provision the node (idempotent)
provision *args: require-inventory
    cd provision && ansible-playbook playbooks/site.yml {{ args }}

# Fetch the cluster kubeconfig to ~/.kube/homeserver.yaml
kubeconfig: require-inventory
    cd provision && ansible-playbook playbooks/kubeconfig.yml
