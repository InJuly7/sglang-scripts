"""验证日志声明的模式与子命令实际导入的 SGLang 一致，无需 GPU。"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import venv


PROJECT = Path(__file__).resolve().parents[1]
CHILD = (
    "import json,os,sglang; "
    "print('CHILD_JSON='+json.dumps({'marker':sglang.MARKER,"
    "'module':sglang.__file__,'pythonpath':os.environ.get('PYTHONPATH')}))"
)


class RuntimeModesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="sglang runtime modes ")
        cls.addClassCleanup(cls.temp.cleanup)
        cls.root = Path(cls.temp.name) / "project"
        (cls.root / "tools").mkdir(parents=True)
        shutil.copy2(PROJECT / "tools/log_run.py", cls.root / "tools/log_run.py")
        (cls.root / "container").mkdir()
        (cls.root / "container/container_images.json").write_text('{"test-image":["test-container"]}')
        cls.source = cls.root / "code/sglang-das"
        source_pkg = cls.source / "python/sglang"
        source_pkg.mkdir(parents=True)
        (source_pkg / "__init__.py").write_text("MARKER = 'source'\n")
        for command in (
            ["git", "init", "-b", "runtime-test", str(cls.source)],
            ["git", "-C", str(cls.source), "add", "."],
            ["git", "-C", str(cls.source), "-c", "user.name=Runtime Test", "-c", "user.email=runtime@example.invalid",
             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-m", "fixture"],
        ):
            subprocess.run(command, check=True, capture_output=True)
        cls.commit = subprocess.check_output(["git", "-C", str(cls.source), "rev-parse", "HEAD"], text=True).strip()
        cls.venv = Path(cls.temp.name) / "venv"
        venv.EnvBuilder(with_pip=False).create(cls.venv)
        cls.python = cls.venv / "bin/python3"
        site = Path(subprocess.check_output(
            [str(cls.python), "-c", "import sysconfig; print(sysconfig.get_path('purelib'))"], text=True
        ).strip())
        (site / "sglang").mkdir()
        (site / "sglang/__init__.py").write_text("MARKER = 'installed'\n")
        cls.installed = site / "sglang/__init__.py"
        cls.poison = Path(cls.temp.name) / "old-source"
        (cls.poison / "sglang").mkdir(parents=True)
        (cls.poison / "sglang/__init__.py").write_text("MARKER = 'old-source'\n")
        cls.env = {
            "PATH": str(cls.venv / "bin") + os.pathsep + os.environ["PATH"],
            "PYTHONPATH": str(cls.poison),
            "SGLANG_SOURCE": str(cls.poison),
            "SGLANG_SOURCE_ROOT": str(cls.poison),
        }
        cls.launchers = sorted(PROJECT.glob("nmz/*/launch*.sh"))
        for path in cls.launchers:
            target = cls.root / path.relative_to(PROJECT)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, target)

    def run_logger(self, *options, child=True, pythonpath="source"):
        environment = dict(self.env)
        if pythonpath == "source":
            environment["PYTHONPATH"] = str(self.source / "python")
        elif pythonpath is None:
            environment.pop("PYTHONPATH", None)
        else:
            environment["PYTHONPATH"] = pythonpath
        command = [str(self.python), str(self.root / "tools/log_run.py"), *options]
        if child:
            command += ["--log-dir", str(self.root / "logs"), "--", str(self.python), "-c", CHILD]
        return subprocess.run(command, cwd=self.temp.name, env=environment, capture_output=True, text=True, timeout=20)

    def child_result(self, result):
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        return json.loads(next(line.removeprefix("CHILD_JSON=") for line in result.stdout.splitlines() if line.startswith("CHILD_JSON=")))

    def test_default_source_records_git_and_imports_fixed_checkout(self):
        result = self.run_logger()
        child = self.child_result(result)
        self.assertEqual(child["marker"], "source")
        self.assertEqual(child["pythonpath"], str(self.source / "python"))
        self.assertIn("MODE=source", result.stdout)
        self.assertIn(f"SOURCE_COMMIT={self.commit}", result.stdout)
        self.assertIn("SOURCE_BRANCH=runtime-test", result.stdout)
        self.assertIn(f"SGLANG_MODULE_PATH={child['module']}", result.stdout)

    def test_images_inherits_unset_pythonpath_and_imports_installed_package(self):
        result = self.run_logger("--images", pythonpath=None)
        child = self.child_result(result)
        self.assertEqual(child["marker"], "installed")
        self.assertIsNone(child["pythonpath"])
        self.assertEqual(child["module"], str(self.installed))
        self.assertIn(f"SGLANG_MODULE_PATH={self.installed}", result.stdout)
        self.assertNotIn("SOURCE_COMMIT=", result.stdout)
        self.assertIn("MODE=images", result.stdout)

    def test_explicit_source_uses_fixed_checkout(self):
        self.assertEqual(self.child_result(self.run_logger("--source"))["marker"], "source")

    def test_collect_env_uses_same_mode_selection(self):
        result = self.run_logger("--collect-env", child=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"SOURCE_COMMIT={self.commit}", result.stdout)
        result = self.run_logger("--images", "--collect-env", child=False, pythonpath=None)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"SGLANG_MODULE_PATH={self.installed}", result.stdout)
        self.assertNotIn("SOURCE_COMMIT=", result.stdout)

    def test_logger_preserves_custom_pythonpath_in_both_modes(self):
        for mode in ("--source", "--images"):
            with self.subTest(mode=mode):
                result = self.run_logger(mode, pythonpath=str(self.poison))
                child = self.child_result(result)
                self.assertEqual(child["marker"], "old-source")
                self.assertEqual(child["pythonpath"], str(self.poison))
                self.assertIn(f"SGLANG_MODULE_PATH={child['module']}", result.stdout)

    def test_launchers_check_source_but_images_work_without_checkout(self):
        saved = self.source.with_name("source-backup")
        self.source.rename(saved)
        try:
            for launcher in self.launchers:
                path = self.root / launcher.relative_to(PROJECT)
                for options in ([], ["--images"]):
                    with self.subTest(launcher=launcher.name, options=options):
                        result = subprocess.run(
                            ["bash", str(path), *options, "--dry-run", "--log-dir", str(self.root / "logs")],
                            env=self.env, capture_output=True, text=True, timeout=20,
                        )
                        self.assertEqual(result.returncode, 0 if options else 2, result.stderr)
                        if not options:
                            self.assertIn("SGLang 源码不存在", result.stderr)
        finally:
            saved.rename(self.source)

    def test_conflicting_modes_are_rejected(self):
        result = self.run_logger("--source", "--images")
        self.assertEqual(result.returncode, 2)
        self.assertNotIn("CHILD_JSON=", result.stdout)

    def test_all_launchers_forward_source_and_images_modes(self):
        self.assertTrue(self.launchers)
        for launcher in self.launchers:
            for options, mode, module in (
                ([], "source", self.source / "python/sglang/__init__.py"),
                (["--source"], "source", self.source / "python/sglang/__init__.py"),
                (["--images"], "images", self.installed),
            ):
                with self.subTest(launcher=str(launcher.relative_to(PROJECT)), mode=mode):
                    path = self.root / launcher.relative_to(PROJECT)
                    result = subprocess.run(
                        ["bash", str(path), *options, "--dry-run", "--container", "test-container",
                         "--log-dir", str(self.root / "launcher-logs")],
                        cwd=self.temp.name, env=self.env, capture_output=True, text=True, timeout=20,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn(f"MODE={mode}", result.stdout)
                    self.assertIn(f"SGLANG_MODULE_PATH={module}", result.stdout)
                    self.assertIn("DRY_RUN: 未启动服务", result.stdout)
                    self.assertEqual("SOURCE_COMMIT=" in result.stdout, mode == "source")
                    self.assertNotIn("WARNING:", result.stdout)


if __name__ == "__main__":
    unittest.main()
