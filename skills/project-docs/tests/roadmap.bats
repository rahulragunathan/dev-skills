#!/usr/bin/env bats
#
# The roadmap writer. Every test names the condition that turns it red.
#
# The canary is SURVIVOR: entries that must still be there afterwards. Both
# real incidents this replaces left a well-formed, lint-clean file that was
# simply missing entries, so counting is not the assertion — surviving content
# is.

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
  export TEST_TMP="$(mktemp -d)"
  # The skill's documented blocks name its helpers from ${SKILL_DIR}, the folder holding SKILL.md.
  export SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  export DOCS="$TEST_TMP/docs"
  # roadmap.py keeps recovery copies in the temporary folder; this one is cleaned up.
  export TMPDIR="$TEST_TMP/tmp"
  mkdir -p "$DOCS" "$TMPDIR"
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export RM="$(dirname "$here")/roadmap.py"

  cat > "$DOCS/KNOWN_ISSUES.md" <<'EOF'
# Known Issues

Preamble that must survive.

## Severity

| Level | Means |
| --- | --- |
| **High** | Silently wrong. |

---

<a id="ki-01"></a>

## KI-01 — first issue

**Severity:** High
**Likelihood:** Rare
**Where:** [docs](.)

SURVIVOR-ONE

---

<a id="ki-02"></a>

## KI-02 — doomed issue

**Severity:** Medium
**Likelihood:** Likely
**Where:** [docs](.)

DOOMED-BODY

---

<a id="ki-03"></a>

## KI-03 — third issue

**Severity:** Low
**Likelihood:** Almost always
**Where:** [docs](.)

SURVIVOR-THREE
EOF

  cat > "$DOCS/ENHANCEMENTS.md" <<'EOF'
# Enhancements

---

<a id="enh-01"></a>

## ENH-01 — an enhancement

**Priority:** Low · **Effort:** ~1 hour
**Where:** [docs](.)

SURVIVOR-ENH
EOF

  cat > "$DOCS/OPEN_QUESTIONS.md" <<'EOF'
# Open Questions

---

<a id="unk-01"></a>

## UNK-01 — a question

**Kind:** Verification

SURVIVOR-UNK
EOF

  cat > "$DOCS/ROADMAP.md" <<'EOF'
# Roadmap

## Known Issues

| ID | Issue | Likelihood | Severity |
| --- | --- | --- | --- |
| [KI-01](KNOWN_ISSUES.md#ki-01) | first issue | Rare | High |
| [KI-02](KNOWN_ISSUES.md#ki-02) | doomed issue | Likely | Medium |
| [KI-03](KNOWN_ISSUES.md#ki-03) | third issue | Almost always | Low |

## Enhancements

| ID | Enhancement | Priority | Effort |
| --- | --- | --- | --- |
| [ENH-01](ENHANCEMENTS.md#enh-01) | an enhancement | Low | ~1 hour |

## Open Questions

| ID | Question | Kind |
| --- | --- | --- |
| [UNK-01](OPEN_QUESTIONS.md#unk-01) | a question | Verification |
EOF
}

teardown() { rm -rf "$TEST_TMP"; }

# On Windows (Git Bash) some fixtures cannot be built: ln -s copies, chmod and POSIX signals
# do nothing, and a PATH of /tmp folders or symlinked tools does not reach native programs.
skip_on_windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) skip "Windows: $1" ;; esac; }


entries() { grep -c '^## KI-' "$DOCS/KNOWN_ISSUES.md"; }
anchors() { grep -c '<a id="ki-' "$DOCS/KNOWN_ISSUES.md"; }
pointers() { grep -c 'KNOWN_ISSUES.md#ki-' "$DOCS/ROADMAP.md"; }

@test "check: a consistent roadmap reconciles" {
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "close: removes exactly one entry and one index row" {
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ]
  [ "$(entries)" -eq 2 ]
  [ "$(anchors)" -eq 2 ]
  [ "$(pointers)" -eq 2 ]
  ! grep -q 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md"
}

@test "close: entries after the closed one survive" {
  # THE regression. Closing an entry by slicing to end of file took every
  # entry below it, and lint passed on the result.
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ]
  grep -q 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md"
  grep -q 'SURVIVOR-THREE' "$DOCS/KNOWN_ISSUES.md"
}

@test "close: closing the last entry keeps the ones above it" {
  run python3 "$RM" close KI-03 --docs "$DOCS"
  [ "$status" -eq 0 ]
  grep -q 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md"
  [ "$(grep -c 'SURVIVOR-THREE' "$DOCS/KNOWN_ISSUES.md")" -eq 0 ] || false
  [ "$(entries)" -eq 2 ]
}

@test "close: closing the first entry keeps the header and the rest" {
  run python3 "$RM" close KI-01 --docs "$DOCS"
  [ "$status" -eq 0 ]
  grep -q 'Preamble that must survive' "$DOCS/KNOWN_ISSUES.md"
  grep -q '## Severity' "$DOCS/KNOWN_ISSUES.md"
  grep -q 'SURVIVOR-THREE' "$DOCS/KNOWN_ISSUES.md"
  [ "$(entries)" -eq 2 ]
}

@test "close: the other detail files are untouched" {
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ]
  grep -q 'SURVIVOR-ENH' "$DOCS/ENHANCEMENTS.md"
  grep -q 'SURVIVOR-UNK' "$DOCS/OPEN_QUESTIONS.md"
  grep -q 'ENHANCEMENTS.md#enh-01' "$DOCS/ROADMAP.md"
  grep -q 'OPEN_QUESTIONS.md#unk-01' "$DOCS/ROADMAP.md"
}

@test "close: an unknown id is refused and nothing changes" {
  local before; before="$(cat "$DOCS/KNOWN_ISSUES.md")"
  run python3 "$RM" close KI-99 --docs "$DOCS"
  [ "$status" -eq 1 ]
  [ "$(cat "$DOCS/KNOWN_ISSUES.md")" = "$before" ]
}

@test "close: an entry with no index row is refused" {
  # Red if the writer removes the entry and leaves the index consistent by
  # accident. A missing row means the roadmap was already wrong; say so.
  python3 - "$DOCS/ROADMAP.md" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
p.write_text("".join(l for l in p.read_text(encoding="utf-8").splitlines(keepends=True) if 'ki-02' not in l), encoding="utf-8")
PY
  local before; before="$(cat "$DOCS/KNOWN_ISSUES.md")"
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 1 ]
  [ "$(cat "$DOCS/KNOWN_ISSUES.md")" = "$before" ]
}

@test "close: works on enhancements too" {
  run python3 "$RM" close ENH-01 --docs "$DOCS"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'SURVIVOR-ENH' "$DOCS/ENHANCEMENTS.md")" -eq 0 ] || false
  [ "$(grep -c 'ENHANCEMENTS.md#enh-01' "$DOCS/ROADMAP.md")" -eq 0 ] || false
  grep -q 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md"
}

@test "check: a dangling index row is reported" {
  python3 - "$DOCS/KNOWN_ISSUES.md" <<'PY'
import sys, pathlib, re
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
i = t.index('<a id="ki-03"></a>')
p.write_text(t[:t.rindex('\n---\n', 0, i)] + "\n", encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ki-03"* || "$output" == *"KI-03"* ]]
}

@test "check: an entry with no index row is reported" {
  python3 - "$DOCS/ROADMAP.md" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
p.write_text("".join(l for l in p.read_text(encoding="utf-8").splitlines(keepends=True) if 'ki-03' not in l), encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
}

@test "close: a duplicated id is refused rather than guessed at" {
  cat >> "$DOCS/KNOWN_ISSUES.md" <<'EOF'

---

<a id="ki-02"></a>

## KI-02 — a second copy

**Severity:** Low
**Likelihood:** Rare

DUPLICATE-BODY
EOF
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 1 ]
  grep -q 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md"
}

@test "close: nothing is written when the result would not reconcile" {
  # THE ordering bug. close wrote both files and then ran the reconcile check,
  # so a refusal happened after the edits, and a failure writing the second
  # file left the first already changed.
  python3 - "$DOCS/ROADMAP.md" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
p.write_text("".join(l for l in p.read_text(encoding="utf-8").splitlines(keepends=True) if 'ki-03' not in l), encoding="utf-8")
PY
  local before_detail; before_detail="$(cat "$DOCS/KNOWN_ISSUES.md")"
  local before_index; before_index="$(cat "$DOCS/ROADMAP.md")"
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 1 ]
  [ "$(cat "$DOCS/KNOWN_ISSUES.md")" = "$before_detail" ]
  [ "$(cat "$DOCS/ROADMAP.md")" = "$before_index" ]
}

@test "close: prose between the last rule and the first anchor survives" {
  # Red while the header ends at the last preceding rule unconditionally while
  # entry parsing claims that rule only when the gap is blank. Text in the gap
  # then belongs to neither slice and is dropped on the next write.
  python3 - "$DOCS/KNOWN_ISSUES.md" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
i = t.index('<a id="ki-01"></a>')
p.write_text(t[:i] + "HEADER-PROSE-IN-THE-GAP\n\n" + t[i:], encoding="utf-8")
PY
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ]
  grep -q 'HEADER-PROSE-IN-THE-GAP' "$DOCS/KNOWN_ISSUES.md"
  grep -q 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md"
  grep -q 'SURVIVOR-THREE' "$DOCS/KNOWN_ISSUES.md"
}

@test "check: an index row pointing at the wrong anchor is reported" {
  # Red while reconciliation compares only the displayed ID. The link target is
  # what a reader follows, so a row can look right and go nowhere.
  python3 - "$DOCS/ROADMAP.md" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
p.write_text(p.read_text(encoding="utf-8").replace("KNOWN_ISSUES.md#ki-01", "KNOWN_ISSUES.md#wrong-anchor"), encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"KI-01"* ]]
}

@test "close: failure installing the second document restores both originals" {
  run python3 - "$RM" "$DOCS" <<'PY'
import importlib.util, pathlib, sys, os
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d = pathlib.Path(sys.argv[2]); before = {p: p.read_bytes() for p in d.iterdir()}
write, replace = pathlib.Path.write_text, os.replace
failed = False
def bad_write(p, *a, **kw):
    if p.parent == d and p.name == 'ROADMAP.md': raise OSError('injected second installation failure')
    return write(p, *a, **kw)
def bad_replace(src, dst):
    global failed
    if pathlib.Path(dst).name == 'ROADMAP.md' and not failed:
        failed = True
        raise OSError('injected second installation failure')
    return replace(src, dst)
pathlib.Path.write_text, os.replace = bad_write, bad_replace
try: m.cmd_close(d, 'KI-02')
except (OSError, SystemExit): pass
else: raise AssertionError('injection never fired')
assert failed, 'the refusal came from somewhere other than the injected fault'
assert all(p.read_bytes() == b for p,b in before.items()), 'partial close changed original'
assert set(d.iterdir()) == set(before), 'a file was added or removed'
PY
  [ "$status" -eq 0 ]
}

