"""Decide what a continuous deployment of one commit does (openspec/changes/continuous-deploy).

Run by .github/workflows/deploy.yml in a full checkout, with the output of the server's `status`
command (deploy/cd/leapashore-cd.sh) in a file:

    python deploy/cd/plan.py --target <sha> --status status.txt [--services api,web]

Prints `services=<list>` for $GITHUB_OUTPUT: `api` when api/ changed since the commit the api image
was deployed from, `web` likewise for web/, empty when neither did (docs only). An image whose
deployed commit is unknown, not in this repository, or not an ancestor of the target (going back) is
deployed. `--services` replaces the diff.

Exits 3 when the server's compose file or Caddyfile differs from the target commit's: the deploy
script never copies deploy/, so a person syncs it by hand first (docs/deploy.md) and re-runs.
"""
import argparse
import hashlib
import subprocess
import sys

CONFIG = {"compose": "deploy/compose.prod.yaml", "caddyfile": "deploy/Caddyfile"}
ORDER = ("api", "web")


def git(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["git", *args], capture_output=True, text=True, check=check)


def blob_digest(target: str, path: str) -> str:
    data = subprocess.run(["git", "show", f"{target}:{path}"], capture_output=True, check=True).stdout
    return hashlib.sha256(data).hexdigest()


def known_ancestor(deployed: str, target: str) -> bool:
    if git("cat-file", "-e", f"{deployed}^{{commit}}", check=False).returncode != 0:
        return False
    return git("merge-base", "--is-ancestor", deployed, target, check=False).returncode == 0


def changed(service: str, deployed: str, target: str) -> bool:
    if deployed == "unknown" or not known_ancestor(deployed, target):
        return True
    names = git("diff", "--name-only", deployed, target).stdout.splitlines()
    return any(name.startswith(f"{service}/") for name in names)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--target", required=True)
    parser.add_argument("--status", required=True)
    parser.add_argument("--services", default="")
    args = parser.parse_args()

    status = dict(line.split("=", 1) for line in open(args.status).read().split() if "=" in line)
    differs = [path for key, path in CONFIG.items() if status.get(key) != blob_digest(args.target, path)]
    if differs:
        print(
            "The server's " + " and ".join(differs) + f" differ from {args.target[:7]}. Sync deploy/ by hand "
            "(docs/deploy.md, \"Continuous deployment\"), then re-run this workflow.",
            file=sys.stderr,
        )
        return 3

    if args.services:
        asked = args.services.split(",")
        if any(service not in ORDER for service in asked):
            print(f"unknown service in {args.services!r}; use api, web or api,web", file=sys.stderr)
            return 2
        services = [service for service in ORDER if service in asked]
    else:
        # A status from before per-image records says `deployed=` for both.
        services = [
            service for service in ORDER
            if changed(service, status.get(f"deployed_{service}", status.get("deployed", "unknown")), args.target)
        ]
    print("services=" + ",".join(services))
    return 0


if __name__ == "__main__":
    sys.exit(main())
