# Secrets with SOPS and age

All secrets are committed encrypted with [SOPS](https://github.com/getsops/sops) using [age](https://github.com/FiloSottile/age) keys. Plaintext never enters git. [.sops.yaml](../../.sops.yaml) decides who can read what:

| Files | Readable by |
| --- | --- |
| `provision/*.sops.yaml` | Personal key |
| `kubernetes/**/*.sops.yaml`, `kubernetes/**/*.sops.env` | Personal key and cluster key (Flux decrypts in-cluster) |
| `grafana-cloud/*.sops.env` | Personal key and Grafana Cloud CI key ([runbook](grafana-cloud.md)) |

Why the cluster has its own key: [ADR 0004](../adr/0004-cluster-age-key.md).

## Personal key

- Lives at `~/.config/sops/age/keys.txt` (mode 600) and is never committed.
- Back it up in at least two places outside this repo, for example a password manager entry and an offline copy. It decrypts everything, including the cluster key, so losing it means re-creating every secret.
- Rotation: generate a new key, add it to `keys.txt` beside the old one, replace the old public key in `.sops.yaml`, then run `sops updatekeys <file>` and `sops rotate -i <file>` on every `*.sops.yaml` and `*.sops.env`. `updatekeys` alone keeps each file's data key, which the old key can still read from git history. Remove the old key from `keys.txt` afterwards.

## Cluster key

- The private key is the `flux_age_key` entry in `provision/secrets.sops.yaml`. The `flux` Ansible role installs it as the `flux-system/sops-age` Secret.
- Its public key is the second recipient of the `kubernetes/` rule.
- Rotation, which pipes the new key straight into the secrets file without printing it:

  ```sh
  key=$(age-keygen 2>/dev/null)
  printf '%s\n' "$key" | age-keygen -y      # new public key
  printf '%s\n' "$key" | jq -Rs . \
    | sops set --value-stdin provision/secrets.sops.yaml '["flux_age_key"]'
  unset key
  ```

  Replace the old public key in `.sops.yaml`, run `sops updatekeys <file>` and `sops rotate -i <file>` on every `kubernetes/**/*.sops.yaml` and `kubernetes/**/*.sops.env`, open a PR, and after the merge run `just provision --tags flux`.

## Deploy key

Flux pulls this repo over SSH with a read-only deploy key named `flux-homeserver`.

- The private key is the `flux_deploy_key` entry in `provision/secrets.sops.yaml`. The `flux` Ansible role installs it, with GitHub's host key, as the `flux-system/flux-system` Secret.
- The public key is registered on the repository, read-only.
- Creation and rotation are the same procedure. The private key exists on disk only between `ssh-keygen` and `shred`:

  ```sh
  d=$(mktemp -d) && chmod 700 "$d"
  ssh-keygen -q -t ed25519 -N '' -C flux-homeserver -f "$d/k"
  jq -Rs . < "$d/k" \
    | sops set --value-stdin provision/secrets.sops.yaml '["flux_deploy_key"]'
  gh repo deploy-key add "$d/k.pub" --title flux-homeserver
  shred -u "$d/k" && rm -rf "$d"
  ```

  Open a PR with the secrets file, and after the merge run `just provision --tags flux`. Once `flux get sources git` shows the repository `Ready`, delete the old key with `gh repo deploy-key list` and `gh repo deploy-key delete <id>`.
- Rotate it whenever the secrets file or the cluster may have leaked, and if GitHub rotates its host key, update `flux_github_known_hosts` in `provision/roles/flux/defaults/main.yml` from
  <https://api.github.com/meta>.

## Redaction rules

Values that must not appear in git, such as the real domain, LAN ranges and the hostname, are caught by extra gitleaks rules kept outside the repo, since the rules contain those values. The file is `$(git rev-parse --git-common-dir)/gitleaks-redact.toml`, extends `.gitleaks.toml` and holds one rule per value, with generic ids:

```toml
[extend]
path = ".gitleaks.toml"

[[rules]]
id = "redact-domain"
description = "real domain"
regex = '''(?i)example\.com'''

[[rules]]
id = "redact-lan"
description = "LAN subnet"
regex = '''192\.0\.2\.\d{1,3}'''

[[rules]]
id = "redact-hostname"
description = "node hostname"
regex = '''(?i)examplehost'''

[[rules]]
id = "redact-canary"
description = "redaction canary"
regex = '''hs-canary-[0-9a-f]{10}'''
```

The `redact-canary` rule proves the rules are loaded: the scripts under `scripts/secrets/` build a matching value at runtime and expect a finding. All scans run with `--redact`, so findings never print the value.

- CI reads the same content from the `GITLEAKS_CONFIG_TOML` Actions secret. Run this after every edit:

  ```sh
  gh secret set GITLEAKS_CONFIG_TOML < "$(git rev-parse --git-common-dir)/gitleaks-redact.toml"
  ```

- Keep a copy of the file in the workstation backup. It exists nowhere else.
- On the owner's workstation, export `GITLEAKS_REQUIRE_REDACTION=1` in the shell profile. A clone without the file then fails closed instead of scanning with the default rules. After any re-clone, restore the file from backup first.

## Push scans and their test

The pre-push hooks scan every commit the remote lacks, including a detached `HEAD`. Merge commits are scanned twice: `gitleaks git` skips them, so the combined diff of each merge (`git show --cc`) goes through `gitleaks stdin` as well. `scripts/secrets/test.sh` rebuilds these cases in throwaway repositories with a runtime canary and real `git push` runs. Run it after changing anything under `scripts/secrets/`:

```sh
just test-secrets
```

## Everyday use

```sh
sops kubernetes/apps/<app>/secret.sops.yaml   # edit in place, re-encrypts on save
```

A `*.sops.env` file is a dotenv file read by a kustomize `secretGenerator`, so the generated Secret's name carries a hash of its values and a workload that names it rolls when a value changes. Flux decrypts the file before the build. Edit it the same way. For `secret-alerting.sops.env`, check after Flux applies the change that Grafana is up and the Watchdog is firing: a value Grafana rejects stops it from starting.

Values that apply cluster-wide and must stay out of git, such as the domain, live in `kubernetes/cluster/cluster-settings.sops.yaml`. Flux substitutes them into manifests that say `${DOMAIN}`. Edit them the same way.

Never run `sops -d` to stdout in a shared terminal or agent session.