@test "check: wrong-file displayed IDs cannot disappear from reconciliation" {
  sed -i.bak 's/KNOWN_ISSUES.md#ki-01/WRONG.md#ki-01/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"wrong destination"* ]]
}

@test "check: mismatched detail and pointer ratings are refused" {
  sed -i.bak 's/first issue | Rare | High/first issue | Rare | Low/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"rating"* ]]
}

@test "check: rating order is validated independently of agreement" {
  python3 - "$DOCS/ROADMAP.md" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1]); s=p.read_text(encoding="utf-8").splitlines(True)
a=next(i for i,l in enumerate(s) if '[KI-01]' in l); b=a+2
s[a],s[b]=s[b],s[a];p.write_text(''.join(s), encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"order"* ]]
}

@test "QC T3-10: interrupted close restores originals and removes staging outside docs" {
  run python3 - "$RM" "$DOCS" <<'PY'
import importlib.util, pathlib, sys, os, tempfile
spec=importlib.util.spec_from_file_location('roadmap',sys.argv[1]); m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d=pathlib.Path(sys.argv[2]); before={p:p.read_bytes() for p in d.iterdir()}
replace, mkdtemp=os.replace, tempfile.mkdtemp
stages=[]
def stage(*a,**kw):
    p=pathlib.Path(mkdtemp(*a,**kw)); stages.append(p); return str(p)
def interrupt(src,dst):
    if pathlib.Path(dst).name=='ROADMAP.md': raise KeyboardInterrupt('injected interruption')
    return replace(src,dst)
tempfile.mkdtemp=stage; os.replace=interrupt
try: m.cmd_close(d,'KI-02')
except (KeyboardInterrupt,SystemExit): pass
else: raise AssertionError('interruption never fired')
assert all(p.read_bytes()==b for p,b in before.items()), 'interruption left a partial close'
assert stages and all(not p.is_relative_to(d) for p in stages), 'staging was inside docs'
assert all(not p.exists() for p in stages), 'staging leaked'
assert set(d.iterdir())==set(before), 'temporary file leaked'
PY
  [ "$status" -eq 0 ]
}

@test "F-07: the documented roadmap commands close one entry and detect drift" {
  # Fails if the SOP has no executable close/check path, or if that path ignores failure.
  python3 - "$BATS_TEST_DIRNAME/../SKILL.md" "$TEST_TMP/commands.sh" <<'PY'
import pathlib, re, sys
sys.path.insert(0, str(pathlib.Path(sys.argv[1]).resolve().parents[2] / 'tests')); from fence import fence
pathlib.Path(sys.argv[2]).write_text(fence(sys.argv[1], 'roadmap-close').replace('<entry-id>', 'KI-02'), encoding="utf-8")
PY
  cd "$TEST_TMP"
  run bash "$TEST_TMP/commands.sh"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md")" -eq 0 ] || false
  grep -q 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md"
  grep -q 'SURVIVOR-THREE' "$DOCS/KNOWN_ISSUES.md"
  sed -i.bak 's/ki-01/wrong-anchor/' "$DOCS/ROADMAP.md"
  python3 - "$TEST_TMP/commands.sh" <<'PYCODE'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); p.write_text('\n'.join(l for l in p.read_text(encoding="utf-8").splitlines() if ' check ' in l) + '\n', encoding="utf-8")
PYCODE
  run bash "$TEST_TMP/commands.sh"
  [ "$status" -eq 1 ]
}

@test "QC T3-10: missing trailing pipe refuses with a diagnostic instead of IndexError" {
  python3 - "$DOCS/ROADMAP.md" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1]); p.write_text(p.read_text(encoding="utf-8").replace('| [KI-01](KNOWN_ISSUES.md#ki-01) | first issue | Rare | High |','| [KI-01](KNOWN_ISSUES.md#ki-01)'), encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing:"* ]] || false
  [[ "$output" != *"Traceback"* ]]
}

# ---------------------------------------------------------------------------
# ENH-30 — a roadmap reference carries a greppable fragment, and check verifies
# it still appears in the file cited beside it.
#
# Tests marked CONTROL assert status 0 and so pass before the feature exists.
# They are here because the other half of getting this right is not flagging
# correct references: a checker that refused everything would satisfy the rest.
# ---------------------------------------------------------------------------

# Put reference text into KI-01's body. Multi-line input is supported, because
# a real **Where:** field wraps and three entries in this repo do.
#
# Refuses unless the marker occurs exactly once, and checks it was consumed.
# Without both, a missing marker left the fixture unchanged and reported
# success, so a CONTROL test then passed against an entry that never received
# the reference under test.
put_ref() {
  local tmp="$TEST_TMP/ki.md" n
  n="$(grep -cx 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md" || true)"
  if [ "$n" != 1 ]; then
    echo "put_ref: expected one SURVIVOR-ONE marker, found $n" >&2
    return 1
  fi
  printf '%s\n' "$1" > "$TEST_TMP/ref.txt"
  # The entry's own Where field gives way to the one under test.
  python3 -c 'import pathlib,sys; p=pathlib.Path(sys.argv[1]); p.write_text(p.read_text(encoding="utf-8").replace("**Where:** [docs](.)\n", "", 1), encoding="utf-8")' "$DOCS/KNOWN_ISSUES.md"
  awk -v f="$TEST_TMP/ref.txt" '
    $0 == "SURVIVOR-ONE" { while ((getline l < f) > 0) print l; next }
    { print }
  ' "$DOCS/KNOWN_ISSUES.md" > "$tmp" && mv "$tmp" "$DOCS/KNOWN_ISSUES.md"
  if grep -qx 'SURVIVOR-ONE' "$DOCS/KNOWN_ISSUES.md"; then
    echo "put_ref: marker survived the substitution" >&2
    return 1
  fi
}

# The scratch source tree the links resolve into: ../skills/x.sh from $DOCS.
seed_source() {
  mkdir -p "$TEST_TMP/skills/subdir"
  printf 'guard() {\n  timed_out "$ERR" || return 1\n}\n' > "$TEST_TMP/skills/x.sh"
  printf 'other_guard() {\n  :\n}\n' > "$TEST_TMP/skills/y.sh"
}

# Fails if check exits 0 while an entry still carries a line anchor.
@test "refs: a #Lnn line anchor fails the check" {
  seed_source
  put_ref '**Where:** [x.sh:2](../skills/x.sh#L2) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"line anchor"* ]] || false
}

# Fails if a quoted fragment that is nowhere in the cited file is accepted.
@test "refs: a fragment absent from the cited file fails the check" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `no_such_function`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fragment absent"* ]] || false
}

# CONTROL. Fails if a correct reference is reported as a problem.
@test "refs: a fragment present in the cited file passes" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if a link to a deleted or renamed file is accepted.
@test "refs: a cited path missing from the tree fails the check" {
  seed_source
  put_ref '**Where:** [gone.sh](../skills/gone.sh) — `guard`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cited path missing"* ]] || false
}

# CONTROL. Fails if the checker reads an entry's own example as a real
# reference. ENH-30 demonstrates the banned form in a fence; successors will.
@test "refs: a #Lnn shown inside a fenced block is not a finding" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `guard`

```markdown
before:  [x.sh:2](../skills/x.sh#L2)
```'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if an entry can name where a bug lives with nothing greppable.
@test "refs: a file link with no fragment fails the check" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) and the guard it holds'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no fragment"* ]] || false
}

# Fails if one verified fragment is allowed to certify a whole entry. This is
# the false green both external reviewers attacked: the entry reports verified
# while y.sh rots unwatched.
@test "refs: a second file link without a fragment fails, even when the first has one" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`, [y.sh](../skills/y.sh)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no fragment"* ]] || false
  [[ "$output" == *"y.sh"* ]] || false
}

# CONTROL. Fails if the checker reads only the first line of the field: the
# fragment for y.sh is on line 2, and KI-47, KI-48 and KI-49 all wrap.
@test "refs: a Where field wrapped onto a second line is read whole" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`,
[y.sh](../skills/y.sh) — `other_guard`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if a reference on the field's second line goes unchecked.
#
# The control above asserts a wrapped field stays clean, which cannot detect
# the field being truncated: dropping a valid reference produces no finding
# either way. Measured -- truncating the field left that control green. This
# puts a fragment that is absent from the cited file on line 2, so the second
# line must actually be read for the check to fail.
@test "refs: a bad reference on the field's second line is still checked" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`,
[y.sh](../skills/y.sh) — `no_such_symbol`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fragment absent"* ]] || false
  [[ "$output" == *"y.sh"* ]] || false
}

# Fails if fence tracking toggles on the inner three-backtick line: `inside`
# stays true past the real close and every later reference disappears, which is
# a false green rather than a false alarm.
#
# EXACTLY ONE inner three-backtick line, and that is load-bearing. With two,
# the toggles land evenly and the Where line ends up unfenced either way -- the
# first version of this test passed under mutation and proved nothing. With
# one, breaking the length rule leaves the fence open across the Where line and
# the anchor goes unseen.
@test "refs: a four-backtick fence does not swallow the rest of the entry" {
  seed_source
  put_ref '````markdown
```
inner fence
````

**Where:** [x.sh:2](../skills/x.sh#L2) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"line anchor"* ]] || false
}

# Fails if a link carrying a title is not parsed. The fragment is absent from
# x.sh, so a parsed link reports "fragment absent" while an unparsed one is
# refused as not in the accepted reference form. The input carries no line
# anchor, so no other check can produce the asserted finding.
@test "refs: a link carrying a title is parsed, not skipped" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh "the guard") — `no_such_function`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fragment absent from ../skills/x.sh"* ]] || false
  [[ "$output" != *"accepted reference form"* ]] || false
}

# CONTROL. Fails if an existence-only reference is forced to carry a fragment.
# ENH-04 cites a directory and ENH-07 cites a skill folder.
@test "refs: a directory link needs no fragment" {
  seed_source
  put_ref '**Where:** [subdir](../skills/subdir)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if a degenerate fragment certifies a reference. A four-backtick inline
# span parses down to a single space, which is present in every file.
@test "refs: a whitespace-only fragment fails the check" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — ` `'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fragment too weak"* ]] || false
}

