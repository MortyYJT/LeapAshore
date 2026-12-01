"""Tests for deploy/cd/plan.py: which images a commit needs, and whether the server's deploy/
configuration still matches the repository's (if not, a person syncs it first)."""
import hashlib
import subprocess
import sys
from pathlib import Path

import pytest

PLAN = Path(__file__).resolve().parent.parent / "plan.py"
COMPOSE = "services: {}\n"
CADDY = "example.org {}\n"


def git(repo, *args):
    return subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True, text=True).stdout.strip()


def commit(repo, files, message="change"):
    for name, text in files.items():
        path = repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", message)
    return git(repo, "rev-parse", "HEAD")


@pytest.fixture
def repo(tmp_path):
    repo = tmp_path / "repo"
    repo.mkdir()
    git(repo, "init", "-q", "-b", "main")
    git(repo, "config", "user.email", "cd@example.test")
    git(repo, "config", "user.name", "cd")
    commit(repo, {"api/app.py": "1", "web/page.tsx": "1", "deploy/compose.prod.yaml": COMPOSE, "deploy/Caddyfile": CADDY, "README.md": "1"})
    return repo


def plan(repo, target, deployed, compose=COMPOSE, caddy=CADDY, services="", web=None):
    status = repo.parent / "status.txt"
    status.write_text(
        f"deployed_api={deployed}\ndeployed_web={web or deployed}\n"
        f"compose={hashlib.sha256(compose.encode()).hexdigest()}\n"
        f"caddyfile={hashlib.sha256(caddy.encode()).hexdigest()}\n"
    )
    args = [sys.executable, str(PLAN), "--target", target, "--status", str(status)]
    if services:
        args += ["--services", services]
    return subprocess.run(args, cwd=repo, capture_output=True, text=True)


def services_of(result):
    assert result.returncode == 0, result.stderr
    return dict(line.split("=", 1) for line in result.stdout.splitlines())["services"]


def test_unknown_deployed_commit_deploys_both(repo):
    head = git(repo, "rev-parse", "HEAD")
    assert services_of(plan(repo, head, "unknown")) == "api,web"


def test_only_the_changed_side_is_deployed(repo):
    base = git(repo, "rev-parse", "HEAD")
    web = commit(repo, {"web/page.tsx": "2"})
    assert services_of(plan(repo, web, base)) == "web"
    api = commit(repo, {"api/app.py": "2"})
    assert services_of(plan(repo, api, web)) == "api"
    assert services_of(plan(repo, api, base)) == "api,web"


def test_a_docs_only_commit_deploys_nothing(repo):
    base = git(repo, "rev-parse", "HEAD")
    docs = commit(repo, {"README.md": "2", "note/handoff.md": "x"})
    assert services_of(plan(repo, docs, base)) == ""
    assert services_of(plan(repo, base, base)) == ""


def test_going_back_to_an_older_commit_deploys_both(repo):
    base = git(repo, "rev-parse", "HEAD")
    newer = commit(repo, {"README.md": "2"})
    assert services_of(plan(repo, base, newer)) == "api,web"


def test_a_deployed_commit_the_repository_does_not_know_deploys_both(repo):
    head = git(repo, "rev-parse", "HEAD")
    assert services_of(plan(repo, head, "f" * 40)) == "api,web"


def test_a_server_config_that_differs_stops_the_deploy(repo):
    base = git(repo, "rev-parse", "HEAD")
    web = commit(repo, {"web/page.tsx": "2"})
    result = plan(repo, web, base, caddy=CADDY + "# added on the server\n")
    assert result.returncode == 3
    assert "deploy/Caddyfile" in result.stderr
    changed = commit(repo, {"deploy/compose.prod.yaml": COMPOSE + "# new\n"})
    result = plan(repo, changed, web)
    assert result.returncode == 3
    assert "deploy/compose.prod.yaml" in result.stderr


def test_services_given_by_hand_win_but_are_checked(repo):
    head = git(repo, "rev-parse", "HEAD")
    assert services_of(plan(repo, head, head, services="web")) == "web"
    assert services_of(plan(repo, head, head, services="web,api")) == "api,web"
    assert plan(repo, head, head, services="db").returncode == 2


def test_each_image_is_compared_with_its_own_deployed_commit(repo):
    base = git(repo, "rev-parse", "HEAD")
    both = commit(repo, {"api/app.py": "2", "web/page.tsx": "2"})
    # Only the web went out at `both`; the api still runs `base`.
    later = commit(repo, {"README.md": "2"})
    assert services_of(plan(repo, later, base, web=both)) == "api"


def test_a_status_from_before_per_image_records_still_plans(repo):
    base = git(repo, "rev-parse", "HEAD")
    web = commit(repo, {"web/page.tsx": "2"})
    status = repo.parent / "status.txt"
    status.write_text(f"deployed={base}\ncompose={hashlib.sha256(COMPOSE.encode()).hexdigest()}\n"
                      f"caddyfile={hashlib.sha256(CADDY.encode()).hexdigest()}\n")
    result = subprocess.run([sys.executable, str(PLAN), "--target", web, "--status", str(status)],
                            cwd=repo, capture_output=True, text=True)
    assert services_of(result) == "web"
