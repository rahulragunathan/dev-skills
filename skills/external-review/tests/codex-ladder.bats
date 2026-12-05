#!/usr/bin/env bats
#
# The Codex ladder: which models the external review tries, in order.
# Every test names the condition that turns it red.

bats_require_minimum_version 1.5.0

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
  export TEST_TMP="$(mktemp -d)"
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export LADDER="$(dirname "$here")/codex-ladder.py"
  export FIXTURE="$here/fixtures/codex-models-2026-11-20.json"
}

teardown() { rm -rf "$TEST_TMP"; }

# cache <slug>:<priority>[:<visibility>[:<effort,...>]]...: a cache of models.
# Efforts default to low, high, max and ultra.
cache() {
  python3 - "$TEST_TMP/cache.json" "$@" <<'PY'
import json, sys
models = []
for spec in sys.argv[2:]:
    slug, priority, *rest = spec.split(":")
    efforts = rest[1].split(",") if len(rest) > 1 else ("low", "high", "max", "ultra")
    models.append({"slug": slug, "priority": int(priority), "visibility": rest[0] if rest else "list",
                   "supported_reasoning_levels": [{"effort": e} for e in efforts]})
json.dump({"models": models}, open(sys.argv[1], "w"))
PY
}

@test "today's cache gives 6.2-sol, 6.1-sol, 6-sol at high: Astra is left out" {
  # Fails if Astra, which runs only when the user asks for it, is in the default ladder.
  run python3 "$LADDER" "$FIXTURE"
  [ "$status" -eq 0 ] || false
  [ "$output" = "gpt-6.2-sol:high gpt-6.1-sol:high gpt-6-sol:high" ]
}

@test "with --strongest, today's cache gives 6.2-astra, 6-astra, 6.2-sol at high" {
  # Fails if --strongest does not put Astra first, or if the cache's priority field,
  # OpenAI's default pick, decides the order.
  run python3 "$LADDER" "$FIXTURE" --strongest
  [ "$status" -eq 0 ] || false
  [ "$output" = "gpt-6.2-astra:high gpt-6-astra:high gpt-6.2-sol:high" ]
}

@test "a hidden model never appears" {
  # Fails if a model the cache hides is offered as a reviewer.
  cache gpt-reserve:1:hide gpt-6-luna:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6-luna:high" ]
}

@test "an unlisted family ranks below luna" {
  # Fails if a family missing from the list outranks a listed one.
  cache gpt-6-nova:1 gpt-6-luna:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6-luna:high gpt-6-nova:high" ]
}

@test "family comes before version" {
  # Fails if a newer version of a weaker family outranks an older version of a stronger one.
  cache gpt-7-sol:1 gpt-6.2-astra:2
  run python3 "$LADDER" "$TEST_TMP/cache.json" --strongest
  [ "$output" = "gpt-6.2-astra:high gpt-7-sol:high" ] || false
  # Within a family, the newest version first.
  cache gpt-6-sol:1 gpt-6.2-sol:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6.2-sol:high gpt-6-sol:high" ]
}

@test "ultra is never chosen" {
  # Fails if ultra, which delegates work, is picked over a lower supported effort.
  cache gpt-6-sol:1:list:low,ultra gpt-6-luna:2:list:ultra
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$status" -eq 0 ] || false
  [ -z "$output" ]
}

@test "a missing cache exits 1 with no ladder, and says why on stderr" {
  # Fails if a missing cache prints a ladder or exits 0, which the skill reads as rungs.
  run --separate-stderr python3 "$LADDER" "$TEST_TMP/none.json"
  [ "$status" -eq 1 ] || false
  [ -z "$output" ] || false
  [[ "$stderr" == *"FileNotFoundError"* ]]
}

@test "an entry without a slug is skipped and the rest still rank" {
  # Fails if one malformed entry crashes the ladder or empties it.
  printf '{"models": [{"visibility": "list"}, {"slug": "gpt-6-sol", "visibility": "list", "supported_reasoning_levels": [{"effort": "high"}]}]}' > "$TEST_TMP/bad.json"
  run python3 "$LADDER" "$TEST_TMP/bad.json"
  [ "$status" -eq 0 ] || false
  [ "$output" = "gpt-6-sol:high" ]
}

@test "an entry that is not an object is skipped and the rest still rank" {
  # Fails if a non-object entry crashes the ladder or empties it.
  printf '{"models": ["oops", {"slug": "gpt-6-sol", "visibility": "list", "supported_reasoning_levels": [{"effort": "high"}]}]}' > "$TEST_TMP/bad.json"
  run python3 "$LADDER" "$TEST_TMP/bad.json"
  [ "$status" -eq 0 ] || false
  [ "$output" = "gpt-6-sol:high" ]
}

@test "a cache without a models list exits 1 with no ladder and no traceback" {
  # Fails if a cache of the wrong shape prints a ladder or a traceback.
  printf '{"models": {"slug": "gpt-6-sol"}}' > "$TEST_TMP/bad.json"
  run --separate-stderr python3 "$LADDER" "$TEST_TMP/bad.json"
  [ "$status" -eq 1 ] || false
  [ -z "$output" ] || false
  [[ "$stderr" != *"Traceback"* ]] || false
  [[ "$stderr" == *"no list of models"* ]]
}

@test "every rung runs at high, and a model without high is skipped" {
  # Fails if a model lacking high climbs to xhigh or max, or drops to medium, without the user asking.
  cache gpt-6-sol:1:list:medium,high,xhigh,max gpt-6-terra:2:list:medium,xhigh,max gpt-6-luna:3:list:medium
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6-sol:high" ]
}