# Fails if a line anchor outside the **Where:** field escapes the check.
#
# The two rules have different scopes and conflating them leaves a false green:
# a fragment is required where the bug lives, so that requirement is scoped to
# **Where:**, but no entry may carry a line anchor ANYWHERE. KI-07 and KI-17
# both cite one in prose, and a gate that reports the roadmap clean while two
# anchors remain is the failure ENH-30 exists to remove.
@test "refs: a #Lnn line anchor in prose fails the check" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`

The behaviour is set by [x.sh:2](../skills/x.sh#L2) and nothing else.'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"line anchor"* ]] || false
}

# Fails if a link whose target is a near-miss typo escapes verification.
#
# `[x.sh](skills/x.sh)` is missing the `../`, so it resolves to `docs/skills/x.sh`
# and nothing is there. Measured before this test existed: exit 0 with no
# finding at all — a recognised link, silently skipped, which is the very thing
# `_references` refuses to do for an unrecognised one. Once the conversion
# removes every line anchor, no other check would catch it.
@test "refs: a near-miss target with no ../ prefix is a finding, not a skip" {
  seed_source
  put_ref '**Where:** [x.sh](skills/x.sh) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cited path missing"* ]] || false
}

# CONTROL. Fails if a legitimate doc-relative link is forced to carry a
# fragment. ENH-05 cites two plan documents exactly this way, and they resolve
# inside docs/ rather than into the source tree, so there is no code for a
# fragment to anchor to. This test is what stops the fix above over-reaching.
@test "refs: a doc-relative link inside docs needs no fragment" {
  seed_source
  mkdir -p "$DOCS/superpowers/plans"
  printf '# a plan\n' > "$DOCS/superpowers/plans/p.md"
  put_ref '**Where:** [p.md](superpowers/plans/p.md)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if a link shape the parser cannot read is treated as absence of a
# reference rather than as a finding.
#
# A target containing a space matches no accepted form, so LINK does not match
# it while the `](` is still there. That is the one case where "I did not
# understand this" must not become "there was nothing here" — every other
# check in this pass is downstream of a link the parser recognised.
#
# Written after the code, so its discrimination is established by mutation
# rather than by having watched it go red first: removing the raise leaves the
# entry reported clean.
@test "refs: an unparseable link shape is a finding, not an absence" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/my file.sh) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not in the accepted reference form"* ]] || false
}

# CONTROL. Fails if the fragment requirement leaks out of the **Where:** field.
#
# The two rules have deliberately different scopes: no line anchor anywhere, but
# a fragment only where the bug lives. KI-07 and KI-17 both link a file in prose
# after their Where field, and requiring a fragment there would make those
# entries unwritable. Nothing else asserts this, so a change that tightened the
# scope would pass every other test.
@test "refs: a file link in prose needs no fragment" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`

The same guard is reached from [y.sh](../skills/y.sh) during startup.'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# CONTROL. Fails if a tilde fence is not treated as a fence.
#
# CommonMark allows ~~~ as well as ```, and an entry may show a banned reference
# inside one. Untested until now: no roadmap file uses tilde fences, so this
# guards a path that has never run on real content.
@test "refs: a tilde-fenced example is not a finding" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`

~~~markdown
before:  [x.sh:2](../skills/x.sh#L2)
~~~'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if a fragment that occurs more than once in the cited file is accepted.
#
# "Greppable" promises one hit, and the conversion verified all 89 fragments as
# occurring exactly once -- CHANGELOG says so. The gate only tested presence,
# so the enforced guarantee was weaker than the documented one: a fragment
# chosen as unique can become ambiguous later, when the guarded code is copied
# elsewhere in the same file, with nothing failing.
@test "refs: a fragment occurring twice in the cited file fails the check" {
  seed_source
  printf 'guard() {\n  timed_out "$ERR" || return 1\n}\n\nguard_again() {\n  timed_out "$ERR" || return 1\n}\n' \
    > "$TEST_TMP/skills/x.sh"
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"occurs more than once"* ]] || false
}

# Fails if an unbalanced backtick makes the links after it disappear.
#
# The masking pass blanks code spans before finding links, so a lone backtick
# swallows the rest of the field -- including the `](` that LOOSE watches for.
# _references then returns [] and the entry reports clean. That is precisely
# the "unrecognised links must be findings, never silently missing references"
# contract the function's own docstring states, and the guard cannot catch it
# because the evidence was erased in the same pass.
@test "refs: an unbalanced backtick in the field is a finding, not silence" {
  seed_source
  put_ref '**Where:** the `guard helper in [x.sh](../skills/x.sh) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
}

# Fails if a KI or ENH entry with no parseable **Where:** field is skipped
# silently. A list item, a `**Where**:` typo or a dropped field all yield "",
# and verify_references answers that with a bare continue -- so the entry is
# never checked and the gate still says verified. Open questions legitimately
# have no Where field; known issues and enhancements do not.
@test "refs: an entry whose Where field does not parse is a finding" {
  seed_source
  put_ref '- **Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
}

