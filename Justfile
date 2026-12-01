set shell := ["zsh", "-cu", "-o", "pipefail"]

default:
	@just --list

alias build-cursor := build
alias test-just-setup := test-setup

# Build the agent container image
build:
	docker build -t ubuntu-docker-mise-direnv:local -f Dockerfile .

# Syntax-check all shell scripts
check:
	bash -n install.sh start.sh cursor/install.sh cursor/start.sh tests/test-setup.sh

# Test install.sh, start.sh, shell parity, Cursor DinD, and Codex fallback
test-setup: build
	./tests/test-setup.sh

# Smoke-test the image: setup tests plus railpack clone and build
[script]
test: test-setup
	docker run --rm ubuntu-docker-mise-direnv:local zsh -cu '
	  command -v gh
	  command -v uv
	  mise which gh | grep -F ".local/share/mise/installs/gh"
	  mise which uv | grep -F ".local/share/mise/installs/uv"
	  test -x /home/ubuntu/.local/share/gh/extensions/gh-ai-pr/gh-ai-pr
	  git clone --depth 1 https://github.com/iloveitaly/railpack.git /tmp/railpack
	  cd /tmp/railpack
	  mise trust && mise install && mise run build
	'

# set publish permissions, update metadata, and protect master; all in one command
github_setup: github_repo_permissions_create github_repo_set_metadata github_ruleset_protect_master_create

GITHUB_PROTECT_MASTER_RULESET := """
{
  "name": "Protect master from force pushes",
  "target": "branch",
  "enforcement": "active",
  "conditions": {
    "ref_name": {
      "include": ["refs/heads/master"],
      "exclude": []
    }
  },
  "rules": [
    {
      "type": "non_fast_forward"
    }
  ]
}
"""

_github_repo:
	gh repo view --json nameWithOwner -q .nameWithOwner

# TODO this only supports deleting the single ruleset specified above
github_ruleset_protect_master_delete:
	repo=$(just _github_repo) && \
		ruleset_name=$(echo '{{GITHUB_PROTECT_MASTER_RULESET}}' | jq -r .name) && \
		ruleset_id=$(gh api repos/$repo/rulesets --jq ".[] | select(.name == \"$ruleset_name\") | .id") && \
		if [ -n "${ruleset_id}" ]; then gh api --method DELETE "repos/$repo/rulesets/$ruleset_id"; else echo "No ruleset found"; fi

# adds github ruleset to prevent --force and other destructive actions on the github main branch
github_ruleset_protect_master_create: github_ruleset_protect_master_delete
	gh api --method POST repos/$(just _github_repo)/rulesets --input - <<< '{{GITHUB_PROTECT_MASTER_RULESET}}'

# Set GitHub Actions permissions for the repository to allow workflows to write and approve PR reviews
github_repo_permissions_create:
	repo_path=$(gh repo view --json nameWithOwner --jq '.nameWithOwner') && \
		gh api --method PUT "/repos/${repo_path}/actions/permissions/workflow" \
			-f default_workflow_permissions=write \
			-F can_approve_pull_request_reviews=true && \
		gh api "/repos/${repo_path}/actions/permissions/workflow"

github_repo_set_metadata:
	gh repo edit \
		--description "$(jq -r '.description' metadata.json)" \
		--homepage "$(jq -r '.homepage' metadata.json)" \
		--add-topic "$(jq -r '.keywords | join(",")' metadata.json)"