@test "an effort the user asks for replaces high" {
  # Fails if --effort is ignored, or offers a model that does not support the asked effort.
  cache gpt-6-sol:1:list:high,xhigh,max gpt-6-terra:2:list:high
  run python3 "$LADDER" "$TEST_TMP/cache.json" --effort max
  [ "$output" = "gpt-6-sol:max" ] || false
  run python3 "$LADDER" "$TEST_TMP/cache.json" --effort ultra
  [ "$status" -ne 0 ]
}

@test "a model supporting nothing above low gives no rung" {
  # Fails if a below-review effort such as low or none is offered.
  cache gpt-7-sol:1:list:none,minimal,low gpt-6-sol:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6-sol:high" ]
}

@test "terra outranks luna at the same version" {
  # Fails if family is ignored, since the slugs alone sort luna first.
  cache gpt-7-luna:1 gpt-7-terra:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-7-terra:high gpt-7-luna:high" ]
}

@test "a date in a slug is not read as its version" {
  # Fails if any numeric word, such as a year, is taken as the model version.
  cache o4-mini-2025-04-16:1 gpt-6.2-sol:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6.2-sol:high o4-mini-2025-04-16:high" ]
}

@test "a repeated slug takes one rung" {
  # Fails if duplicates are cut to three before they are made distinct.
  cache gpt-7-sol:1 gpt-7-sol:2 gpt-7-sol:3 gpt-6-sol:4
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-7-sol:high gpt-6-sol:high" ]
}

@test "a dated slug with no gpt- name is not versioned by its date" {
  # Fails if a year after any name is read as the model version.
  cache o3-2025-04-16:1 gpt-7-sol:2
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-7-sol:high o3-2025-04-16:high" ]
}

@test "one slug listed at several efforts takes one rung, at high" {
  # Fails if repeated entries for one slug fill the ladder at different efforts.
  cache gpt-7-sol:1:list:medium gpt-7-sol:2:list:max gpt-7-sol:3:list:high gpt-6-sol:4
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-7-sol:high gpt-6-sol:high" ]
}

@test "an empty or malformed slug gives no rung" {
  # Fails if an empty slug yields ":high", which the discovery check reads as no ladder.
  cache ":1" "gpt 6:2" gpt-6-sol:3
  run python3 "$LADDER" "$TEST_TMP/cache.json"
  [ "$output" = "gpt-6-sol:high" ]
}

@test "the model class comes first, then its effort" {
  # Fails if effort outranks family among models that run at high.
  cache gpt-7-sol:1:list:high gpt-7-astra:2:list:high
  run python3 "$LADDER" "$TEST_TMP/cache.json" --strongest
  [ "$output" = "gpt-7-astra:high gpt-7-sol:high" ]
}

@test "a malformed effort value is skipped, not fatal" {
  # Fails if one effort that is a list or object empties the whole ladder.
  printf '{"models": [{"slug": "gpt-6-sol", "visibility": "list", "supported_reasoning_levels": [{"effort": ["x"]}, {"effort": "high"}]}]}' > "$TEST_TMP/bad.json"
  run python3 "$LADDER" "$TEST_TMP/bad.json"
  [ "$status" -eq 0 ] || false
  [ "$output" = "gpt-6-sol:high" ]
}

# --- UTF-8 on every platform (W-01, W-07) ------------------------------------

@test "a cache holding UTF-8 punctuation is read as UTF-8, whatever the locale" {
  # Fails if the cache is read in the locale's encoding: on Windows that is cp1252, where 0x9d
  # (the last byte of a right double quote) has no character, and the ladder comes out empty.
  cache gpt-6-sol:1
  python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d["models"][0]["description"] = "Sol’s “best”"
open(sys.argv[1], "w", encoding="utf-8").write(json.dumps(d, ensure_ascii=False))' "$TEST_TMP/cache.json"
  grep -q "$(printf '\xe2\x80\x9d')" "$TEST_TMP/cache.json" || false   # the fixture carries the bytes
  run python3 -I "$LADDER" "$TEST_TMP/cache.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "gpt-6-sol:high" ] || false
}

@test "discovery shows why the Codex cache could not be read" {
  # Fails if discovery discards codex-ladder.py's stderr, so a cache that is not UTF-8 reads as
  # "no model offers it" with nothing naming the decode error.
  printf '{"models": [{"slug": "gpt-6-sol", "description": "\xff"}]}' > "$TEST_TMP/bad.json"
  mkdir -p "$TEST_TMP/bin"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_TMP/bin/agy"; chmod +x "$TEST_TMP/bin/agy"
  PATH="$TEST_TMP/bin:$PATH" run bash "$(dirname "$LADDER")/discovery.sh" --scratchpad "$TEST_TMP/pad" \
    --codex-cache "$TEST_TMP/bad.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"UnicodeDecodeError"* ]] || { echo "$output"; false; }
}

@test "discovery refuses a python3 that cannot run, before it creates the scratchpad" {
  # Fails if discovery goes on with a python3 that does not run (the Microsoft Store stub exits
  # 9009 and opens the Store), so every helper call fails without a word.
  mkdir -p "$TEST_TMP/bin"
  printf '#!/usr/bin/env bash\nexit 9009\n' > "$TEST_TMP/bin/python3"; chmod +x "$TEST_TMP/bin/python3"
  PATH="$TEST_TMP/bin:$PATH" run bash "$(dirname "$LADDER")/discovery.sh" --scratchpad "$TEST_TMP/pad"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *"Python 3.9"*"Microsoft Store stub"* ]] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/pad" ] || false
}