# Fails if a link with an empty target is treated as an existence-only
# reference. `docs / ""` resolves to docs itself, which is a directory that
# exists, so a doc-internal anchor link passes the directory exemption and is
# never checked against anything.
@test "refs: a link with an empty target is not an existence-only reference" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`, [KI-42](#ki-42)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
}

# CONTROL. Fails if a non-filesystem URL is stat-ed. The escape tests for
# "://", so an authority-less scheme such as mailto: falls through and is
# reported as a missing path that no author can satisfy.
@test "refs: a mailto link is left alone, not reported missing" {
  seed_source
  put_ref '**Where:** [x.sh](../skills/x.sh) — `timed_out "$ERR"`, [owner](mailto:someone@example.com)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# Fails if a reference outside the repository is read rather than refused.
#
# The repository here is $TEST_TMP/repo, so the outside file still sits inside
# the test's own temp tree and teardown removes it. The file is unreadable: a
# check that refuses on containment reports "outside repository", while one
# that reads first reports "cannot read cited path" instead.
@test "refs: a relative target outside the repository is refused, not read" {
  mkdir -p "$TEST_TMP/repo"
  mv "$DOCS" "$TEST_TMP/repo/docs"
  DOCS="$TEST_TMP/repo/docs"
  printf 'sentinel-value-for-this-test\n' > "$TEST_TMP/outside.txt"
  chmod 000 "$TEST_TMP/outside.txt"
  put_ref '**Where:** [outside](../../outside.txt) — `sentinel-value-for-this-test`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cited path outside repository: ../../outside.txt"* ]] || false
  [[ "$output" != *"cannot read"* ]] || false
}

# Same property for an absolute target, which pathlib lets win outright over
# the docs directory it is joined to. Kept inside the test's temp tree.
@test "refs: an absolute target outside the repository is refused, not read" {
  mkdir -p "$TEST_TMP/repo"
  mv "$DOCS" "$TEST_TMP/repo/docs"
  DOCS="$TEST_TMP/repo/docs"
  printf 'sentinel-value-for-this-test\n' > "$TEST_TMP/outside.txt"
  chmod 000 "$TEST_TMP/outside.txt"
  put_ref "**Where:** [outside]($TEST_TMP/outside.txt) — \`sentinel-value-for-this-test\`"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"absolute path: $TEST_TMP/outside.txt"* ]] || false
  [[ "$output" != *"cannot read"* ]] || false
}

# Fails if a reference-style link is verified without being checked. The
# parser recognises inline links only, and a reference-style link contains no
# inline `](` for the refusal guard to see, so the entry reported verified with
# no fragment at all.
@test "refs: a reference-style link is refused, not silently verified" {
  seed_source
  put_ref '**Where:** [x.sh][src] holds the guard

[src]: ../skills/x.sh'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"KI-01: a link in this Where field is not in the accepted reference form"* ]] || false
}

# The rating scales come from the templates bundled beside roadmap.py. These
# tests run a copy of the skill so they can edit its templates.
skill_copy() {
  export SKILL="$TEST_TMP/skill"
  mkdir -p "$SKILL"
  cp "$RM" "$(dirname "$RM")"/*-template.md "$SKILL/"
  export RMC="$SKILL/roadmap.py"
}

@test "scales: a level added to a template is accepted in rank order" {
  # Fails while the ranks are hard-coded: an unknown level breaks the order check.
  skill_copy
  python3 - "$SKILL/KNOWN_ISSUES-template.md" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
row = next(l for l in t.splitlines(True) if l.startswith('| **Medium** |'))
p.write_text(t.replace(row, '| **Severe** | Between high and medium. |\n' + row, 1), encoding="utf-8")
PY
  grep -q '^| \*\*Severe\*\*' "$SKILL/KNOWN_ISSUES-template.md" || false
  sed -i.bak 's/^\*\*Severity:\*\* Medium/**Severity:** Severe/' "$DOCS/KNOWN_ISSUES.md"
  sed -i.bak 's/doomed issue | Likely | Medium/doomed issue | Likely | Severe/' "$DOCS/ROADMAP.md"
  run python3 "$RMC" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "scales: a reordered template changes the accepted order" {
  # Fails while the ranks are hard-coded: Low before Medium is refused.
  skill_copy
  python3 - "$SKILL/KNOWN_ISSUES-template.md" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); s = p.read_text(encoding="utf-8").splitlines(True)
m = next(i for i, l in enumerate(s) if l.startswith('| **Medium** |'))
l = next(i for i, l in enumerate(s) if l.startswith('| **Low** |'))
s[m], s[l] = s[l], s[m]; p.write_text(''.join(s), encoding="utf-8")
PY
  sed -i.bak 's/^\*\*Severity:\*\* Medium/**Severity:** LOWTMP/; s/^\*\*Severity:\*\* Low/**Severity:** Medium/; s/LOWTMP/Low/' "$DOCS/KNOWN_ISSUES.md"
  sed -i.bak 's/doomed issue | Likely | Medium/doomed issue | Likely | Low/; s/third issue | Almost always | Low/third issue | Almost always | Medium/' "$DOCS/ROADMAP.md"
  run python3 "$RMC" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "scales: a missing, empty or repeated scale is refused by name" {
  # Fails if a broken scale table is silently ignored instead of refused.
  skill_copy
  cp "$SKILL/KNOWN_ISSUES-template.md" "$TEST_TMP/ki.orig"
  for broken in missing tableless empty repeated; do
    cp "$TEST_TMP/ki.orig" "$SKILL/KNOWN_ISSUES-template.md"
    python3 - "$SKILL/KNOWN_ISSUES-template.md" "$broken" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8"); how = sys.argv[2]
rows = re.compile(r'^\| \*\*(Critical|High|Medium|Low)\*\* \|.*\n', re.M)
if how == 'missing':
    t = t.replace('## Severity', '## Seriousness', 1)
elif how == 'tableless':
    # The heading stays; its table goes, so the next section's table is nearest.
    t = re.sub(r'(## Severity\n)(?:.*\n)*?(?=## )', r'\1\nNo table.\n\n', t, count=1)
elif how == 'empty':
    t = rows.sub('', t)
else:
    first = rows.search(t)[0]
    t = t.replace(first, first + first, 1)
p.write_text(t, encoding="utf-8")
PY
    run python3 "$RMC" check --docs "$DOCS"
    [ "$status" -eq 1 ] || false
    [[ "$output" == *"KNOWN_ISSUES-template.md"* ]] || false
    [[ "$output" == *"Severity"* ]] || false
  done
}

@test "scales: an unknown Kind is refused" {
  # Fails while Kind is only compared between the entry and its row, never against the scale.
  sed -i.bak 's/^\*\*Kind:\*\* Verification/**Kind:** Maybe/' "$DOCS/OPEN_QUESTIONS.md"
  sed -i.bak 's/a question | Verification/a question | Maybe/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown Kind: UNK-01"* ]]
}

@test "init: a fresh set-up passes the check" {
  # Fails if init leaves the templates' example rows in place (KI-40).
  NEW="$TEST_TMP/fresh/docs"
  run python3 "$RM" init --docs "$NEW"
  [ "$status" -eq 0 ] || false
  run python3 "$RM" check --docs "$NEW"
  [ "$status" -eq 0 ]
}

@test "init never touches an existing file, including a dangling symlink" {
  skip_on_windows "ln -s makes a copy without Developer Mode"
  # Fails if init overwrites a file the project already has, or writes through a symlink.
  NEW="$TEST_TMP/partial/docs"; mkdir -p "$NEW"
  printf 'KEEP\n' > "$NEW/ENHANCEMENTS.md"
  ln -s "$TEST_TMP/nowhere.md" "$NEW/OPEN_QUESTIONS.md"
  run python3 "$RM" init --docs "$NEW"
  [ "$status" -eq 0 ] || false
  [ "$(cat "$NEW/ENHANCEMENTS.md")" = "KEEP" ] || false
  [ -L "$NEW/OPEN_QUESTIONS.md" ] || false
  [ ! -e "$TEST_TMP/nowhere.md" ] || false
  [ -f "$NEW/ROADMAP.md" ] || false
  [ -f "$NEW/KNOWN_ISSUES.md" ]
}

@test "init: a failure after the first file is created removes only what init created" {
  # Fails if a failed init leaves a partial set or a new docs/ behind, or removes a file it did not create.
  NEW="$TEST_TMP/broken/docs"; mkdir -p "$NEW"
  printf 'KEEP\n' > "$NEW/ENHANCEMENTS.md"
  FRESH="$TEST_TMP/fresh-broken/docs"
  run python3 - "$RM" "$NEW" "$FRESH" <<'PY'
import builtins, importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import os
REAL = os.open
for target in sys.argv[2:]:
    created = []
    def flaky(path, flags, *a, **kw):
        if flags & os.O_EXCL:
            created.append(path)
            if len(created) == 2:
                raise OSError('injected failure on the second file')
        return REAL(path, flags, *a, **kw)
    m.os.open = flaky
    try:
        m.cmd_init(pathlib.Path(target))
    except SystemExit as e:
        print('exit', e.code)
PY
  [[ "$output" == *"exit 1"*"exit 1"* ]] || false
  [ "$(cat "$NEW/ENHANCEMENTS.md")" = "KEEP" ] || false
  [ "$(ls -A "$NEW")" = "ENHANCEMENTS.md" ] || false
  [ ! -e "$FRESH" ] || false
  # The parent init made for docs/ goes too.
  [ ! -e "$TEST_TMP/fresh-broken" ]
}

@test "init: a file replaced by someone else during set-up survives the rollback" {
  # Fails if rollback unlinks by name, deleting a file another writer put in place.
  NEW="$TEST_TMP/race/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import builtins, importlib.util, os, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import os
REAL = os.open
docs = pathlib.Path(sys.argv[2]); opened = []
def flaky(path, flags, *a, **kw):
    if flags & os.O_EXCL:
        opened.append(pathlib.Path(path))
        if len(opened) == 2:
            # Another writer replaces the first file, then this init fails. The original is
            # moved aside, not deleted, so Linux cannot hand its inode to the replacement.
            os.rename(opened[0], opened[0].with_name('moved-aside'))
            opened[0].write_text('THEIRS\n', encoding="utf-8")
            raise OSError('injected failure on the second file')
    return REAL(path, flags, *a, **kw)
m.os.open = flaky
try:
    m.cmd_init(docs)
except SystemExit as e:
    print('exit', e.code)
print('first:', opened[0].read_text(encoding="utf-8").strip() if opened[0].exists() else 'GONE')
PY
  [[ "$output" == *"exit 1"* ]] || false
  [[ "$output" == *"first: THEIRS"* ]]
}

@test "init: a file another init created meanwhile is left in place, not a failure" {
  # Fails if a concurrent init's file makes this one roll back, leaving the set incomplete.
  NEW="$TEST_TMP/twin/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import builtins, importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import os
REAL = os.open
docs = pathlib.Path(sys.argv[2]); seen = []
def racing(path, flags, *a, **kw):
    if flags & os.O_EXCL:
        seen.append(path)
        if len(seen) == 2:
            builtins.open(path, 'w').write('OTHER INIT\n')
    return REAL(path, flags, *a, **kw)
m.os.open = racing
try:
    print('rc', m.cmd_init(docs))
except SystemExit as e:
    print('exit', e.code)
print(sorted(p.name for p in docs.iterdir()))
PY
  [[ "$output" == *"rc 0"* ]] || false
  [[ "$output" == *"['ENHANCEMENTS.md', 'KNOWN_ISSUES.md', 'OPEN_QUESTIONS.md', 'ROADMAP.md']"* ]]
}

@test "init: a termination signal mid-set-up rolls back" {
  skip_on_windows "native Python receives no POSIX signals"
  # Fails if SIGTERM kills init with a partial set on disk.
  NEW="$TEST_TMP/term/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import builtins, importlib.util, os, pathlib, signal, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import os
REAL = os.open
count = []
def killed(path, flags, *a, **kw):
    if flags & os.O_EXCL:
        count.append(path)
        if len(count) == 3:
            os.kill(os.getpid(), signal.SIGTERM)
    return REAL(path, flags, *a, **kw)
m.os.open = killed
try:
    m.cmd_init(pathlib.Path(sys.argv[2]))
except SystemExit as e:
    print('exit', e.code)
PY
  [[ "$output" == *"exit 1"* ]] || false
  [ ! -e "$TEST_TMP/term" ]
}

@test "init: a docs path that is a file is refused cleanly" {
  # Fails if init crashes with a traceback when --docs names a file.
  printf 'x\n' > "$TEST_TMP/afile"
  run python3 "$RM" init --docs "$TEST_TMP/afile"
  [ "$status" -eq 1 ] || false
  [[ "$output" != *Traceback* ]] || false
  [ "$(cat "$TEST_TMP/afile")" = "x" ]
}

@test "init and check refuse a stray entry id" {
  # Fails if `init KI-01` is read as `init`, setting up files the user did not mean to create.
  run python3 "$RM" init KI-01 --docs "$TEST_TMP/stray/docs"
  [ "$status" -ne 0 ] || false
  [ ! -e "$TEST_TMP/stray" ] || false
  run python3 "$RM" check KI-01 --docs "$DOCS"
  [ "$status" -ne 0 ]
}

@test "init: keeps each template's header and scales" {
  # Fails if stripping the example entries also strips the scale tables or the index tables.
  NEW="$TEST_TMP/hdr/docs"
  run python3 "$RM" init --docs "$NEW"
  [ "$status" -eq 0 ] || false
  grep -q '^## Severity' "$NEW/KNOWN_ISSUES.md" || false
  grep -q '^## Likelihood' "$NEW/KNOWN_ISSUES.md" || false
  grep -q '^| ID | Issue |' "$NEW/ROADMAP.md"
}

@test "--docs may come before the subcommand" {
  # Fails if the option is accepted only after the subcommand, breaking the old spelling.
  run python3 "$RM" --docs "$DOCS" check
  [ "$status" -eq 0 ]
}

@test "init: a folder another init made meanwhile is used, not a failure" {
  # Fails if mkdir losing a race to a concurrent init rolls this one back.
  NEW="$TEST_TMP/mk/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
real = pathlib.Path.mkdir
def racing(self, *a, **kw):
    real(self, *a, **kw)        # someone else made it first
    return real(self, *a, **kw)
pathlib.Path.mkdir = racing
try:
    print('rc', m.cmd_init(pathlib.Path(sys.argv[2])))
except SystemExit as e:
    print('exit', e.code)
PY
  [[ "$output" == *"rc 0"* ]] || false
  [ -f "$NEW/ROADMAP.md" ]
}

@test "init: a signal between creating a file and recording it still rolls it back" {
  skip_on_windows "native Python receives no POSIX signals"
  # Fails if a file made just before SIGTERM is left behind because it was never recorded.
  NEW="$TEST_TMP/gap/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import importlib.util, os, pathlib, signal, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
real, calls = os.fstat, []
def fstat(fd):
    calls.append(fd)
    if len(calls) == 2:
        os.kill(os.getpid(), signal.SIGTERM)   # the file exists; it is not yet recorded
    return real(fd)
m.os.fstat = fstat
try:
    m.cmd_init(pathlib.Path(sys.argv[2]))
except SystemExit as e:
    print('exit', e.code)
PY
  [[ "$output" == *"exit 1"* ]] || false
  [ ! -e "$TEST_TMP/gap" ]
}

@test "init: the caller's blocked signals stay blocked" {
  skip_on_windows "native Python receives no POSIX signals"
  # Fails if init unblocks a signal its caller had deliberately blocked.
  NEW="$TEST_TMP/mask/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import importlib.util, pathlib, signal, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM})
m.cmd_init(pathlib.Path(sys.argv[2]))
print('still blocked', signal.SIGTERM in signal.pthread_sigmask(signal.SIG_BLOCK, set()))
PY
  [[ "$output" == *"still blocked True"* ]]
}

@test "init: a file whose identity cannot be read is left and reported, not removed" {
  skip_on_windows "the injected race does not reproduce on NTFS"
  # Fails if rollback unlinks by name a file whose ownership it never confirmed: another
  # writer may have replaced it, as here, and that file must survive (F-126).
  NEW="$TEST_TMP/nofstat/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import importlib.util, os, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
docs = pathlib.Path(sys.argv[2])
def fstat(fd):
    # Another writer replaces the new file, then the identity read fails.
    first = docs / "ROADMAP.md"
    os.unlink(first); first.write_text("THEIRS\n", encoding="utf-8")
    raise OSError('injected fstat failure')
m.os.fstat = fstat
try:
    m.cmd_init(docs)
except SystemExit as e:
    print('exit', e.code)
print('first:', (docs / "ROADMAP.md").read_text(encoding="utf-8").strip() if (docs / "ROADMAP.md").exists() else 'GONE')
PY
  [[ "$output" == *"exit 1"* ]] || false
  [[ "$output" == *"removal skipped for"*"ROADMAP.md"*"inspect it before retrying"* ]] || false
  [[ "$output" == *"first: THEIRS"* ]]
}

@test "init: a removal that fails does not stop the rest of the rollback" {
  # Fails if one failed unlink leaves later files behind, or the message hides what was left.
  NEW="$TEST_TMP/partial/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import builtins, importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
real_unlink, seen = pathlib.Path.unlink, []
def unlink(self, *a, **kw):
    if self.name == "ROADMAP.md":
        raise OSError("injected")
    return real_unlink(self, *a, **kw)
pathlib.Path.unlink = unlink
real_open, n = m.os.open, []
def failing_open(path, *a, **kw):
    n.append(path)
    if len(n) == 3:
        raise OSError("injected failure on the third file")
    return real_open(path, *a, **kw)
m.os.open = failing_open
try:
    m.cmd_init(pathlib.Path(sys.argv[2]))
except SystemExit as e:
    print('exit', e.code)
print(sorted(p.name for p in pathlib.Path(sys.argv[2]).iterdir()))
PY
  [[ "$output" == *"exit 1"* ]] || false
  [[ "$output" == *"could not remove"*"ROADMAP.md"* ]] || false
  [[ "$output" == *"['ROADMAP.md']"* ]]
}

@test "check: a known issue or enhancement with no Where field is a finding (KI-56)" {
  # Fails if an entry whose Where line was deleted is skipped and "references verified" printed.
  python3 - "$DOCS/KNOWN_ISSUES.md" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
p.write_text(re.sub(r"^\*\*Where:\*\*.*\n", "", t, count=1, flags=re.M), encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"no Where field"* ]]
}

# --- KI-57: close never loses an edit, and keeps the file's own bytes ---------

# close_with <python body run after load>: cmd_close with a hook run after the
# documents were read and checked, just before they are installed.
close_with() {
  python3 - "$RM" "$DOCS" "$1" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d = pathlib.Path(sys.argv[2]); real = m.reconcile
def hooked(*a, **kw):
    result = real(*a, **kw)
    if a[1:] or kw:          # the proposed-documents call, after load
        exec(sys.argv[3], {"d": d})
    return result
m.reconcile = hooked
try: m.cmd_close(d, 'KI-02')
except SystemExit as e: print('exit', e.code)
PY
}

@test "close: an edit to the detail file after it was read aborts the close" {
  # Fails if close installs documents built from a read that an editor has since changed (KI-57).
  run close_with 'p = d / "KNOWN_ISSUES.md"; p.write_text(p.read_text(encoding="utf-8") + "\nEDITOR-ENTRY\n", encoding="utf-8")'
  [[ "$output" == *"exit 1"* ]] || false
  grep -q 'EDITOR-ENTRY' "$DOCS/KNOWN_ISSUES.md" || false
  grep -q 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md" || false
  grep -q 'KNOWN_ISSUES.md#ki-02' "$DOCS/ROADMAP.md"
}

@test "close: an edit to the index after it was read aborts the close" {
  # Fails if only the first file is re-checked before either is replaced.
  run close_with 'p = d / "ROADMAP.md"; p.write_text(p.read_text(encoding="utf-8") + "\nEDITOR-ROW\n", encoding="utf-8")'
  [[ "$output" == *"exit 1"* ]] || false
  grep -q 'EDITOR-ROW' "$DOCS/ROADMAP.md" || false
  grep -q 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md"
}

# close_after_first <action>: run close with os.replace wrapped so that, once the first file
# has really been replaced, an editor rewrites it and <action> runs; prints the exit code
# and the detail file.
close_after_first() {
  python3 - "$RM" "$DOCS" "$1" <<'PY'
import importlib.util, os, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d = pathlib.Path(sys.argv[2]); real = os.replace; fired = []
def replace(src, dst):
    if pathlib.Path(dst).name == "ROADMAP.md" and sys.argv[3] == "fail":
        raise OSError("injected failure on the second file")
    real(src, dst)
    if pathlib.Path(dst).name == "KNOWN_ISSUES.md" and not fired:   # once: never after a rollback
        (d / "KNOWN_ISSUES.md").write_text("EDITOR-REWRITE\n", encoding="utf-8")
        if sys.argv[3] == "edit-index":
            p = d / "ROADMAP.md"; p.write_text(p.read_text(encoding="utf-8") + "EDITOR-ROW\n", encoding="utf-8")
        fired.append(1)
m.os.replace = replace
try: m.cmd_close(d, 'KI-02')
except SystemExit as e: print('exit', e.code)
assert fired, 'the fault never fired'
print('detail:', (d / "KNOWN_ISSUES.md").read_text(encoding="utf-8").strip())
PY
}

@test "close: rollback never overwrites an edit made after the first replacement" {
  skip_on_windows "it compares a /tmp path with the Windows path Python prints"
  # Fails if rollback restores the original over a file an editor changed after close replaced
  # it, or keeps its recovery copies where the test's cleanup cannot reach them.
  run close_after_first fail
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"exit 1"* ]] || false
  [ "$(cat "$DOCS/KNOWN_ISSUES.md")" = EDITOR-REWRITE ] || false
  [[ "$output" == *"retained at $TEST_TMP/"* ]]
}

@test "close: a refusal whose rollback keeps an edit still names its cause" {
  # Fails if the kept-edit message prints the bare exception, "(ROADMAP.md)", instead of saying
  # ROADMAP.md changed since it was read (pass 3, Gemini 11). The index really changes, so the
  # check that detects it runs too (pass 4, Codex 14).
  run close_after_first edit-index
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"exit 1"* ]] || false
  [[ "$output" == *"installation failed (ROADMAP.md changed since it was read)"* ]] || false
  [[ "$output" == *"was left as it is"* ]] || false
  [ "$(cat "$DOCS/KNOWN_ISSUES.md")" = EDITOR-REWRITE ] || false
  grep -q EDITOR-ROW "$DOCS/ROADMAP.md"
}

@test "close: CRLF line endings and trailing whitespace survive byte for byte" {
  # Fails if close rebuilds line boundaries, turning CRLF into LF or trimming a survivor.
  sed -i.bak 's/^SURVIVOR-ONE$/SURVIVOR-ONE  /' "$DOCS/KNOWN_ISSUES.md"
  python3 - "$DOCS" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
for n in ("KNOWN_ISSUES.md", "ROADMAP.md"):
    p = d / n; p.write_bytes(p.read_bytes().replace(b"\n", b"\r\n"))
PY
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ] || false
  python3 - "$DOCS" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
k = (d / "KNOWN_ISSUES.md").read_bytes(); r = (d / "ROADMAP.md").read_bytes()
assert b"\n" not in k.replace(b"\r\n", b""), "a bare LF appeared in KNOWN_ISSUES.md"
assert b"\n" not in r.replace(b"\r\n", b""), "a bare LF appeared in ROADMAP.md"
assert b"SURVIVOR-ONE  \r\n" in k, "trailing whitespace was trimmed"
assert b"DOOMED-BODY" not in k and b"ki-02" not in r
PY
}

@test "close: a file without a final newline keeps that form" {
  # Fails if close adds a final newline the file never had.
  printf '%s' "$(cat "$DOCS/KNOWN_ISSUES.md")" > "$DOCS/KNOWN_ISSUES.md"
  [ "$(tail -c 1 "$DOCS/KNOWN_ISSUES.md")" = "E" ] || false
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ] || false
  [ "$(grep -c 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md")" -eq 0 ] || false
  [ "$(tail -c 1 "$DOCS/KNOWN_ISSUES.md")" = "E" ]
}

# --- KI-58: check sees drift it used to miss ---------------------------------

@test "check: four blank files fail" {
  # Fails if empty files pass because nothing requires a heading or a pointer table.
  for f in ROADMAP.md KNOWN_ISSUES.md ENHANCEMENTS.md OPEN_QUESTIONS.md; do : > "$DOCS/$f"; done
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"structure"* ]]
}

@test "check: an anchor inside a fenced example is not a duplicate" {
  # Fails if a fenced example holding a real entry's anchor is read as a second entry.
  python3 - "$DOCS/KNOWN_ISSUES.md" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
p.write_text(t.replace("SURVIVOR-ONE\n", "SURVIVOR-ONE\n\n```markdown\n<a id=\"ki-03\"></a>\n```\n", 1), encoding="utf-8")
PY
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "check: open questions out of Kind order fail" {
  # Fails if a Decision listed after a Verification passes (the templates order them by Kind).
  printf '\n---\n\n<a id="unk-02"></a>\n\n## UNK-02 — a decision\n\n**Kind:** Decision\n\nLATE-DECISION\n' >> "$DOCS/OPEN_QUESTIONS.md"
  printf '| [UNK-02](OPEN_QUESTIONS.md#unk-02) | a decision | Decision |\n' >> "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"order"* ]]
}

