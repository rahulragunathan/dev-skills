"""Windows program lookup in deadline.py and repo_manager.py: one fixture set for both (KI-171).

Each module is loaded with WINDOWS set, so the Windows rules run on every OS. Every candidate
file "exists", so the folder the lookup returns is the first PATH entry it accepted: a planted
folder listed first wins unless the lookup refuses it.
"""

import importlib.util
import os
import pathlib
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULES = {"deadline": ROOT / "skills/external-review/deadline.py",
           "repo_manager": ROOT / "skills/phase-workflow/repo_manager.py"}


def load(name: str):
    spec = importlib.util.spec_from_file_location(f"lookup_{name}", MODULES[name])
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.WINDOWS = True
    return module


def folder_found(module, entries: list[str]) -> str:
    """The folder of the program found on a Windows PATH made of entries."""
    with mock.patch.dict(os.environ, {"PATH": ";".join(entries), "PATHEXT": ".EXE"}), \
            mock.patch("os.path.isfile", lambda path: True):
        return os.path.dirname(module.find_program("gh"))


class WindowsPathEntries(unittest.TestCase):
    def test_a_drive_relative_or_rooted_entry_is_not_searched(self):
        # Fails if `\planted` (the current drive's root) or `C:planted` (the current folder on
        # C:) is searched: either names a different folder depending on where the process runs.
        for name in MODULES:
            with self.subTest(module=name):
                found = folder_found(load(name), [r"\planted", r"C:planted", r"C:\real"])
                self.assertEqual(found, r"C:\real")

    def test_a_quoted_entry_is_searched(self):
        # Fails if an entry written in quotes, as installers write ones holding spaces, is
        # skipped, so a program further down PATH answers in its place.
        for name in MODULES:
            with self.subTest(module=name):
                found = folder_found(load(name), [r'"C:\Program Files\GitHub CLI"', r"C:\other"])
                self.assertEqual(found, r"C:\Program Files\GitHub CLI")

    def test_a_unc_entry_is_searched(self):
        # Fails if refusing rooted entries also refuses a UNC share, which is fully qualified.
        for name in MODULES:
            with self.subTest(module=name):
                found = folder_found(load(name), [r"\\server\share\bin", r"C:\other"])
                self.assertEqual(found, r"\\server\share\bin")


class BatchFilePath(unittest.TestCase):
    """repo_manager.py runs a .cmd (az.cmd is how the Azure CLI installs) through cmd.exe."""

    def run_cmd(self, exe: str):
        """(command lines handed to subprocess.run, the output or the refusal) for one call."""
        module = load("repo_manager")
        calls = []

        def fake_run(command, **kwargs):
            calls.append(command)
            return mock.Mock(returncode=0, stdout=b"ok\n", stderr=b"")

        with mock.patch.object(module, "find_program", lambda name: exe), \
                mock.patch.object(module.subprocess, "run", fake_run):
            try:
                return calls, module.run(["gh", "pr", "view", "7"])
            except module.Refused as exc:
                return calls, exc

    def test_a_folder_holding_ampersand_or_caret_runs(self):
        # Fails if the path is refused for & or ^, which cmd.exe reads as plain characters
        # inside the quotes the path is given.
        calls, result = self.run_cmd(r"C:\R&D ^tools\gh.cmd")
        self.assertEqual(result, "ok\n")
        self.assertIn(r'""C:\R&D ^tools\gh.cmd" pr view 7"', calls[0])

    def test_a_folder_holding_percent_or_bang_is_refused(self):
        # Fails if % or ! reaches cmd.exe, which expands them even inside quotes.
        for exe in (r"C:\100%\gh.cmd", r"C:\a!b\gh.cmd"):
            with self.subTest(exe=exe):
                calls, result = self.run_cmd(exe)
                self.assertIsInstance(result, Exception)
                self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
