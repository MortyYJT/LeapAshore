"""Exercise the CI decision against real Git trees in a throwaway repository."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("ci_scope.py").resolve()


class ScopeTest(unittest.TestCase):
    def test_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)

            def git(*args):
                return subprocess.check_output(["git", *args], cwd=root, text=True).strip()

            def commit():
                git("add", "-A")
                git("commit", "-qm", "fixture", "--no-gpg-sign")
                return git("rev-parse", "HEAD")

            def scope(event, base, head):
                return subprocess.check_output(
                    [sys.executable, SCRIPT, event, base, head], cwd=root, text=True
                ).strip()

            git("init", "-q")
            git("config", "user.email", "ci@example.test")
            git("config", "user.name", "CI")
            (root / "CLAUDE.md").write_text("old\n")
            (root / "api").mkdir()
            (root / "api/README.md").write_text("service docs\n")
            base = commit()
            (root / "CLAUDE.md").unlink()
            for name in ["AGENTS.md", "README.md", "TASKS.md", "docs/a b.md", "note/说明.md", "openspec/x/y.md"]:
                file = root / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text("new\n")
            docs = commit()
            self.assertEqual(scope("push", base, docs), "docs_only=true")
            (root / "api/README.md").rename(root / "docs/moved.md")
            mixed = commit()
            self.assertEqual(scope("push", base, mixed), "docs_only=false")
            self.assertEqual(scope("push", docs, mixed), "docs_only=false")
            self.assertEqual(scope("push", docs, docs), "docs_only=false")
            self.assertEqual(scope("push", "0" * 40, docs), "docs_only=false")

            git("checkout", "-q", "--detach", base)
            (root / "README.md").write_text("branch\n")
            branch = commit()
            self.assertEqual(scope("pull_request", mixed, branch), "docs_only=true")
            self.assertEqual(scope("push", mixed, branch), "docs_only=false")

            (root / "note").mkdir()
            (root / "note/link.md").symlink_to("../README.md")
            self.assertEqual(scope("push", branch, commit()), "docs_only=false")


if __name__ == "__main__":
    unittest.main()