@test "check: a displayed KI-01-extra is not KI-01" {
  # Fails if the displayed ID is matched by prefix.
  sed -i.bak 's/\[KI-01\](KNOWN_ISSUES.md#ki-01)/[KI-01-extra](KNOWN_ISSUES.md#ki-01)/' "$DOCS/ROADMAP.md"
  grep -q 'KI-01-extra' "$DOCS/ROADMAP.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ]
}

@test "check: an Effort differing between index and detail fails" {
  # Fails if an enhancement's Effort is never compared.
  sed -i.bak 's/| an enhancement | Low | ~1 hour |/| an enhancement | Low | ~80 days |/' "$DOCS/ROADMAP.md"
  grep -q '~80 days' "$DOCS/ROADMAP.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"ENH-01 Effort"* ]]
}

@test "check: a title differing between index and detail fails" {
  # Fails if titles are never compared; only the case of the first letter may differ.
  sed -i.bak 's/| first issue |/| renamed issue |/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"KI-01 title"* ]] || false
  sed -i.bak 's/| renamed issue |/| First issue |/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# --- KI-59: the Where field --------------------------------------------------

# where_on_enh <where text>: ENH-01's Where field, written inline after its ratings.
where_on_enh() {
  python3 - "$DOCS/ENHANCEMENTS.md" "$1" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
t = t.replace("**Priority:** Low · **Effort:** ~1 hour\n**Where:** [docs](.)\n",
              "**Priority:** Low · **Effort:** ~1 hour · " + sys.argv[2] + "\n")
p.write_text(t, encoding="utf-8")
PY
  printf 'def present_fn(x):\n    return x\n' > "$TEST_TMP/x.py"
  grep -qF "$1" "$DOCS/ENHANCEMENTS.md" || { echo "where_on_enh: the field was not written" >&2; return 1; }
}

@test "check: an inline Where field after another field is checked" {
  # Fails if a Where field that does not start its line is never found (KI-59).
  where_on_enh '**Where:** [x.py](../x.py) — `def present_fn(`'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ] || false
  sed -i.bak 's/def present_fn(/def absent_fn(/' "$DOCS/ENHANCEMENTS.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"fragment absent from ../x.py: def absent_fn("* ]]
}

@test "check: an absolute target inside the repository fails" {
  # Fails if an absolute path passes because it happens to resolve inside the tree.
  where_on_enh "**Where:** [x.py]($TEST_TMP/x.py) — \`def present_fn(\`"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"ENH-01: absolute path: $TEST_TMP/x.py"* ]]
}

