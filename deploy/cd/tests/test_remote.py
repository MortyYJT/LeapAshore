"""Tests for deploy/cd/remote.sh: retries over a flaky SSH connection without deploying twice."""
import os
import subprocess
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
REMOTE = HERE.parent / "remote.sh"
SHA = "0123456789abcdef0123456789abcdef01234567"


@pytest.fixture
def ssh(tmp_path):
    def run(codes, *args, token="tok"):
        (tmp_path / "ssh_codes").write_text("\n".join(map(str, codes)))
        env = dict(os.environ, FAKE_DIR=str(tmp_path), SSH_BIN=str(HERE / "fakes" / "ssh"),
                   PROD_SSH_TARGET="deploy@example.test", REMOTE_PAUSES="0 0 0", TOKEN=token)
        result = subprocess.run(["bash", str(REMOTE), *args], capture_output=True, text=True, env=env, timeout=30)
        log = tmp_path / "ssh.log"
        calls = log.read_text().splitlines() if log.exists() else []
        log.unlink(missing_ok=True)
        return result, calls

    return run


def test_status_retries_a_failed_connection(ssh):
    result, calls = ssh([255, 255, 0], "status")
    assert result.returncode == 0
    assert calls == ["status"] * 3


def test_status_gives_up_after_the_pauses(ssh):
    result, calls = ssh([255], "status")
    assert result.returncode == 255
    assert len(calls) == 4


def test_a_deploy_sends_the_token_on_stdin_only(ssh):
    result, calls = ssh([0], "deploy", SHA, "web", "9-1")
    assert result.returncode == 0
    assert calls == [f"deploy {SHA} web 9-1 <tok>"]


def test_a_dropped_deploy_session_is_followed_not_restarted(ssh):
    result, calls = ssh([255, 5, 0], "deploy", SHA, "api,web", "9-1")
    assert result.returncode == 0
    assert calls == [f"deploy {SHA} api,web 9-1 <tok>", "result 9-1", "result 9-1"]


def test_a_deploy_that_never_reached_the_server_is_started_again(ssh):
    result, calls = ssh([255, 4, 0], "deploy", SHA, "web", "9-1")
    assert result.returncode == 0
    assert calls == [f"deploy {SHA} web 9-1 <tok>", "result 9-1", f"deploy {SHA} web 9-1 <tok>"]


@pytest.mark.parametrize("code", [1, 2, 3, 6, 7, 75])
def test_a_failed_deploy_is_reported_and_not_retried(ssh, code):
    result, calls = ssh([code], "deploy", SHA, "web", "9-1")
    assert result.returncode == code
    assert len(calls) == 1
    assert "::error::" in result.stdout
