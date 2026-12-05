"""scratchpad.py's Windows privacy check, run on any OS against SDDL strings.

check_windows reads the folder's access list as SDDL. Each test hands it one list and the folder
attributes of a plain directory, so the parser alone decides.
"""

import importlib.util
import pathlib
import stat
import unittest
from types import SimpleNamespace
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parent.parent
ME = "S-1-5-21-1-2-3-1001"


def load():
    spec = importlib.util.spec_from_file_location("scratchpad_acl", ROOT / "skills/external-review/scratchpad.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


M = load()


def check(sddl: str) -> None:
    m = M
    folder = SimpleNamespace(st_file_attributes=stat.FILE_ATTRIBUTE_DIRECTORY)
    with mock.patch.object(m.os, "lstat", lambda path: folder), \
            mock.patch.object(m, "windows_sddl", lambda path: sddl):
        m.check_windows("pad", ME)


class WindowsAccessList(unittest.TestCase):
    def test_a_list_holding_only_this_account_passes(self):
        check(f"O:{ME}D:PAI(A;OICI;FA;;;{ME})")

    def test_a_conditional_entry_for_everyone_is_refused(self):
        # Fails if an entry carrying a condition, (XA;...;WD;(...)), is skipped by the parser, so a
        # folder Everyone can read passes as private.
        with self.assertRaises(M.Refused):
            check(f"O:{ME}D:PAI(A;OICI;FA;;;{ME})(XA;;FA;;;WD;(@User.x == 1))")

    def test_an_entry_after_a_conditional_one_is_still_read(self):
        # Fails if parsing stops at the first entry with nested parentheses and misses a plain
        # grant to Everyone after it.
        with self.assertRaises(M.Refused):
            check(f"O:{ME}D:PAI(XA;;FA;;;{ME};(@User.x == 1))(A;;FA;;;WD)")


if __name__ == "__main__":
    unittest.main()