@test "check: an empty Where field fails" {
  # Fails if a Where field with nothing in it passes as checked.
  where_on_enh '**Where:**'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"ENH-01: empty Where field"* ]]
}

@test "check: a non-Markdown file under docs needs its fragment" {
  # Fails if every file under docs/ is exempt, executable source included.
  printf 'def build():\n    pass\n' > "$DOCS/build.py"
  where_on_enh '**Where:** [build.py](build.py)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"ENH-01: file link with no fragment: build.py"* ]]
}

@test "check: a credential-named target is refused without being opened" {
  skip_on_windows "ln -s makes a copy without Developer Mode, so the alias is not one"
  # Fails if check reads a file shaped like a secret to look for a fragment, directly or by alias.
  printf 'token = "nothing here"\n' > "$TEST_TMP/credentials.json"
  ln -s credentials.json "$TEST_TMP/settings.txt"
  for target in credentials.json settings.txt; do
    cp "$DOCS/ENHANCEMENTS.md" "$TEST_TMP/enh.bak"
    where_on_enh "**Where:** [c](../$target) — \`token = \`"
    run python3 - "$RM" "$DOCS" <<'PY'
import builtins, importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
opened = []; real = pathlib.Path.read_text
def read_text(self, *a, **kw):
    opened.append(self.resolve().name); return real(self, *a, **kw)
pathlib.Path.read_text = read_text
code = m.cmd_check(pathlib.Path(sys.argv[2]))
print('exit', code, 'opened credentials:', 'credentials.json' in opened)
PY
    [[ "$output" == *"exit 1 opened credentials: False"* ]] || false
    [[ "$output" == *"refusing to read"* ]] || false
    cp "$TEST_TMP/enh.bak" "$DOCS/ENHANCEMENTS.md"
  done
}

@test "check: a citation written with backslashes is screened in the form the OS reads it" {
  # Fails if, on Windows, the resolved path is screened with its backslashes, so keys.env above
  # the file is not seen and the file is opened (KI-171); or if, on POSIX, backslashes are read
  # as separators, though there they are part of a file name.
  mkdir -p "$TEST_TMP/keys.env"; printf 'token = x\n' > "$TEST_TMP/keys.env/notes"
  where_on_enh '**Where:** [n](..\keys.env\notes) — `token = `'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) [[ "$output" == *"refusing to read a credential-shaped file"* ]] || { echo "$output"; false; } ;;
    *) [[ "$output" == *'cited path missing: ..\keys.env\notes'* ]] || { echo "$output"; false; } ;;
  esac
}

# --- KI-65: init under a signal, and its file mode ----------------------------

@test "init: a signal during error cleanup leaves nothing behind" {
  skip_on_windows "native Python receives no POSIX signals"
  # Fails if a signal raised while rolling back an I/O error stops the rollback (KI-65).
  NEW="$TEST_TMP/sigclean/docs"
  run python3 - "$RM" "$NEW" <<'PY'
import importlib.util, os, pathlib, signal, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
real_open, n = m.os.open, []
def failing_open(path, *a, **kw):
    n.append(path)
    if len(n) == 3: raise OSError("injected failure on the third file")
    return real_open(path, *a, **kw)
m.os.open = failing_open
# The signal arrives as cleanup begins, before the handlers are set to ignore.
real_signal, sent = m.signal.signal, []
def deliver_first(sig, handler):
    if handler is signal.SIG_IGN and not sent:
        sent.append(1); os.kill(os.getpid(), signal.SIGINT)
    return real_signal(sig, handler)
m.signal.signal = deliver_first
try: m.cmd_init(pathlib.Path(sys.argv[2]))
except BaseException as e: print('raised', type(e).__name__)
assert sent, 'the signal was never sent'
left = sorted(p.name for p in pathlib.Path(sys.argv[2]).parent.rglob('*'))
print('left:', left)
PY
  [[ "$output" == *"left: []"* ]]
}

@test "init: new files honour a group-writable umask" {
  skip_on_windows "Windows has no umask"
  # Fails if init creates files at a fixed 0644 instead of 0666 under the caller's umask.
  NEW="$TEST_TMP/umask/docs"
  run bash -c 'umask 0002; python3 "$1" init --docs "$2"' _ "$RM" "$NEW"
  [ "$status" -eq 0 ] || false
  [ "$(python3 -I -c 'import os, sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$NEW/ROADMAP.md")" = 664 ]
}

# --- ENH-34: what the templates show must pass when filled in -----------------

@test "templates: an entry filled in from each template passes check" {
  # Fails if a template's example, filled in literally, cannot pass check.
  NEW="$TEST_TMP/filled/docs"
  python3 "$RM" init --docs "$NEW" >/dev/null
  printf 'def the_function_that_is_wrong(x):\ndef the_function_to_change(y):\ndef the_question(z):\n' > "$TEST_TMP/filled/file.py"
  python3 - "$(dirname "$RM")" "$NEW" <<'PY'
import pathlib, re, sys
src, docs = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
fill = {"<title>": "A title", "<Critical | High | Medium | Low>": "High",
        "<Almost Always | Likely | Rare>": "Rare", "<High | Medium | Low>": "High",
        "<Happy Path | Unusual Input | External Interference>": "Happy Path",
        "<Code | Docs | Tests>": "Code",
        "<~hours / ~days>": "~1 day", "<Decision | Verification | Risk>": "Decision",
        "<the question, as a question>": "A question?", "<question>": "A question?",
        "<YYYY-MM-DD>": "2026-11-23", "<what changed>": "set up",
        "Almost Always / Likely / Rare": "Rare", "Critical / High / Medium / Low": "High",
        "High / Medium / Low": "High", "~hours / ~days": "~1 day",
        "Decision / Verification / Risk": "Decision"}
def filled(text):
    for k, v in fill.items(): text = text.replace(k, v)
    return text
for name in ("KNOWN_ISSUES.md", "ENHANCEMENTS.md", "OPEN_QUESTIONS.md"):
    t = (src / name.replace(".md", "-template.md")).read_text(encoding="utf-8")
    example = t[t.index("\n---\n"):]
    (docs / name).write_text((docs / name).read_text(encoding="utf-8").rstrip("\n") + "\n" + filled(example), encoding="utf-8")
road = (src / "ROADMAP-template.md").read_text(encoding="utf-8")
rows = [l for l in road.splitlines() if re.match(r"^\| \[(KI|ENH|UNK)-01\]", l)]
r = (docs / "ROADMAP.md").read_text(encoding="utf-8")
for row in rows:
    header = {"KI": "| ID | Issue |", "ENH": "| ID | Enhancement |", "UNK": "| ID | Question |"}[row[3:row.index("-")]]
    i = r.index(header); j = r.index("\n", r.index("\n", i) + 1) + 1
    r = r[:j] + filled(row) + "\n" + r[j:]
(docs / "ROADMAP.md").write_text(r, encoding="utf-8")
PY
  # The fill reached the entry, so check judged a Path and an Area, not their absence.
  grep -qx '\*\*Path:\*\* Happy Path' "$NEW/KNOWN_ISSUES.md" || false
  grep -qx '\*\*Area:\*\* Code' "$NEW/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$NEW"
  echo "$output" >&3
  [ "$status" -eq 0 ]
}

@test "check: a Markdown doc in docs/ named like a credential is still an existence-only reference" {
  # Fails if the credential screen refuses a doc that check never opens.
  printf '# Rotation\n' > "$DOCS/credentials-rotation.md"
  where_on_enh '**Where:** [rotation](credentials-rotation.md)'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

# --- external review pass 1 fixes ----------------------------------------------

# close_with_replace <python run after the first real os.replace>
close_with_replace() {
  python3 - "$RM" "$DOCS" "$1" <<'PY'
import importlib.util, os, pathlib, signal, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d = pathlib.Path(sys.argv[2]); real = os.replace; n = []
def replace(src, dst):
    real(src, dst); n.append(dst)
    if len(n) == 1: exec(sys.argv[3], {"d": d, "os": os, "signal": signal})
m.os.replace = replace
try: m.cmd_close(d, 'KI-02')
except BaseException as e: print('exit', getattr(e, 'code', type(e).__name__))
assert n, 'no replacement happened'
PY
}

@test "close: an index edit between the two replacements is kept and the detail restored" {
  # Fails if the index is checked once, before the first replacement, and then overwritten (pass 1, Codex 2).
  run close_with_replace 'p = d / "ROADMAP.md"; p.write_text(p.read_text(encoding="utf-8") + "\nEDITOR-ROW\n", encoding="utf-8")'
  [[ "$output" == *"exit 1"* ]] || false
  grep -q 'EDITOR-ROW' "$DOCS/ROADMAP.md" || false
  grep -q 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md"
}

@test "close: a signal right after a replacement still rolls it back" {
  skip_on_windows "native Python receives no POSIX signals"
  # Fails if an installed document escapes the rollback because the signal beat its bookkeeping (Codex 3).
  run close_with_replace 'os.kill(os.getpid(), signal.SIGINT)'
  [[ "$output" == *"exit 1"* ]] || false
  grep -q 'DOOMED-BODY' "$DOCS/KNOWN_ISSUES.md" || false
  grep -q 'KNOWN_ISSUES.md#ki-02' "$DOCS/ROADMAP.md"
}

@test "check and close refuse a roadmap file that is a symlink" {
  skip_on_windows "ln -s makes a copy without Developer Mode"
  # Fails if a linked document is read, or written, through its link (Codex 16).
  mv "$DOCS/KNOWN_ISSUES.md" "$TEST_TMP/elsewhere.md"
  ln -s "$TEST_TMP/elsewhere.md" "$DOCS/KNOWN_ISSUES.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"symlink"* ]] || false
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  grep -q 'DOOMED-BODY' "$TEST_TMP/elsewhere.md"
}

@test "init refuses a docs folder that is a symlink" {
  skip_on_windows "ln -s makes a copy without Developer Mode"
  # Fails if init writes through a linked folder to wherever it points.
  mkdir -p "$TEST_TMP/target"
  ln -s "$TEST_TMP/target" "$TEST_TMP/linked"
  run python3 "$RM" init --docs "$TEST_TMP/linked"
  [ "$status" -eq 1 ] || false
  [ -z "$(ls -A "$TEST_TMP/target")" ]
}

@test "check: a fenced example does not supply the structure" {
  # Fails if headings and a pointer table inside a fence satisfy the structure check (Codex 23).
  printf '# Roadmap\n\n```markdown\n## Known Issues\n\n| ID | Issue |\n\n## Enhancements\n\n| ID | Enhancement |\n\n## Open Questions\n\n| ID | Question |\n```\n' > "$DOCS/ROADMAP.md"
  for f in KNOWN_ISSUES ENHANCEMENTS OPEN_QUESTIONS; do printf '# %s\n' "$f" > "$DOCS/$f.md"; done
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"structure"* ]]
}

