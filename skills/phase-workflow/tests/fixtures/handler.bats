#!/usr/bin/env bats
# Fixture for bats_assertions.py: an assertion whose `||` handler ends in `false`.

@test "handler ends in false" {
  [[ "a" == "b" ]] || { echo "shown on failure"; false; }
  echo later
}

@test "handler without false" {
  [[ "a" == "b" ]] || { echo "only a message"; }
  echo later
}
