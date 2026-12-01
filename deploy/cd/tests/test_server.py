"""Tests for deploy/cd/leapashore-cd.sh, the server half of continuous deployment.

The script runs with fakes for docker and curl (tests/fakes/) and a temporary deploy directory, so
every test sees exactly which docker commands a deploy would issue on the server and what state it
leaves behind. Nothing here touches a real Docker daemon or the network.
"""
import gzip
import hashlib
import itertools
import os
import signal
import subprocess
import time
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
SCRIPT = HERE.parent / "leapashore-cd.sh"
FAKES = HERE / "fakes"
SHA = "0123456789abcdef0123456789abcdef01234567"
OLD = "fedcba9876543210fedcba9876543210fedcba98"
TOKEN = "ghs_not_a_real_token"
_runs = itertools.count(1000)
DIGEST = "sha256:" + "ab" * 32


def images(services: str) -> str:
    """`api,web` as the deploy command names them: each with the digest the build reported."""
    return ",".join(f"{service}@{DIGEST}" for service in services.split(","))


def run_id() -> str:
    return f"{next(_runs)}-1"


@pytest.fixture
def server(tmp_path):
    deploy = tmp_path / "deploy"
    deploy.mkdir()
    (deploy / "compose.prod.yaml").write_text("services: {}\n")
    (deploy / "Caddyfile").write_text("example.org {}\n")
    (deploy / ".cd-deployed").write_text(OLD + "\n")
    backups = tmp_path / "home"
    backups.mkdir()
    fake = tmp_path / "fake"
    (fake / "tags").mkdir(parents=True)
    for container in ("api", "worker", "beat", "web"):
        (fake / "tags" / f"deploy-{container}@latest").write_text(f"old-{container}")

    def environment(command, env):
        values = dict(os.environ)
        values.update({
            "PATH": f"{FAKES}:{os.environ['PATH']}", "HOME": str(tmp_path), "FAKE_DIR": str(fake),
            "SSH_ORIGINAL_COMMAND": command, "LEAPASHORE_DEPLOY_DIR": str(deploy),
            "LEAPASHORE_BACKUP_DIR": str(backups), "LEAPASHORE_DOCKER": "docker",
            "LEAPASHORE_HEALTH_WAIT": "2", "LEAPASHORE_HEALTH_SETTLE": "0", "LEAPASHORE_QUIET_WAIT": "0",
            "LEAPASHORE_POLL": "0", "LEAPASHORE_FOLLOW_POLL": "0.1",
        })
        values.update(env)
        return values

    def run(command, stdin=TOKEN + "\n", **env):
        return subprocess.run(["bash", str(SCRIPT)], input=stdin, capture_output=True, text=True,
                              env=environment(command, env), timeout=60)

    def start(command, stdin=TOKEN + "\n", **env):
        """Like run, but returns the running process so a test can cut the connection."""
        process = subprocess.Popen(["bash", str(SCRIPT)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True, env=environment(command, env),
                                   start_new_session=True)
        process.stdin.write(stdin)
        process.stdin.close()
        return process

    def deploy_(sha, services, **env):
        return run(f"deploy {sha} {images(services)} {run_id()}", **env)

    class Server:
        pass

    s = Server()
    s.run, s.start, s.deploy_, s.dir, s.backups, s.fake = run, start, deploy_, deploy, backups, fake
    s.calls = lambda: (fake / "calls.log").read_text().splitlines() if (fake / "calls.log").exists() else []
    s.tag = lambda ref: (fake / "tags" / ref.replace("/", "_").replace(":", "@", 1)).read_text()
    s.has_tag = lambda ref: (fake / "tags" / ref.replace("/", "_").replace(":", "@", 1)).exists()
    s.state = lambda: (deploy / ".cd-deployed").read_text()
    s.write = lambda name, text="": (fake / name).write_text(text)
    s.revision = lambda: (fake / "alembic_version").read_text() if (fake / "alembic_version").exists() else "rev-old"
    return s


def ups(server):
    return [call for call in server.calls() if " up " in f" {call} "]


def all_old(server):
    return all(server.tag(f"deploy-{c}:latest") == f"old-{c}" for c in ("api", "worker", "beat", "web"))


# ---------- status and refusals ----------


def test_status_reports_each_images_commit_and_config_digests(server):
    result = server.run("status", stdin="")
    assert result.returncode == 0, result.stderr
    lines = dict(line.split("=", 1) for line in result.stdout.split())
    assert lines["deployed_api"] == lines["deployed_web"] == OLD  # a one-commit file covers both
    assert lines["compose"] == hashlib.sha256(b"services: {}\n").hexdigest()
    assert lines["caddyfile"] == hashlib.sha256(b"example.org {}\n").hexdigest()


def test_status_without_a_recorded_deploy_says_unknown(server):
    (server.dir / ".cd-deployed").unlink()
    assert "deployed_api=unknown" in server.run("status", stdin="").stdout.split()


@pytest.mark.parametrize(
    "command",
    [
        "deploy", f"deploy {SHA} {images('web')}", f"deploy abc123 {images('web')} 1-1",
        f"deploy {SHA.upper()} {images('web')} 1-1", f"deploy {SHA} db@{DIGEST} 1-1",
        f"deploy {SHA} web 1-1", f"deploy {SHA} web:latest 1-1", f"deploy {SHA} web@sha256:abc 1-1",
        f"deploy {SHA} {images('web,web')} 1-1", f"deploy {SHA} {images('web')};rm 1-1",
        f"deploy {SHA} {images('web')} 1-1 extra", f"deploy {SHA} {images('web')} ../x",
        f"deploy {SHA} {images('web')} 1;id", "result ../../etc", "shell", "",
    ],
)
def test_anything_but_the_commands_is_refused_before_docker_runs(server, command):
    result = server.run(command)
    assert result.returncode != 0
    assert server.calls() == []
    assert server.state() == OLD + "\n"


def test_a_deploy_without_a_registry_token_does_nothing(server):
    assert server.run(f"deploy {SHA} {images('web')} 1-1", stdin="").returncode != 0
    assert server.calls() == []


# ---------- deploys ----------


def test_web_only_deploy_pulls_switches_and_records_the_web_commit(server):
    result = server.deploy_(SHA, "web")
    assert result.returncode == 0, result.stdout + result.stderr
    calls = server.calls()
    assert f"pull ghcr.io/mortyyjt/leapashore-web@{DIGEST}" in calls, "pulled by digest, not by a tag"
    assert not any("leapashore-api" in call for call in calls)
    assert not any("pg_dump" in call for call in calls), "a web-only deploy writes no database, so no backup"
    assert [u.split(" up ")[1] for u in ups(server)] == ["-d --no-deps --no-build --force-recreate web"]
    assert server.tag("deploy-web:latest") == "new-web"
    assert server.tag(f"deploy-web:pre-cd-{SHA[:7]}") == "old-web"
    assert server.tag("deploy-api:latest") == "old-api"
    assert server.state() == f"api={OLD}\nweb={SHA}\n", "the api still runs the old commit"
    assert (server.fake / "stdin.log").read_text().strip() == TOKEN
    assert not any(TOKEN in call for call in calls)
    assert any(call.startswith("logout") for call in calls)


def test_api_deploy_backs_up_then_switches_api_worker_and_beat(server):
    result = server.deploy_(SHA, "api")
    assert result.returncode == 0, result.stdout + result.stderr
    backups = list(server.backups.glob(f"db-backup-*-pre-cd-{SHA[:7]}.sql.gz"))
    assert len(backups) == 1
    assert b"dump complete" in gzip.decompress(backups[0].read_bytes())
    calls = server.calls()
    dump_at = next(i for i, call in enumerate(calls) if "pg_dump" in call)
    up_at = next(i for i, call in enumerate(calls) if " up " in f" {call} ")
    assert dump_at < up_at
    assert calls[up_at].endswith("up -d --no-deps --no-build --force-recreate api worker beat")
    for container in ("api", "worker", "beat"):
        assert server.tag(f"deploy-{container}:latest") == "new-api"
    assert server.tag("deploy-web:latest") == "old-web"
    assert server.state() == f"api={SHA}\nweb={OLD}\n"


def test_an_incomplete_backup_stops_the_deploy_before_anything_changes(server):
    server.write("dump.sql", "-- data cut short\n")
    result = server.deploy_(SHA, "api,web")
    assert result.returncode == 2
    assert ups(server) == [] and all_old(server)
    assert list(server.backups.glob("db-backup-*.sql.gz")) == []
    assert server.state() == OLD + "\n"


# ---------- rollbacks ----------


def test_a_failed_health_check_rolls_back_to_the_previous_images(server):
    server.write("bad_images", "web")
    result = server.deploy_(SHA, "api,web")
    assert result.returncode == 1, result.stdout + result.stderr
    assert all_old(server)
    assert len(ups(server)) == 2 and ups(server)[1].endswith("up -d --no-deps --no-build --force-recreate api worker beat web")
    assert server.state() == OLD + "\n"
    assert "rolled back to the previous images" in result.stdout


def test_a_worker_that_keeps_restarting_is_a_failed_deploy(server):
    server.write("crashing", "worker")
    result = server.deploy_(SHA, "api")
    assert result.returncode == 1, result.stdout + result.stderr
    assert all_old(server)


def test_a_rollback_after_a_migration_downgrades_with_the_new_image_first(server):
    server.write("migrates")
    server.write("bad_images", "api")
    result = server.deploy_(SHA, "api")
    assert result.returncode == 1, result.stdout + result.stderr
    calls = server.calls()
    downgrade = next(i for i, call in enumerate(calls) if "alembic downgrade rev-old" in call)
    retag_back = next(i for i, call in enumerate(calls) if call == "tag deploy-api:rollback deploy-api:latest")
    assert downgrade < retag_back, "the old image cannot start on the new revision"
    assert server.revision() == "rev-old" and all_old(server)


def test_a_failed_downgrade_leaves_it_to_a_person(server):
    server.write("migrates")
    server.write("bad_images", "api")
    server.write("downgrade_fails")
    result = server.deploy_(SHA, "api")
    assert result.returncode == 6
    assert "needs a person" in result.stdout + result.stderr


def test_a_failure_during_the_switch_is_rolled_back_and_said_apart(server):
    server.write("up_fails")
    result = server.deploy_(SHA, "web")
    assert result.returncode == 3, result.stdout + result.stderr
    assert server.tag("deploy-web:latest") == "old-web"
    assert server.state() == OLD + "\n"


def test_a_redeploy_keeps_the_first_rollback_name_and_rolls_back_to_what_ran(server):
    assert server.deploy_(SHA, "web").returncode == 0
    server.write("bad_images", "web")  # the same commit, pulled again, now fails
    result = server.deploy_(SHA, "web")
    assert result.returncode == 1
    assert server.tag(f"deploy-web:pre-cd-{SHA[:7]}") == "old-web", "not overwritten by the redeploy"
    assert server.tag("deploy-web:latest") == "new-web", "back to what ran before this attempt"


# ---------- locks, runs and results ----------


def test_a_second_deploy_while_one_runs_is_refused(server):
    (server.dir / ".cd-lock").mkdir()
    running = subprocess.Popen(["bash", "-c", "sleep 30; true", "leapashore-cd"])  # a live deploy run
    try:
        (server.dir / ".cd-lock" / "pid").write_text(str(running.pid))
        assert server.deploy_(SHA, "web").returncode == 75
        assert server.calls() == []
    finally:
        running.kill()


def test_a_lock_whose_pid_now_belongs_to_another_process_is_taken_over(server):
    (server.dir / ".cd-lock").mkdir()
    (server.dir / ".cd-lock" / "pid").write_text(str(os.getpid()))  # alive, but not a deploy run
    assert server.deploy_(SHA, "web").returncode == 0


def test_a_lock_left_by_a_dead_run_is_taken_over(server):
    dead = subprocess.Popen(["true"])
    dead.wait()
    (server.dir / ".cd-lock").mkdir()
    (server.dir / ".cd-lock" / "pid").write_text(str(dead.pid))
    result = server.deploy_(SHA, "web")
    assert result.returncode == 0, result.stdout + result.stderr
    assert not (server.dir / ".cd-lock").exists()


def test_the_lock_is_released_after_a_deploy(server):
    assert server.deploy_(SHA, "web").returncode == 0
    assert not (server.dir / ".cd-lock").exists()
    assert server.deploy_(OLD, "web").returncode == 0


def test_result_repeats_the_outcome_of_that_run(server):
    ok, bad = run_id(), run_id()
    assert server.run(f"deploy {SHA} {images('web')} {ok}").returncode == 0
    server.write("bad_images", "web")
    assert server.run(f"deploy {OLD} {images('web')} {bad}").returncode == 1
    again = server.run(f"result {ok}", stdin="")
    assert again.returncode == 0 and f"deployed {SHA}" in again.stdout
    assert server.run(f"result {bad}", stdin="").returncode == 1


def test_a_run_id_is_used_once(server):
    rid = run_id()
    assert server.run(f"deploy {SHA} {images('web')} {rid}").returncode == 0
    assert server.run(f"deploy {SHA} {images('web')} {rid}").returncode == 2


def test_result_of_a_run_that_never_started_says_so(server):
    assert server.run("result 42-1", stdin="").returncode == 4


def test_result_of_a_run_that_died_without_a_result_says_so(server):
    runs = server.dir / ".cd-runs"
    runs.mkdir()
    (runs / "7-1.log").write_text("[leapashore-cd] pulled web\n")
    dead = subprocess.Popen(["true"])
    dead.wait()
    (runs / "7-1.pid").write_text(str(dead.pid))
    result = server.run("result 7-1", stdin="")
    assert result.returncode == 6
    assert "died" in result.stderr


def test_a_dropped_connection_does_not_stop_the_deploy(server):
    server.write("slow_pull", "1.5")
    rid = run_id()
    process = server.start(f"deploy {SHA} {images('web')} {rid}")
    time.sleep(0.7)
    os.killpg(process.pid, signal.SIGHUP)  # what sshd sends the session when the client goes away
    process.wait(timeout=10)
    result = server.run(f"result {rid}", stdin="", LEAPASHORE_RESULT_WAIT="20")
    assert result.returncode == 0, result.stdout + result.stderr
    assert server.tag("deploy-web:latest") == "new-web"
    assert not (server.dir / ".cd-lock").exists()


# ---------- housekeeping ----------


def test_tags_and_backups_of_old_deploys_are_pruned_in_deploy_order(server):
    manual = server.backups / "db-backup-20261124-pre-memory-tiers.sql.gz"
    manual.write_bytes(b"manual")
    shas = [f"{i:07x}" + SHA[7:] for i in range(1, 8)]
    for sha in shas:
        assert server.deploy_(sha, "api", LEAPASHORE_KEEP="3").returncode == 0
    kept = sorted(p.name for p in (server.fake / "tags").iterdir() if p.name.startswith("deploy-api@pre-cd-"))
    assert kept == sorted(f"deploy-api@pre-cd-{sha[:7]}" for sha in shas[-3:])
    assert len(list(server.backups.glob("db-backup-*-pre-cd-*.sql.gz"))) == 3
    assert manual.exists()
    assert not server.has_tag(f"ghcr.io/mortyyjt/leapashore-api:{shas[-1]}")
    # Going back to the oldest commit makes it the newest deploy: its tags are kept now.
    assert server.deploy_(shas[0], "api", LEAPASHORE_KEEP="3").returncode == 0
    assert server.has_tag(f"deploy-api:pre-cd-{shas[0][:7]}")


def test_an_api_deploy_waits_for_a_quiet_advisor_then_goes_ahead(server):
    server.write("advisor_log", 'INFO: 172.18.0.9:0 - "POST /api/advisor/chat HTTP/1.1" 200\n')
    result = server.deploy_(SHA, "api", LEAPASHORE_QUIET_WAIT="1")
    assert result.returncode == 0, result.stdout + result.stderr
    assert "advisor busy" in result.stdout
    assert server.tag("deploy-api:latest") == "new-api"


def test_a_healthy_deploy_that_cannot_record_itself_says_so_and_keeps_running(server):
    (server.dir / ".cd-deployed.new").mkdir()  # the state file cannot be replaced
    result = server.deploy_(SHA, "web")
    assert result.returncode == 7, result.stdout + result.stderr
    assert server.tag("deploy-web:latest") == "new-web", "a healthy switch is not rolled back"


def test_a_redeploy_recreates_containers_so_an_old_restart_does_not_fail_it(server):
    server.write("restarted_before", "worker")  # the worker restarted once last week
    result = server.deploy_(SHA, "api")
    assert result.returncode == 0, result.stdout + result.stderr


def test_result_of_a_run_whose_pid_now_belongs_to_another_process_says_it_died(server):
    runs = server.dir / ".cd-runs"
    runs.mkdir()
    (runs / "8-1.log").write_text("[leapashore-cd] pulled web\n")
    (runs / "8-1.pid").write_text(str(os.getpid()))  # alive, but not a deploy run
    assert server.run("result 8-1", stdin="", LEAPASHORE_RESULT_WAIT="5").returncode == 6