@test "check: an enhancement with no Effort on either side fails" {
  # Fails if removing Effort from both the entry and its row still reconciles.
  sed -i.bak 's/ · \*\*Effort:\*\* ~1 hour//' "$DOCS/ENHANCEMENTS.md"
  sed -i.bak 's/| an enhancement | Low | ~1 hour |/| an enhancement | Low |  |/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"ENH-01 Effort"* ]]
}

@test "close: an index without a final newline keeps that form when its last row goes" {
  # Fails if removing the final row exposes the row above's newline (Codex 24).
  printf '%s' "$(cat "$DOCS/ROADMAP.md")" > "$DOCS/ROADMAP.md"
  run python3 "$RM" close UNK-01 --docs "$DOCS"
  [ "$status" -eq 0 ] || false
  [ "$(tail -c 1 "$DOCS/ROADMAP.md")" = "|" ] || false
  [ "$(grep -c 'unk-01' "$DOCS/ROADMAP.md")" -eq 0 ]
}

@test "close: a fenced example identical to the pointer row is left alone" {
  # Fails if close selects the row by its text and trips over an identical example.
  printf '\n```markdown\n| [KI-02](KNOWN_ISSUES.md#ki-02) | doomed issue | Likely | Medium |\n```\n' >> "$DOCS/ROADMAP.md"
  run python3 "$RM" close KI-02 --docs "$DOCS"
  [ "$status" -eq 0 ] || false
  [ "$(grep -c 'KNOWN_ISSUES.md#ki-02' "$DOCS/ROADMAP.md")" -eq 1 ]
}

# --- external review pass 2 fixes ----------------------------------------------

@test "close: an edit while the replacement is being staged is not overwritten" {
  # Fails if the destination is compared before the staging copy, leaving a window the copy spans (pass 2, Codex 2).
  run python3 - "$RM" "$DOCS" <<'PY'
import importlib.util, pathlib, shutil, sys
spec = importlib.util.spec_from_file_location('roadmap', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d = pathlib.Path(sys.argv[2]); real = m.shutil.copy2; fired = []
def copy2(src, dst, *a, **kw):
    out = real(src, dst, *a, **kw)
    if pathlib.Path(dst).name.startswith(".roadmap-") and not fired:
        fired.append(1); p = d / "KNOWN_ISSUES.md"; p.write_text(p.read_text(encoding="utf-8") + "\nEDIT-DURING-STAGING\n", encoding="utf-8")
    return out
m.shutil.copy2 = copy2
try: m.cmd_close(d, 'KI-02')
except SystemExit as e: print('exit', e.code)
assert fired, 'the staging copy never ran'
PY
  [[ "$output" == *"exit 1"* ]] || false
  grep -q 'EDIT-DURING-STAGING' "$DOCS/KNOWN_ISSUES.md"
}

@test "close: closing the last entry of a file without a final newline keeps that form" {
  # Fails if removing the final entry exposes the previous entry's newline (Codex 24, Gemini c4 7).
  printf '%s' "$(cat "$DOCS/KNOWN_ISSUES.md")" > "$DOCS/KNOWN_ISSUES.md"
  run python3 "$RM" close KI-03 --docs "$DOCS"
  [ "$status" -eq 0 ] || false
  [ "$(grep -c 'SURVIVOR-THREE' "$DOCS/KNOWN_ISSUES.md")" -eq 0 ] || false
  [ -n "$(tail -c 1 "$DOCS/KNOWN_ISSUES.md")" ]
}

@test "check: a pointer table needs its delimiter row, and a fenced Effort counts for nothing" {
  # Fails if `| ID |` alone satisfies the structure, or an example's Effort stands in (Codex 19, Gemini c4 2).
  sed -i.bak '/^| --- | --- | --- | --- |$/d' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"structure"* ]] || false
  cp "$DOCS/ROADMAP.md.bak" "$DOCS/ROADMAP.md"
  sed -i.bak 's/ · \*\*Effort:\*\* ~1 hour//' "$DOCS/ENHANCEMENTS.md"
  printf '\n```markdown\n**Effort:** ~1 hour\n```\n' >> "$DOCS/ENHANCEMENTS.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"ENH-01 Effort"* ]]
}

@test "check: a Where field quoted in a list item or a table is not read as the entry's" {
  # Fails if the unanchored second branch finds `· **Where:**` anywhere on a line (Gemini c4 1).
  # UNK-01 has no Where field; its prose quotes one inside a list item.
  printf -- '\n- **Priority:** Low · **Where:** [x](nope.md)\n' >> "$DOCS/OPEN_QUESTIONS.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "close: a refused install reports one message with its cause" {
  # Fails if a refusal inside install_documents is reported a second time as "originals restored: 1".
  run close_with_replace 'p = d / "ROADMAP.md"; p.write_text(p.read_text(encoding="utf-8") + "\nEDITOR-ROW\n", encoding="utf-8")'
  [ "$(printf '%s\n' "$output" | grep -c 'refusing\|installation failed')" -eq 1 ]
}

@test "templates: the scale note and the close rule each have one home" {
  # Fails if KNOWN_ISSUES states its scale note other than once, if ROADMAP stops stating how an
  # item closes, or if a supporting template restates that rule instead of pointing to ROADMAP.
  local dir; dir="$(dirname "$RM")"
  [ "$(grep -c 'reads these levels' "$dir/KNOWN_ISSUES-template.md")" -eq 1 ] || false
  grep -q 'is deleted from both' "$dir/ROADMAP-template.md" || false
  for t in KNOWN_ISSUES ENHANCEMENTS; do
    ! grep -q 'delete it from here' "$dir/$t-template.md" || false
    grep -q '\[ROADMAP.md\](ROADMAP.md)' "$dir/$t-template.md" || false
  done
}

# --- Optional fields: Path and Area -----------------------------------------------------------

# Put LINE into KI-01's metadata block, straight after its Likelihood line.
ki01_meta() {
  python3 -I - "$DOCS/KNOWN_ISSUES.md" "$1" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
anchor = "**Likelihood:** Rare\n"
assert t.count(anchor) == 1, "fixture lost KI-01's Likelihood line"
p.write_text(t.replace(anchor, anchor + sys.argv[2] + "\n", 1), encoding="utf-8")
PY
}

@test "check refuses an unknown Path" {
  # Fails if a Path that is not a template level passes check.
  ki01_meta '**Path:** Sometimes'
  grep -qx '\*\*Path:\*\* Sometimes' "$DOCS/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Path: KI-01"* ]]
}

@test "check refuses a Path in the wrong case" {
  # Fails if `happy path` is accepted as `Happy Path`.
  ki01_meta '**Path:** happy path'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Path: KI-01"* ]]
}

@test "check refuses an empty or repeated Path" {
  # Fails if an empty `**Path:**`, or a second one, passes check.
  cp "$DOCS/KNOWN_ISSUES.md" "$TEST_TMP/ki.orig"
  ki01_meta '**Path:**'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"empty Path: KI-01"* ]] || false
  cp "$TEST_TMP/ki.orig" "$DOCS/KNOWN_ISSUES.md"
  ki01_meta $'**Path:** Happy Path\n**Path:** Unusual Input'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"repeated Path: KI-01"* ]]
}

@test "check reads a Path beside another field" {
  # Fails if a Path sharing a line with another field, before or after it, goes unread.
  cp "$DOCS/KNOWN_ISSUES.md" "$TEST_TMP/ki.orig"
  sed -i.bak 's/^\*\*Likelihood:\*\* Rare$/**Likelihood:** Rare · **Path:** Sometimes/' "$DOCS/KNOWN_ISSUES.md"
  grep -qF '**Likelihood:** Rare · **Path:** Sometimes' "$DOCS/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Path: KI-01"* ]] || false
  cp "$TEST_TMP/ki.orig" "$DOCS/KNOWN_ISSUES.md"
  ki01_meta '**Path:** Sometimes · **Area:** Code'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Path: KI-01"* ]]
}

@test "check accepts each Path level" {
  # Fails if any of the three template levels is refused.
  for level in 'Happy Path' 'Unusual Input' 'External Interference'; do
    cp "$DOCS/KNOWN_ISSUES.md" "$TEST_TMP/ki.orig"
    ki01_meta "**Path:** $level"
    run python3 "$RM" check --docs "$DOCS"
    [ "$status" -eq 0 ] || { echo "$level: $output"; false; }
    cp "$TEST_TMP/ki.orig" "$DOCS/KNOWN_ISSUES.md"
  done
}

@test "check refuses an unknown Area" {
  # Fails if an Area that is not a template level passes check.
  ki01_meta '**Area:** Prose'
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Area: KI-01"* ]]
}

@test "check accepts each Area level" {
  # Fails if any of the three template levels is refused.
  for level in Code Docs Tests; do
    cp "$DOCS/KNOWN_ISSUES.md" "$TEST_TMP/ki.orig"
    ki01_meta "**Area:** $level"
    run python3 "$RM" check --docs "$DOCS"
    [ "$status" -eq 0 ] || { echo "$level: $output"; false; }
    cp "$TEST_TMP/ki.orig" "$DOCS/KNOWN_ISSUES.md"
  done
}

@test "check accepts an entry without a Path or an Area" {
  # Guard: fails if either optional field becomes required.
  ! grep -q '\*\*Path:\*\*\|\*\*Area:\*\*' "$DOCS/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "a legacy roadmap with a Path in prose and in a fenced example passes" {
  # Guard: fails if a **Path:** below the metadata block, or inside a fence, is read as a rating.
  python3 -I - "$DOCS/KNOWN_ISSUES.md" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); t = p.read_text(encoding="utf-8")
fence = "```markdown\n**Path:** Sometimes\n```\n"
prose = "\n### What Happens\n\nA reviewer's answer, quoted:\n\n**Path:** Sometimes\n\n"
p.write_text(t.replace("SURVIVOR-ONE\n", fence + prose + "SURVIVOR-ONE\n", 1), encoding="utf-8")
PY
  # Both copies start their line, as a real field would; only their place keeps them out.
  [ "$(grep -cx '\*\*Path:\*\* Sometimes' "$DOCS/KNOWN_ISSUES.md")" -eq 2 ] || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "the loaded Severity and Likelihood scales are exactly the template's" {
  # Guard: fails if the Path or Area table changes what is read for the rated fields, or if Path
  # joins the sort key. KI-01 and KI-02 share a Severity and a Likelihood, and their Paths run
  # against the Path scale's order, so a sort key that took in Path would refuse them.
  run python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import roadmap, pathlib
s = roadmap.load_scales(pathlib.Path(sys.argv[1]))["KI"]
print(s["Severity"]); print(s["Likelihood"])' "$(dirname "$RM")"
  [ "$status" -eq 0 ] || false
  [ "${lines[0]%$'\r'}" = "['Critical', 'High', 'Medium', 'Low']" ] || false
  [ "${lines[1]%$'\r'}" = "['Almost Always', 'Likely', 'Rare']" ] || false
  # likelihoods: KI-01's then KI-02's. Both are High; KI-01 runs External Interference, KI-02
  # Happy Path.
  ordered() {
    python3 -I - "$DOCS" "$1" "$2" <<'PY2'
import pathlib, re, sys
d, one, two = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
ki = d / "KNOWN_ISSUES.md"; t = ki.read_text(encoding="utf-8")
def meta(eid, sev, lik, path):
    return (f"## {eid} — " + {"KI-01": "first issue", "KI-02": "doomed issue"}[eid] + "\n\n"
            f"**Severity:** {sev}\n**Likelihood:** {lik}\n**Path:** {path}\n**Where:** [docs](.)\n")
for eid, lik, path in (("KI-01", one, "External Interference"), ("KI-02", two, "Happy Path")):
    t = re.sub(rf"## {eid} — .*?\*\*Where:\*\* \[docs\]\(\.\)\n", meta(eid, "High", lik, path),
               t, count=1, flags=re.S)
ki.write_text(t, encoding="utf-8")
r = d / "ROADMAP.md"; s = r.read_text(encoding="utf-8")
s = re.sub(r"first issue \| \w+ \| \w+", f"first issue | {one} | High", s)
s = re.sub(r"doomed issue \| \w+ \| \w+", f"doomed issue | {two} | High", s)
r.write_text(s, encoding="utf-8")
PY2
  }
  ordered Likely Likely
  grep -qx '\*\*Path:\*\* External Interference' "$DOCS/KNOWN_ISSUES.md" || false
  [ "$(grep -c '^\*\*Severity:\*\* High$' "$DOCS/KNOWN_ISSUES.md")" -eq 2 ] || false
  [ "$(grep -c '^\*\*Likelihood:\*\* Likely$' "$DOCS/KNOWN_ISSUES.md")" -eq 2 ] || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # Likelihood still orders them.
  ordered Rare Likely
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"rating order invalid"* ]]
}

@test "a Path in the entry and none in the index row is not a mismatch" {
  # Guard: fails if Path is mirrored into the ROADMAP row.
  ki01_meta '**Path:** Happy Path'
  ! grep -q 'Path' "$DOCS/ROADMAP.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ]
}

@test "the repository's own roadmap passes check" {
  # Guard: fails if this change makes the repository's own roadmap fail.
  run python3 "$RM" check --docs "$(dirname "$RM")/../../docs"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "check accepts the old spelling of Almost Always" {
  # Fails if `Almost always`, the spelling before title case, is refused, in the entry, the row,
  # or one of each.
  grep -qx '\*\*Likelihood:\*\* Almost always' "$DOCS/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  sed -i.bak 's/^\*\*Likelihood:\*\* Almost always$/**Likelihood:** Almost Always/' "$DOCS/KNOWN_ISSUES.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "check refuses almost always" {
  # Guard: fails if the old spelling is matched without regard to case.
  sed -i.bak 's/^\*\*Likelihood:\*\* Almost always$/**Likelihood:** almost always/' "$DOCS/KNOWN_ISSUES.md"
  sed -i.bak 's/third issue | Almost always | Low/third issue | almost always | Low/' "$DOCS/ROADMAP.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Likelihood: KI-03"* ]]
}

# --- The KI and ENH templates' sample entries ---------------------------------------------------

# The sample entry: everything from the template's first separator on.
sample() { sed -n '/^---$/,$p' "$(dirname "$RM")/$1-template.md"; }

@test "templates: the KI sample has a Path field" {
  # Fails if the sample entry stops offering the three Path levels in its metadata block.
  [[ "$(sample KNOWN_ISSUES)" == *'**Path:** <Happy Path | Unusual Input | External Interference>'* ]]
}

@test "templates: the KI sample has an Area field" {
  # Fails if the sample entry stops offering the three Area levels in its metadata block.
  [[ "$(sample KNOWN_ISSUES)" == *'**Area:** <Code | Docs | Tests>'* ]]
}

@test "templates: the KI sample has Steps To Reproduce" {
  # Fails if the sample entry has no Steps To Reproduce section.
  sample KNOWN_ISSUES | grep -qx '### Steps To Reproduce'
}

@test "templates: the section headings are exactly the title-case set" {
  # Fails if a sample heading is renamed, dropped, added, reordered or left in sentence case.
  [ "$(sample KNOWN_ISSUES | grep '^### ' | paste -sd '|' -)" \
    = '### What Happens|### Steps To Reproduce|### Example Scenario|### Notes For A Fix' ] || false
  [ "$(sample ENHANCEMENTS | grep '^### ' | paste -sd '|' -)" \
    = '### What It Is|### Why It Matters|### Steps To Reproduce|### Notes For The Work' ]
}

@test "check reads a Path after the Where field, and still checks the reference" {
  # Fails if a Path written after Where on one line goes unread, or breaks the Where field.
  sed -i.bak '/^## KI-01/,/^SURVIVOR-ONE/s/^\*\*Where:\*\* \[docs\](\.)$/& · **Path:** Happy Path/' "$DOCS/KNOWN_ISSUES.md"
  grep -qxF '**Where:** [docs](.) · **Path:** Happy Path' "$DOCS/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  cp "$DOCS/KNOWN_ISSUES.md" "$TEST_TMP/ki.valid"
  sed -i.bak 's/· \*\*Path:\*\* Happy Path$/· **Path:** Sometimes/' "$DOCS/KNOWN_ISSUES.md"
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"unknown Path: KI-01"* ]] || false
  # A broken reference beside a valid Path is still caught.
  cp "$TEST_TMP/ki.valid" "$DOCS/KNOWN_ISSUES.md"
  sed -i.bak 's/^\*\*Where:\*\* \[docs\](\.) · \*\*Path:\*\* Happy Path$/**Where:** [gone](gone.md) · **Path:** Happy Path/' "$DOCS/KNOWN_ISSUES.md"
  grep -qxF '**Where:** [gone](gone.md) · **Path:** Happy Path' "$DOCS/KNOWN_ISSUES.md" || false
  run python3 "$RM" check --docs "$DOCS"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"KI-01"*"gone.md"* ]]
}

# own_docs: this repository's roadmap folder.
own_docs() { echo "$(dirname "$RM")/../../docs"; }

@test "the repository's own entries use only their template's headings, in order" {
  # Fails if an entry has a heading its template lacks, in another case, or out of the template's order.
  local file want id got h rest bad=""
  for file in KNOWN_ISSUES ENHANCEMENTS OPEN_QUESTIONS; do
    want="$(sample "$file" | grep '^### ' | paste -sd '|' -)"
    while IFS='	' read -r id got; do
      rest="|$want|"
      while IFS= read -r h; do
        [ -n "$h" ] || continue
        case "$rest" in *"|$h|"*) rest="|${rest#*"|$h|"}" ;; *) bad="$bad $id:$h;" ;; esac
      done <<< "$(printf '%s' "$got" | tr '|' '\n')"
    done <<< "$(awk '/^## (KI|ENH|UNK)-[0-9]+ /{if (id) print id "\t" hs; id=$2; hs=""; next}
                     /^### /{hs = hs (hs ? "|" : "") $0} END{if (id) print id "\t" hs}' "$(own_docs)/$file.md")"
  done
  [ -z "$bad" ] || { echo "$bad"; false; }
}

@test "the repository's own entries use only their templates' bold labels" {
  # Fails if an entry carries a bold label, such as a sentence-case one, that no template has.
  local want got bad
  # A label starts its line or follows a field separator; one quoted in prose does not count.
  labels() { grep -oE '(^|· )\*\*[A-Za-z ]+:\*\*' | sed 's/^· //' | sort -u; }
  want="$(for f in KNOWN_ISSUES ENHANCEMENTS OPEN_QUESTIONS; do sample "$f"; done | labels)"
  got="$(cat "$(own_docs)"/{KNOWN_ISSUES,ENHANCEMENTS,OPEN_QUESTIONS}.md | labels)"
  bad="$(comm -13 <(printf '%s\n' "$want" '**Source:**' | sort -u) <(printf '%s\n' "$got"))"
  [ -z "$bad" ] || { echo "$bad"; false; }
}

@test "the repository's own entry titles start with a capital letter" {
  # Fails if an entry title starts in lower case.
  run grep -nE '^## (KI|ENH|UNK)-[0-9]+ — [a-z]' "$(own_docs)"/{KNOWN_ISSUES,ENHANCEMENTS,OPEN_QUESTIONS}.md
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

@test "templates: the ENH and UNK labels are in title case" {
  # Fails if the ENH sample's Regression Net or the UNK sample's What Settles It label is in sentence case (KI-110).
  [[ "$(sample ENHANCEMENTS)" == *'**Regression Net:**'* ]] || false
  [[ "$(sample OPEN_QUESTIONS)" == *'**What Settles It:**'* ]]
}

# --- Windows: UTF-8 whatever the locale says ----------------------------------

@test "init and check read and write UTF-8 under a locale that cannot decode it" {
  # Fails if roadmap.py leaves the encoding to the locale: on Windows that is cp1252, which
  # cannot decode the byte 0x9d in a right double quote; here an ASCII locale stands in for it.
  NEW="$TEST_TMP/utf8/docs"
  python3 "$RM" init --docs "$NEW" > /dev/null
  printf '\nA closing quote: \xe2\x80\x9d.\n' >> "$NEW/KNOWN_ISSUES.md"
  LC_ALL=C grep -q $'\x9d' "$NEW/KNOWN_ISSUES.md" || false   # the fixture carries the byte
  run env LC_ALL=en_US.US-ASCII python3 -I -X utf8=0 "$RM" check --docs "$NEW"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  rm -rf "$NEW"
  run env LC_ALL=en_US.US-ASCII python3 -I -X utf8=0 "$RM" init --docs "$NEW"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! LC_ALL=C grep -q $'\r' "$NEW/ROADMAP.md"   # written with LF on every platform
}
